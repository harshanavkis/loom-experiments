/*
 * rdma_coll_verbs - E5's RDMA (pull) baseline on a commodity RDMA NIC (Intel E810-C, irdma, RoCEv2), 2026-10-19:
 * the collectives of rdma_colln --host / ce_colln (same steps, region layout, chunks, flag-source ring, result checks)
 * at N ranks, data in host memory, int32.
 *
 * Owner 2026-10-19: Coyote's RDMA posting writes the whole command into the U280's registers (no work-request fetch),
 * which a real GPU-initiated NIC does not; and Coyote's RoCE stack wedges under bidirectional 32 KiB writes. Here a
 * standard verbs NIC: the CPU posts each WRITE to an RC QP (one per peer); the NIC fetches the work request from host
 * memory after the doorbell and reads the payload from host memory (the pull), then the 8 B flag WRITE behind it on the
 * same QP (from a ring of flag-source words). The CPU waits for the peer's flag in its own memory and reduces.
 *   default   data WRITEs and flags unsignaled except every 16th WR (keeps the send queue draining); the step does not wait
 *             for its own completions (as rdma_coll without --acked)
 *   --acked   every WR signaled; each step waits for all its completions (each = the peer's RC ACK) before it waits for
 *             the peer, as rdma_coll --acked
 * --inline-flag: the 8 B flag as inline data (no payload read for it), as tuned libraries do; off by default (Coyote
 * cannot inline, so the default matches rdma_coll).
 *
 *   rdma_coll_verbs --rank r --ranks N --hosts ip0,ip1,... (TCP control) --dev irdma0 [--gid G] --coll C --size S
 *                   [--iters K] [--runs R] [--port P] [--acked] [--inline-flag] [--out FILE]
 */
#include <arpa/inet.h>
#include <infiniband/verbs.h>
#include <netinet/in.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

namespace {
constexpr uint32_t MAGIC = 0x56524253;      // "VRBS"
constexpr int MAXR = 8;
constexpr uint32_t SQ_DEPTH = 256, SIGNAL_EVERY = 16;

struct Hello { uint32_t magic, rank; uint64_t size, iters, coll; int64_t runs; };
struct QpInfo { uint32_t qpn, psn, rkey, pad; uint64_t addr; uint8_t gid[16]; };

bool write_full(int fd, const void *p, size_t n) {
    const char *c = static_cast<const char *>(p);
    while (n) { ssize_t k = ::write(fd, c, n); if (k <= 0) return false; c += k; n -= size_t(k); }
    return true;
}
bool read_full(int fd, void *p, size_t n) {
    char *c = static_cast<char *>(p);
    while (n) { ssize_t k = ::read(fd, c, n); if (k <= 0) return false; c += k; n -= size_t(k); }
    return true;
}
int listen_on(uint16_t port) {
    int lfd = ::socket(AF_INET, SOCK_STREAM, 0), one = 1;
    ::setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    sockaddr_in a{};
    a.sin_family = AF_INET; a.sin_addr.s_addr = INADDR_ANY; a.sin_port = htons(port);
    if (::bind(lfd, reinterpret_cast<sockaddr *>(&a), sizeof(a)) < 0 || ::listen(lfd, MAXR) < 0) return -1;
    return lfd;
}
int connect_to(const std::string &ip, uint16_t port) {
    for (int i = 0; i < 600; i++) {
        int fd = ::socket(AF_INET, SOCK_STREAM, 0);
        sockaddr_in a{};
        a.sin_family = AF_INET; a.sin_port = htons(port);
        ::inet_pton(AF_INET, ip.c_str(), &a.sin_addr);
        if (::connect(fd, reinterpret_cast<sockaddr *>(&a), sizeof(a)) == 0) return fd;
        ::close(fd);
        usleep(100000);
    }
    return -1;
}
double pct(std::vector<double> v, double p) {
    std::sort(v.begin(), v.end());
    return v.empty() ? 0 : v[std::min(v.size() - 1, size_t(p / 100.0 * double(v.size())))];
}
uint64_t pages(uint64_t b) { return std::max<uint64_t>(4096, (b + 4095) & ~4095ULL); }
enum Coll { AG, A2A, RS, AR_RING, AR_DIRECT, BC, NCOLL };
const char *NAMES[NCOLL] = {"ag", "a2a", "rs", "ar_ring", "ar_direct", "bc"};
int32_t input(int rank, uint64_t j) { return int32_t(uint32_t(rank + 1) * 1000003u + uint32_t(j) * 7u); }   // as ce_coll
__attribute__((target("avx2"))) void reduce_cpu(const int32_t *a, const int32_t *b, int32_t *o, uint64_t bytes) {
    for (uint64_t j = 0; j < bytes / 4; j++) o[j] = a[j] + b[j];
}
struct Op {
    enum T { COPY, SIGNAL, WAIT, REDUCE } t;
    int peer;
    uint64_t a, b, o, len;
};
}  // namespace

int main(int argc, char **argv) {
    std::string hosts_s, out, cname, devname = "irdma0";
    int k = -1, N = 0, K = 0, runs = 6, gid_idx = -1;
    bool acked = false, inline_flag = false;
    uint16_t port = 25000;
    uint64_t S = 65536;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--rank" && i + 1 < argc)         k = atoi(argv[++i]);
        else if (a == "--ranks" && i + 1 < argc)   N = atoi(argv[++i]);
        else if (a == "--hosts" && i + 1 < argc)   hosts_s = argv[++i];
        else if (a == "--dev" && i + 1 < argc)     devname = argv[++i];
        else if (a == "--gid" && i + 1 < argc)     gid_idx = atoi(argv[++i]);
        else if (a == "--port" && i + 1 < argc)    port = uint16_t(atoi(argv[++i]));
        else if (a == "--coll" && i + 1 < argc)    cname = argv[++i];
        else if (a == "--size" && i + 1 < argc)    S = strtoull(argv[++i], nullptr, 0);
        else if (a == "--iters" && i + 1 < argc)   K = atoi(argv[++i]);
        else if (a == "--runs" && i + 1 < argc)    runs = atoi(argv[++i]);
        else if (a == "--out" && i + 1 < argc)     out = argv[++i];
        else if (a == "--acked")                   acked = true;
        else if (a == "--inline-flag")             inline_flag = true;
        else { N = 0; break; }
    }
    std::vector<std::string> hosts;
    { std::stringstream ss(hosts_s); std::string h; while (std::getline(ss, h, ',')) if (!h.empty()) hosts.push_back(h); }
    const int c = int(std::find(NAMES, NAMES + NCOLL, cname) - NAMES);
    const uint64_t NN = uint64_t(N > 0 ? N : 1);
    const uint64_t C = ((S + NN * 128 - 1) / (NN * 128)) * 128;
    auto coff = [&](int j) { return std::min(S, uint64_t(j) * C); };
    auto clen = [&](int j) { return std::min(S, uint64_t(j + 1) * C) - coff(j); };
    uint64_t B = S;
    if (c == A2A || c == RS) B = C;
    else if (c == AR_RING) B = 2 * uint64_t(N - 1) * C;
    const uint64_t IN = 0, OUT = S, TMP = 2 * S, BLK0 = pages(3 * S), BLK = pages(2 * B + 4096);
    const uint64_t VT = BLK0 + uint64_t(N > 1 ? N - 1 : 0) * BLK, FLGS = 2 * B, FSRC = VT, TOTAL = VT + 4096;
    constexpr uint32_t FSLOTS = 512;
    if (!K) K = S <= 65536 ? 200 : S <= (1ULL << 20) ? 50 : 10;
    if (N < 2 || N > MAXR || k < 0 || k >= N || int(hosts.size()) != N || c == NCOLL || S % 128 || S == 0 || runs < 2 || K < 1) {
        fprintf(stderr, "usage: %s --rank r --ranks N --hosts ip0,ip1,... [--dev irdma0] [--gid G] --coll ag|a2a|rs|ar_ring|ar_direct|bc"
                " --size S [--iters K] [--runs R >= 2] [--port P] [--acked] [--inline-flag] [--out FILE]\n", argv[0]);
        return 2;
    }
    const int next = (k + 1) % N, prev = (k + N - 1) % N;
    auto idx = [&](int q, int w) { return w < q ? w : w - 1; };
    auto blk = [&](int q, int w) { return BLK0 + uint64_t(idx(q, w)) * BLK; };
    auto program = [&](int i, std::vector<Op> &ops) {      // as ce_colln / rdma_colln
        const uint64_t par = (i & 1) ? B : 0;
        auto copy = [&](uint64_t src, int q, uint64_t dst, uint64_t len) { if (len) ops.push_back({Op::COPY, q, src, 0, dst, len}); };
        auto sig  = [&](int q, uint64_t dst) { ops.push_back({Op::SIGNAL, q, 0, 0, dst, 8}); };
        auto wait = [&](uint64_t a) { ops.push_back({Op::WAIT, -1, a, 0, 0, 8}); };
        auto red  = [&](uint64_t a, uint64_t b, uint64_t o, uint64_t len) { if (len) ops.push_back({Op::REDUCE, -1, a, b, o, len}); };
        auto chain = [&](uint64_t first, std::vector<uint64_t> pieces, uint64_t dst, uint64_t len) {
            uint64_t acc = first;
            const int n = int(pieces.size());
            for (int j = 0; j < n; j++) { const uint64_t o = ((n - 1 - j) % 2 == 0) ? dst : TMP; red(acc, pieces[j], o, len); acc = o; }
        };
        std::vector<int> peers;
        for (int q = 0; q < N; q++) if (q != k) peers.push_back(q);
        switch (c) {
        case AG:
        case AR_DIRECT:
            for (int q : peers) { copy(IN, q, blk(q, k) + par, S); sig(q, blk(q, k) + FLGS); }
            for (int w : peers) wait(blk(k, w) + FLGS);
            if (c == AR_DIRECT) { std::vector<uint64_t> p; for (int w : peers) p.push_back(blk(k, w) + par); chain(IN, p, OUT, S); }
            break;
        case A2A:
        case RS:
            for (int q : peers) { copy(IN + coff(q), q, blk(q, k) + par, clen(q)); sig(q, blk(q, k) + FLGS); }
            for (int w : peers) wait(blk(k, w) + FLGS);
            if (c == RS) { std::vector<uint64_t> p; for (int w : peers) p.push_back(blk(k, w) + par); chain(IN + coff(k), p, OUT, clen(k)); }
            break;
        case AR_RING: {
            const uint64_t mine = blk(k, prev) + par, theirs = blk(next, k) + par;
            for (int t = 0; t < N - 1; t++) {
                const int s = (k - t + N) % N, r = (k - t - 1 + 2 * N) % N;
                copy((t == 0 ? IN : OUT) + coff(s), next, theirs + uint64_t(t) * C, clen(s));
                sig(next, blk(next, k) + FLGS + 8 * uint64_t(t));
                wait(blk(k, prev) + FLGS + 8 * uint64_t(t));
                red(IN + coff(r), mine + uint64_t(t) * C, OUT + coff(r), clen(r));
            }
            for (int t = 0; t < N - 1; t++) {
                const int s = (k + 1 - t + N) % N;
                const uint64_t ag = uint64_t(N - 1) * C;
                copy(t == 0 ? OUT + coff(s) : mine + ag + uint64_t(t - 1) * C, next, theirs + ag + uint64_t(t) * C, clen(s));
                sig(next, blk(next, k) + FLGS + 8 * uint64_t(N - 1 + t));
                wait(blk(k, prev) + FLGS + 8 * uint64_t(N - 1 + t));
            }
            break;
        }
        case BC:
            if (k == 0) {
                for (int q : peers) { copy(IN, q, blk(q, 0) + par, S); sig(q, blk(q, 0) + FLGS); }
                for (int w : peers) wait(blk(0, w) + FLGS + 8);
            } else { wait(blk(k, 0) + FLGS); sig(0, blk(0, k) + FLGS + 8); }
            break;
        }
    };

    // ---- the NIC ----
    int ndev = 0;
    ibv_device **dl = ibv_get_device_list(&ndev);
    ibv_device *dev = nullptr;
    for (int i = 0; i < ndev; i++) if (devname == ibv_get_device_name(dl[i])) dev = dl[i];
    if (!dev) { printf("FAIL: no RDMA device %s\n", devname.c_str()); return 1; }
    ibv_context *ctx = ibv_open_device(dev);
    ibv_pd *pd = ctx ? ibv_alloc_pd(ctx) : nullptr;
    if (!pd) { printf("FAIL: open %s\n", devname.c_str()); return 1; }
    ibv_port_attr pattr{};
    ibv_query_port(ctx, 1, &pattr);
    if (gid_idx < 0) {   // the RoCEv2 GID of an IPv4 address (::ffff:a.b.c.d)
        for (int g = 0; g < pattr.gid_tbl_len; g++) {
            ibv_gid_entry e{};
            if (ibv_query_gid_ex(ctx, 1, uint32_t(g), &e, 0)) continue;
            const uint8_t *r = e.gid.raw;
            const bool v4 = !memcmp(r, "\0\0\0\0\0\0\0\0\0\0\xff\xff", 12);
            if (v4 && e.gid_type == IBV_GID_TYPE_ROCE_V2) { gid_idx = g; break; }
        }
        if (gid_idx < 0) { printf("FAIL: no RoCEv2 IPv4 GID on %s (address on its netdev?)\n", devname.c_str()); return 1; }
    }
    ibv_gid my_gid{};
    ibv_query_gid(ctx, 1, gid_idx, &my_gid);
    ibv_device_attr dattr{};
    ibv_query_device(ctx, &dattr);

    uint8_t *va = static_cast<uint8_t *>(mmap(nullptr, TOTAL, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE, -1, 0));
    if (va == MAP_FAILED) va = static_cast<uint8_t *>(mmap(nullptr, TOTAL, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0));
    if (va == MAP_FAILED) { printf("FAIL: no memory\n"); return 1; }
    memset(va, 0, TOTAL);
    { int32_t *in = reinterpret_cast<int32_t *>(va); for (uint64_t j = 0; j < S / 4; j++) in[j] = input(k, j); }
    ibv_mr *mr = ibv_reg_mr(pd, va, TOTAL, IBV_ACCESS_LOCAL_WRITE | IBV_ACCESS_REMOTE_WRITE);
    if (!mr) { printf("FAIL: ibv_reg_mr\n"); return 1; }

    std::vector<ibv_cq *> cq(N, nullptr);
    std::vector<ibv_qp *> qp(N, nullptr);
    std::vector<QpInfo> mine(N), theirs(N);
    for (int q = 0; q < N; q++) {
        if (q == k) continue;
        cq[q] = ibv_create_cq(ctx, int(SQ_DEPTH) * 2, nullptr, nullptr, 0);
        ibv_qp_init_attr ia{};
        ia.send_cq = ia.recv_cq = cq[q];
        ia.qp_type = IBV_QPT_RC;
        ia.cap.max_send_wr = SQ_DEPTH; ia.cap.max_recv_wr = 1; ia.cap.max_send_sge = 1; ia.cap.max_recv_sge = 1;
        ia.cap.max_inline_data = inline_flag ? 8 : 0;
        ia.sq_sig_all = 0;
        qp[q] = ibv_create_qp(pd, &ia);
        if (!cq[q] || !qp[q]) { printf("FAIL: create QP for peer %d\n", q); return 1; }
        ibv_qp_attr a{};
        a.qp_state = IBV_QPS_INIT; a.pkey_index = 0; a.port_num = 1; a.qp_access_flags = IBV_ACCESS_REMOTE_WRITE;
        if (ibv_modify_qp(qp[q], &a, IBV_QP_STATE | IBV_QP_PKEY_INDEX | IBV_QP_PORT | IBV_QP_ACCESS_FLAGS)) { printf("FAIL: QP INIT\n"); return 1; }
        mine[q] = {qp[q]->qp_num, uint32_t(lrand48() & 0xffffff), mr->rkey, 0, reinterpret_cast<uint64_t>(va), {}};
        memcpy(mine[q].gid, my_gid.raw, 16);
    }

    // ---- control mesh (rank 0 = hub): hello, then every QP's info relayed through rank 0 ----
    std::vector<int> cfd(N, -1);
    if (k == 0) {
        const int lfd = listen_on(port);
        if (lfd < 0) { printf("FAIL: control port\n"); return 1; }
        for (int j = 1; j < N; j++) {
            const int fd = ::accept(lfd, nullptr, nullptr);
            uint32_t r = 0;
            if (fd < 0 || !read_full(fd, &r, 4) || r == 0 || int(r) >= N || cfd[r] >= 0) { printf("FAIL: control accept\n"); return 1; }
            cfd[r] = fd;
        }
        ::close(lfd);
    } else {
        cfd[0] = connect_to(hosts[0], port);
        const uint32_t r = uint32_t(k);
        if (cfd[0] < 0 || !write_full(cfd[0], &r, 4)) { printf("FAIL: control connect\n"); return 1; }
    }
    auto barrier = [&]() {
        char b = 1;
        if (k == 0) {
            for (int j = 1; j < N; j++) if (!read_full(cfd[j], &b, 1)) return false;
            for (int j = 1; j < N; j++) if (!write_full(cfd[j], &b, 1)) return false;
            return true;
        }
        return write_full(cfd[0], &b, 1) && read_full(cfd[0], &b, 1);
    };
    // all[i][q] = rank i's QP info for peer q; gathered at rank 0 and broadcast
    std::vector<QpInfo> all(size_t(N) * N);
    Hello hello{MAGIC, uint32_t(k), S, uint64_t(K), uint64_t(c), runs};
    std::vector<Hello> hs(N);
    if (k == 0) {
        hs[0] = hello;
        std::copy(mine.begin(), mine.end(), all.begin());
        for (int j = 1; j < N; j++)
            if (!read_full(cfd[j], &hs[j], sizeof(Hello)) || !read_full(cfd[j], &all[size_t(j) * N], N * sizeof(QpInfo))) { printf("FAIL: hello\n"); return 1; }
        for (int j = 1; j < N; j++)
            if (!write_full(cfd[j], hs.data(), N * sizeof(Hello)) || !write_full(cfd[j], all.data(), all.size() * sizeof(QpInfo))) { printf("FAIL: hello\n"); return 1; }
    } else if (!write_full(cfd[0], &hello, sizeof(hello)) || !write_full(cfd[0], mine.data(), N * sizeof(QpInfo)) ||
               !read_full(cfd[0], hs.data(), N * sizeof(Hello)) || !read_full(cfd[0], all.data(), all.size() * sizeof(QpInfo))) {
        printf("FAIL: hello\n"); return 1;
    }
    for (int q = 0; q < N; q++)
        if (hs[q].magic != MAGIC || int(hs[q].rank) != q || hs[q].size != S || hs[q].iters != uint64_t(K) || hs[q].coll != uint64_t(c) ||
            hs[q].runs != runs) { printf("FAIL: hello from rank %d (--ranks, --coll, --size, --iters and --runs must match)\n", q); return 1; }
    for (int q = 0; q < N; q++) {
        if (q == k) continue;
        theirs[q] = all[size_t(q) * N + k];
        ibv_qp_attr a{};
        a.qp_state = IBV_QPS_RTR; a.path_mtu = std::min(pattr.active_mtu, IBV_MTU_4096); a.dest_qp_num = theirs[q].qpn;
        a.rq_psn = theirs[q].psn; a.max_dest_rd_atomic = 1; a.min_rnr_timer = 12;
        a.ah_attr.is_global = 1; a.ah_attr.port_num = 1; a.ah_attr.grh.sgid_index = uint8_t(gid_idx); a.ah_attr.grh.hop_limit = 64;
        memcpy(a.ah_attr.grh.dgid.raw, theirs[q].gid, 16);
        if (ibv_modify_qp(qp[q], &a, IBV_QP_STATE | IBV_QP_AV | IBV_QP_PATH_MTU | IBV_QP_DEST_QPN | IBV_QP_RQ_PSN |
                          IBV_QP_MAX_DEST_RD_ATOMIC | IBV_QP_MIN_RNR_TIMER)) { printf("FAIL: QP RTR (peer %d)\n", q); return 1; }
        ibv_qp_attr b{};
        b.qp_state = IBV_QPS_RTS; b.timeout = 14; b.retry_cnt = 7; b.rnr_retry = 7; b.sq_psn = mine[q].psn; b.max_rd_atomic = 1;
        if (ibv_modify_qp(qp[q], &b, IBV_QP_STATE | IBV_QP_TIMEOUT | IBV_QP_RETRY_CNT | IBV_QP_RNR_RETRY | IBV_QP_SQ_PSN |
                          IBV_QP_MAX_QP_RD_ATOMIC)) { printf("FAIL: QP RTS (peer %d)\n", q); return 1; }
    }
    if (!barrier()) { printf("FAIL: barrier\n"); return 1; }
    printf("rank %d of %d (%s, gid %d, mtu %d, %s): up; %s, %lu B per rank (chunk %lu, block %lu), %d iterations a run, %d runs"
           " (the first a warm-up)%s%s\n", k, N, devname.c_str(), gid_idx, 128 << pattr.active_mtu, ibv_port_state_str(pattr.state),
           NAMES[c], (unsigned long) S, (unsigned long) C, (unsigned long) BLK, K, runs, acked ? ", ACKED" : "",
           inline_flag ? ", inline flags" : "");

    // ---- posting ----
    std::vector<uint64_t> posted(N, 0), signaled(N, 0), completed_sig(N, 0);   // per QP; completions counted per signaled WR
    std::vector<uint64_t> unsig_run(N, 0);
    uint64_t *fsrc = reinterpret_cast<uint64_t *>(va + FSRC);
    uint32_t fslot = 0;
    bool timeout = false;
    int cq_err = 0;
    auto reap = [&](int q, uint64_t want_sig) {      // until want_sig signaled WRs of QP q have completed
        ibv_wc wc[16];
        const auto tw = std::chrono::steady_clock::now();
        while (completed_sig[q] < want_sig) {
            const int n = ibv_poll_cq(cq[q], 16, wc);
            for (int i = 0; i < n; i++) { if (wc[i].status != IBV_WC_SUCCESS && !cq_err) { cq_err = wc[i].status; printf("FAIL: completion %s\n", ibv_wc_status_str(wc[i].status)); } completed_sig[q]++; }
            if (n < 0 || cq_err) { timeout = true; return; }
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
        }
    };
    auto post = [&](int q, uint64_t loff, uint64_t roff, uint64_t len, bool is_inline) {
        // send-queue space: every SIGNAL_EVERY-th WR is signaled (always, in --acked every WR), so a full queue drains
        if (posted[q] - completed_sig[q] * (acked ? 1 : SIGNAL_EVERY) >= SQ_DEPTH - SIGNAL_EVERY) reap(q, completed_sig[q] + 1);
        if (timeout) return;
        const bool sig = acked || ++unsig_run[q] % SIGNAL_EVERY == 0;
        ibv_sge sge{reinterpret_cast<uint64_t>(va + loff), uint32_t(len), mr->lkey};
        ibv_send_wr wr{}, *bad = nullptr;
        wr.wr_id = posted[q]; wr.sg_list = &sge; wr.num_sge = 1; wr.opcode = IBV_WR_RDMA_WRITE;
        wr.send_flags = (sig ? IBV_SEND_SIGNALED : 0) | (is_inline ? IBV_SEND_INLINE : 0);
        wr.wr.rdma.remote_addr = theirs[q].addr + roff; wr.wr.rdma.rkey = theirs[q].rkey;
        if (ibv_post_send(qp[q], &wr, &bad)) { printf("FAIL: ibv_post_send\n"); timeout = true; return; }
        posted[q]++;
        if (sig) signaled[q]++;
    };
    auto spin = [&](uint64_t off, uint64_t v) {
        const volatile uint64_t *w = reinterpret_cast<volatile uint64_t *>(va + off);
        const auto tw = std::chrono::steady_clock::now();
        while (*w < v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { timeout = true; return; }
    };
    std::vector<std::vector<Op>> iters_ops;
    for (int i = 1; i <= K; i++) { iters_ops.emplace_back(); program(i, iters_ops.back()); }

    std::vector<double> per_iter_us;
    int errors = 0;
    for (int r = 0; r < runs && !timeout; r++) {
        if (!barrier()) { printf("FAIL: barrier\n"); return 1; }
        const uint64_t base = uint64_t(r) * uint64_t(K);
        const auto t0 = std::chrono::steady_clock::now();
        for (int i = 1; i <= K && !timeout; i++) {
            const uint64_t v = base + uint64_t(i);
            for (const Op &o : iters_ops[size_t(i - 1)]) {
                if (timeout) break;
                switch (o.t) {
                case Op::COPY:   post(o.peer, o.a, o.o, o.len, false); break;
                case Op::SIGNAL:
                    fsrc[fslot] = v; post(o.peer, FSRC + 8 * uint64_t(fslot), o.o, 8, inline_flag); fslot = (fslot + 1) % FSLOTS;
                    if (acked) reap(o.peer, signaled[o.peer]);    // --acked: every WR of this peer ACKed
                    break;
                case Op::WAIT:   spin(o.a, v); break;
                case Op::REDUCE: reduce_cpu(reinterpret_cast<int32_t *>(va + o.a), reinterpret_cast<int32_t *>(va + o.b),
                                            reinterpret_cast<int32_t *>(va + o.o), o.len); break;
                }
            }
        }
        const auto t1 = std::chrono::steady_clock::now();
        if (timeout) {
            printf("FAIL run %d: timed out (flags", r);
            for (int w = 0; w < N; w++) if (w != k) printf(" %lu", (unsigned long) *reinterpret_cast<volatile uint64_t *>(va + blk(k, w) + FLGS));
            printf(")\n");
            errors++; break;
        }
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count() / K;
        printf("%s run %d: %.2f us per %s\n", r ? "    " : "warm", r, us, NAMES[c]);
        if (r) per_iter_us.push_back(us);
        for (int q = 0; q < N; q++) if (q != k) reap(q, signaled[q]);   // outside the timer
    }
    const bool synced = errors == 0 && barrier();

    const uint8_t *res = va;
    const uint64_t par = (K & 1) ? B : 0;
    auto word = [&](uint64_t off, uint64_t j) { return reinterpret_cast<const int32_t *>(res + off)[j]; };
    auto sum = [&](uint64_t j) { int32_t s = 0; for (int w = 0; w < N; w++) s += input(w, j); return s; };
    uint64_t bad = 0, n = 0;
    auto chk = [&](int32_t got, int32_t want) { n++; bad += got != want; };
    if (errors == 0) {
        for (int w = 0; w < N; w++) {
            if (w == k) continue;
            const uint64_t b = blk(k, w) + par;
            switch (c) {
            case AG:  for (uint64_t j = 0; j < S / 4; j++) chk(word(b, j), input(w, j)); break;
            case A2A: for (uint64_t j = 0; j < clen(k) / 4; j++) chk(word(b, j), input(w, coff(k) / 4 + j)); break;
            case BC:  if (w == 0) for (uint64_t j = 0; j < S / 4; j++) chk(word(b, j), input(0, j)); break;
            default: break;
            }
        }
        if (c == RS) for (uint64_t j = 0; j < clen(k) / 4; j++) chk(word(OUT, j), sum(coff(k) / 4 + j));
        if (c == AR_DIRECT) for (uint64_t j = 0; j < S / 4; j++) chk(word(OUT, j), sum(j));
        if (c == AR_RING) {
            const int own = (k + 1) % N;
            for (uint64_t j = 0; j < clen(own) / 4; j++) chk(word(OUT + coff(own), j), sum(coff(own) / 4 + j));
            const uint64_t ag = blk(k, prev) + par + uint64_t(N - 1) * C;
            for (int tt = 0; tt < N - 1; tt++) {
                const int ch = (k - tt + N) % N;
                for (uint64_t j = 0; j < clen(ch) / 4; j++) chk(word(ag + uint64_t(tt) * C, j), sum(coff(ch) / 4 + j));
            }
        }
        printf("rank %d: %lu of %lu result words wrong\n", k, (unsigned long) bad, (unsigned long) n);
        errors += bad != 0;
    }
    if (!per_iter_us.empty()) {
        printf("rank %d %s %lu B (us per collective, %zu runs, median [min max]): %.2f [%.2f %.2f]\n", k, NAMES[c], (unsigned long) S,
               per_iter_us.size(), pct(per_iter_us, 50), pct(per_iter_us, 0), pct(per_iter_us, 100));
        if (!out.empty()) { FILE *f = fopen(out.c_str(), "w"); if (f) { for (double v : per_iter_us) fprintf(f, "%.3f\n", v); fclose(f); } }
    }
    if (synced) barrier();
    for (int fd : cfd) if (fd >= 0) ::close(fd);
    for (int q = 0; q < N; q++) if (qp[q]) { ibv_destroy_qp(qp[q]); ibv_destroy_cq(cq[q]); }
    ibv_dereg_mr(mr); ibv_dealloc_pd(pd); ibv_close_device(ctx); ibv_free_device_list(dl);
    printf(errors ? "VERBS COLL FAIL\n" : "VERBS COLL PASS\n");
    return errors ? 1 : 0;
}
