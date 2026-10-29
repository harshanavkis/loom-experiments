/*
 * rdma_colln - E5's RDMA (pull) baseline at N ranks: the collectives of ce_colln (Coyote examples/loom_ce/sw) over
 * CPU-posted RDMA WRITEs (perf_rdma-qdma), the same steps, layout and chunks. rdma_coll is the two-rank tool the paper's
 * two-rank numbers come from.
 *
 * One QP per pair of ranks: on each U280 one cThread per peer, every one of them mapping this rank's whole buffer
 *   [region VT (ce_colln's layout) | flag sources 4 KiB | done words 4 KiB (V80 ranks)]
 * The CPU posts every COPY (one WRITE; the U280 reads the payload from the region) and every SIGNAL (an 8 B WRITE from a
 * flag-source word, behind the data on the same QP). Waits and reductions run where the data is:
 *   --host   (host memory, as ce_colln --engine ptdma) the CPU waits for flags in host memory and reduces (int32, one thread)
 *   default  (V80 memory) a V80 program runs the waits and reductions and, after each group of them, signals a done word in
 *            host memory; the CPU waits for that word before it posts the next copy (rdma_coll's per-step pattern)
 * --acked: every SIGNAL waits until all WRITEs to that peer have completed (its RC ACK; the source may be reused then).
 * --acked-step (2026-10-24, owner: follow existing collectives): the step's COPYs and SIGNALs go to every peer first; the
 * completions of all peers are collected once, before the step's first WAIT/REDUCE and at the end of an iteration, as
 * NVSHMEM's put-with-signal + quiet and DeepEP's normal kernels do (NCCL waits per buffer slot, DeepEP's decode kernels
 * never). --acked made a rank wait for each peer's ACK before posting to the next peer.
 * --read-ahead M: the V80 window's read-ahead for the U280's payload reads (6 = WINDOW, the one mode used), off at the end.
 * Several ranks on one host (--host only; 2026-10-22, QP sharing, as ce_colln): ranks with the same --hosts entry are on one
 * host. Each rank's buffer is a 2 MiB hugetlbfs file (/dev/hugepages/loomrcolln_<port>_<rank>, mapped shared), so a peer on
 * the same host gets its data by a CPU copy (copy, sfence, the last 8 B; the flag after an sfence), without a QP; every pair
 * on different hosts has its own QP, as before (an RDMA QP belongs to one process: it posts through the owner's cThread
 * and lands in the owner's memory).
 *
 * --stage (--host only; 2026-10-24, owner: real RDMA stacks stage - DeepEP internode_ll.cu:102-164, NCCL prims_simple.h:143
 * unless registered): every RDMA COPY is first copied, in pieces of 512 KiB (the model's STAGE_COPY chunk, NCCL's 4 MiB
 * connection buffer / 8 slots), from where its data is (the user buffer: input, reduction output, a forwarded block) into
 * that QP's registered send buffer behind the done words, then sfence, then the piece is posted from there (one WR per
 * piece). SIGNALs are not staged (NCCL write-with-imm, DeepEP's atomic signal), nor are the CPU copies to a peer on this
 * host. Each QP's send buffer has two halves of B bytes (the most one iteration sends to one peer) that alternate per
 * iteration; a half is reused only once the WRITEs that read it two iterations earlier have completed.
 *
 * --post-lock (2026-10-24, owner: 4 ranks on 2 hosts lose packets wherever both processes of a card post at once): the
 * ranks on one host take a shared spinlock (/dev/shm/loomrcolln_lock_<port>, one word) around each post (invoke), so only one
 * process posts to the card at a time - the single poster of CREED's multi-QP evaluation (BALBOA_AE bandwidth_distribution:
 * one thread posts for all QPs). Only the post is serialized; transfers and completion waits are not. Prints how many posts
 * found the lock held.
 *
 * --rank r0,r1,... (2026-10-24, owner: "do the balboa thing"): several ranks in ONE process, one thread each, as CREED's
 * multi-QP evaluation runs every QP of a card in one process (BALBOA_AE bandwidth_distribution: one pid, one cThread per
 * QP). 4 ranks on 2 hosts with one process per rank lose packets wherever both processes of a card send, also with
 * --post-lock (posts serialized); in one process the card sees one pid. Each thread runs exactly the per-rank code.
 *
 * --cap B [--cap-piece P] (2026-10-25, owner: Coyote RoCE loses packets with several busy WRITE QPs; Loom on the same stack
 * keeps at most 16 packets = 64 KiB in flight per card): at most B bytes of WRITEs posted and not yet completed over all QPs
 * of this rank (one rank per card = card-wide); every WRITE goes out in pieces of P bytes (default 16 KiB), each posted once
 * it fits. Prints how many pieces had to wait.
 *
 * --cmd-guard T (2026-10-25): cThread::postCmd counts each cThread's own posts and reads the vFPGA's command-FIFO fill
 * (CTRL_REG) only past CMD_FIFO_DEPTH 32 - CMD_FIFO_THR 10, so a rank posting through several QPs (one cThread each) can
 * overrun the shared 32-deep FIFO, which drops commands silently (rdma_mqp one-way 3-4 QPs: 3-6 of 40 WRs per QP never ran;
 * with the guard 40/40). The rank keeps an estimate of the fill (the last value read + its posts since) and, when the estimate
 * exceeds T, reads CTRL_REG until the fill is <= T before posting. One rank per card (as at 3 ranks) = card-wide.
 *
 * --sig16 (2026-10-25): every SIGNAL is a 16 B WRITE (the flag + 8 B pad; flag slots 16 B apart) instead of 8 B. Coyote's
 * icrc.sv drops the packet right behind one whose length is a multiple of 64 B, and an 8 B WRITE is exactly 64 B on the wire
 * (IPv4 20 + UDP 8 + BTH 12 + RETH 16 + 8): back-to-back signals to two peers lost one (RTL testbench tb/roce2, rdma_mqp on
 * the testbed). A 16 B signal is 72 B.
 *
 * --flag-in-data (2026-10-25, owner; --host only): no SIGNAL behind a COPY; the flag is the COPY's last 8 B (written into the
 * source before the post), and the receiver polls the last 8 B of the block it receives. Blocks keep their length (8 B of
 * payload become the flag), so no packet length changes; the result check skips the last 8 B of every block. The broadcast's
 * acknowledgement to the root carries no data and stays a SIGNAL.
 *
 *   rdma_colln --rank r --ranks N --hosts ip0,ip1,... --coll C --size S [--iters K] [--runs R] [--port P] [--sq N]
 *              [--host [--stage] | --read-ahead M] [--acked] [--post-lock] [--cap B [--cap-piece P]] [--cmd-guard T]
 *              [--sig16 | --flag-in-data] [--out FILE]
 */
#include <arpa/inet.h>
#include <fcntl.h>
#include <immintrin.h>
#include <netinet/in.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/ce_prog.hpp"
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"

namespace {
constexpr uint32_t MAGIC = 0x52434F4E;      // "RCON"
constexpr int MAXR = 8;
struct Hello { uint32_t magic, rank; uint64_t size, iters, coll; int64_t runs; uint64_t stage, post_lock, sig16, fid; };
constexpr uint64_t HUGE2M = 2ULL << 20;
std::string lock_file(uint16_t port) { return "/dev/shm/loomrcolln_lock_" + std::to_string(port); }
std::string region_file(uint16_t port, int rank) { return "/dev/hugepages/loomrcolln_" + std::to_string(port) + "_" + std::to_string(rank); }

void *reserve_va(uint64_t len) {
    constexpr uint64_t HUGE = 2ULL << 20;
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}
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
enum Coll { AG, A2A, RS, AR_RING, AR_DIRECT, BC, SHIFT, NCOLL };   // shift (2026-10-27): a traffic probe, as ce_colln
const char *NAMES[NCOLL] = {"ag", "a2a", "rs", "ar_ring", "ar_direct", "bc", "shift"};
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
    std::string hosts_s, out, cname;
    std::string rank_s;
    int N = 0, K = 0, runs = 6, read_ahead = 0, guard = -1;
    bool host = false, acked = false, acked_step = false, stage = false, post_lock = false, sig16 = false, fid = false;
    uint16_t port = 23000;
    uint32_t sq = 32;
    uint64_t S = 65536, cap = 0, cpiece = 16384;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--rank" && i + 1 < argc)         rank_s = argv[++i];
        else if (a == "--ranks" && i + 1 < argc)   N = atoi(argv[++i]);
        else if (a == "--hosts" && i + 1 < argc)   hosts_s = argv[++i];
        else if (a == "--port" && i + 1 < argc)    port = uint16_t(atoi(argv[++i]));
        else if (a == "--coll" && i + 1 < argc)    cname = argv[++i];
        else if (a == "--size" && i + 1 < argc)    S = strtoull(argv[++i], nullptr, 0);
        else if (a == "--iters" && i + 1 < argc)   K = atoi(argv[++i]);
        else if (a == "--runs" && i + 1 < argc)    runs = atoi(argv[++i]);
        else if (a == "--sq" && i + 1 < argc)      sq = uint32_t(atoi(argv[++i]));
        else if (a == "--out" && i + 1 < argc)     out = argv[++i];
        else if (a == "--read-ahead" && i + 1 < argc) read_ahead = atoi(argv[++i]);
        else if (a == "--host")                    host = true;
        else if (a == "--acked")                   acked = true;
        else if (a == "--acked-step")              acked_step = true;
        else if (a == "--stage")                   stage = true;
        else if (a == "--post-lock")               post_lock = true;
        else if (a == "--cap" && i + 1 < argc)     cap = strtoull(argv[++i], nullptr, 0);
        else if (a == "--cap-piece" && i + 1 < argc) cpiece = strtoull(argv[++i], nullptr, 0);
        else if (a == "--cmd-guard" && i + 1 < argc) guard = atoi(argv[++i]);
        else if (a == "--sig16")                   sig16 = true;
        else if (a == "--flag-in-data")            fid = true;
        else { N = 0; break; }
    }
    std::vector<int> myranks;   // --rank r0,r1,...: the ranks of this process, one thread each
    { std::stringstream ss(rank_s); std::string r; while (std::getline(ss, r, ',')) if (!r.empty()) myranks.push_back(atoi(r.c_str())); }
    if (myranks.empty()) myranks.push_back(-1);   // -> the usage message
    auto rank_main = [=](const int k) mutable -> int {
    std::vector<std::string> hosts;
    { std::stringstream ss(hosts_s); std::string h; while (std::getline(ss, h, ',')) if (!h.empty()) hosts.push_back(h); }
    auto same = [&](int q) { return q != k && hosts[size_t(q)] == hosts[size_t(k)]; };   // a peer on this host
    int nsame = 0, nremote = 0;
    if (int(hosts.size()) == N && k >= 0 && k < N) for (int q = 0; q < N; q++) if (q != k) (same(q) ? nsame : nremote)++;
    const int c = int(std::find(NAMES, NAMES + NCOLL, cname) - NAMES);
    const uint64_t NN = uint64_t(N > 0 ? N : 1);
    const uint64_t C = ((S + NN * 128 - 1) / (NN * 128)) * 128;
    auto coff = [&](int j) { return std::min(S, uint64_t(j) * C); };
    auto clen = [&](int j) { return std::min(S, uint64_t(j + 1) * C) - coff(j); };
    uint64_t B = S;
    if (c == A2A || c == RS) B = C;
    else if (c == AR_RING) B = 2 * uint64_t(N - 1) * C;
    const uint64_t IN = 0, OUT = S, TMP = 2 * S, BLK0 = pages(3 * S), BLK = pages(2 * B + 4096);
    const uint64_t VT = BLK0 + uint64_t(N > 1 ? N - 1 : 0) * BLK, FLGS = 2 * B;
    const uint64_t FSRC = VT, DONE = VT + 4096, STG = VT + 8192, SPIECE = 512 * 1024;   // done: one word per group of WAIT/REDUCE
    const uint64_t TOTAL = STG + (stage ? uint64_t(N > 1 ? N - 1 : 0) * 2 * B : 0);       // --stage: a send buffer per QP
    const uint32_t FSLOTS = sig16 ? 256 : 512;    // flag sources: one 4 KiB page
    const uint64_t FS = sig16 ? 16 : 8;            // signal size = flag slot spacing
    if (!K) K = S <= 65536 ? 200 : S <= (1ULL << 20) ? 50 : 10;
    if (N < 2 || N > MAXR || k < 0 || k >= N || int(hosts.size()) != N || c == NCOLL || S % 128 || S == 0 || runs < 2 || K < 1 ||
        sq == 0 || (host && read_ahead) || (!host && VT > land_v80::UWIN_SIZE - 4096) || 2 * uint64_t(N - 1) * 8 > 4096 ||
        (nsame && !host) || nremote == 0 || (stage && !host) || (cap && (cpiece == 0 || cpiece > cap)) || (fid && (!host || sig16))) {
        fprintf(stderr, "usage: %s --rank r --ranks N --hosts ip0,ip1,... --coll ag|a2a|rs|ar_ring|ar_direct|bc|shift --size S"
                " [--iters K] [--runs R >= 2] [--port P] [--sq N] [--host [--stage] | --read-ahead M] [--post-lock] [--cap B [--cap-piece P]] [--cmd-guard T] [--sig16 | --flag-in-data] [--out FILE] (region %lu B; several"
                " ranks on a host: --host only)\n", argv[0], (unsigned long) VT);
        return 2;
    }
    const int next = (k + 1) % N, prev = (k + N - 1) % N;
    auto idx = [&](int q, int w) { return w < q ? w : w - 1; };
    auto blk = [&](int q, int w) { return BLK0 + uint64_t(idx(q, w)) * BLK; };

    // ---- the steps of one iteration: as ce_colln ----
    auto program = [&](int i, std::vector<Op> &ops) {
        const uint64_t par = (i & 1) ? B : 0;
        // --flag-in-data: a copy carries its flag in its last 8 B (b = 1) and replaces copy + signal; the receiver waits on the
        // last 8 B of the block (rw: the block, rl: its length); without it, a copy, a signal to the flag slot, a wait on it
        auto copy = [&](uint64_t src, int q, uint64_t dst, uint64_t len) { if (len) ops.push_back({Op::COPY, q, src, fid ? 1u : 0u, dst, len}); };
        auto sig_ = [&](int q, uint64_t dst) { ops.push_back({Op::SIGNAL, q, 0, 0, dst, FS}); };
        auto sig  = [&](int q, uint64_t dst) { if (!fid) sig_(q, dst); };
        auto wait_ = [&](uint64_t a) { ops.push_back({Op::WAIT, -1, a, 0, 0, 8}); };
        auto waitd = [&](uint64_t flag, uint64_t rw, uint64_t rl) { wait_(fid ? rw + rl - 8 : flag); };
        auto red  = [&](uint64_t a, uint64_t b, uint64_t o, uint64_t len) { if (len) ops.push_back({Op::REDUCE, -1, a, b, o, len}); };
        auto chain = [&](uint64_t first, std::vector<uint64_t> pieces, uint64_t dst, uint64_t len) {
            uint64_t acc = first;
            const int n = int(pieces.size());
            for (int j = 0; j < n; j++) { const uint64_t o = ((n - 1 - j) % 2 == 0) ? dst : TMP; red(acc, pieces[j], o, len); acc = o; }
        };
        // peers in rotated order (k + 1, k + 2, ...): in step i every rank sends to k + i and receives from k - i, one
        // flow per link; in rank order all ranks would send to the same peer first (an incast on its link)
        std::vector<int> peers;
        for (int i = 1; i < N; i++) peers.push_back((k + i) % N);
        switch (c) {
        case AG:
        case AR_DIRECT:
            for (int q : peers) { copy(IN, q, blk(q, k) + par, S); sig(q, blk(q, k) + FLGS); }
            for (int w : peers) waitd(blk(k, w) + FLGS, blk(k, w) + par, S);
            if (c == AR_DIRECT) { std::vector<uint64_t> p; for (int w : peers) p.push_back(blk(k, w) + par); chain(IN, p, OUT, S); }
            break;
        case A2A:
        case RS:
            for (int q : peers) { copy(IN + coff(q), q, blk(q, k) + par, clen(q)); sig(q, blk(q, k) + FLGS); }
            for (int w : peers) waitd(blk(k, w) + FLGS, blk(k, w) + par, clen(k));
            if (c == RS) { std::vector<uint64_t> p; for (int w : peers) p.push_back(blk(k, w) + par); chain(IN + coff(k), p, OUT, clen(k)); }
            break;
        case AR_RING: {
            const uint64_t mine = blk(k, prev) + par, theirs = blk(next, k) + par;
            for (int t = 0; t < N - 1; t++) {
                const int s = (k - t + N) % N, r = (k - t - 1 + 2 * N) % N;
                copy((t == 0 ? IN : OUT) + coff(s), next, theirs + uint64_t(t) * C, clen(s));
                sig(next, blk(next, k) + FLGS + FS * uint64_t(t));
                waitd(blk(k, prev) + FLGS + FS * uint64_t(t), mine + uint64_t(t) * C, clen(r));
                red(IN + coff(r), mine + uint64_t(t) * C, OUT + coff(r), clen(r));
            }
            for (int t = 0; t < N - 1; t++) {
                const int s = (k + 1 - t + N) % N;
                const uint64_t ag = uint64_t(N - 1) * C;
                copy(t == 0 ? OUT + coff(s) : mine + ag + uint64_t(t - 1) * C, next, theirs + ag + uint64_t(t) * C, clen(s));
                sig(next, blk(next, k) + FLGS + FS * uint64_t(N - 1 + t));
                waitd(blk(k, prev) + FLGS + FS * uint64_t(N - 1 + t), mine + ag + uint64_t(t) * C, clen((k - t + N) % N));
            }
            break;
        }
        case SHIFT:   // every card sends to one peer and receives from another (= ag at 2 ranks)
            copy(IN, next, blk(next, k) + par, S); sig(next, blk(next, k) + FLGS);
            waitd(blk(k, prev) + FLGS, blk(k, prev) + par, S);
            break;
        case BC:
            if (k == 0) {
                for (int q : peers) { copy(IN, q, blk(q, 0) + par, S); sig(q, blk(q, 0) + FLGS); }
                for (int w : peers) wait_(blk(0, w) + FLGS + FS);                     // the acknowledgements: signals
            } else { waitd(blk(k, 0) + FLGS, blk(k, 0) + par, S); sig_(0, blk(0, k) + FLGS + FS); }
            break;
        }
    };

    // ---- --post-lock: the spinlock word every rank on this host shares (made before the hello, so all map the same file) ----
    std::atomic<uint64_t> *plock = nullptr;
    if (post_lock) {
        const int lfd = ::open(lock_file(port).c_str(), O_CREAT | O_RDWR, 0600);
        void *m = lfd < 0 || ::ftruncate(lfd, 4096) < 0 ? MAP_FAILED : mmap(nullptr, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, lfd, 0);
        if (lfd >= 0) ::close(lfd);
        if (m == MAP_FAILED) { printf("FAIL: lock file %s: %s\n", lock_file(port).c_str(), strerror(errno)); return 1; }
        plock = static_cast<std::atomic<uint64_t> *>(m);
    }

    // ---- QP cThreads (one per peer on another host), the buffer mapped into each ----
    std::vector<std::unique_ptr<coyote::cThread>> t(N);
    for (int q = 0; q < N; q++) if (q != k && !same(q)) t[q] = std::make_unique<coyote::cThread>(0, getpid(), 0);
    std::unique_ptr<coyote::cThread> v80;
    std::unique_ptr<land_v80::Landing> L;
    uint8_t *va = nullptr;
    const uint64_t TOTALH = (TOTAL + HUGE2M - 1) & ~(HUGE2M - 1);   // the buffer file, whole 2 MiB pages
    if (host) {
        // 2 MiB pages as getMem(HPF), but a shared hugetlbfs file, so a peer on this host can map it
        const std::string fn = region_file(port, k);
        const int rfd = ::open(fn.c_str(), O_CREAT | O_RDWR | O_TRUNC, 0600);
        if (rfd < 0 || ::ftruncate(rfd, off_t(TOTALH)) < 0) { printf("FAIL: buffer file %s: %s\n", fn.c_str(), strerror(errno)); return 1; }
        void *m = mmap(nullptr, TOTALH, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE, rfd, 0);
        ::close(rfd);
        if (m == MAP_FAILED) { printf("FAIL: no huge pages for %s (%lu B): %s\n", fn.c_str(), (unsigned long) TOTALH, strerror(errno)); return 1; }
        va = static_cast<uint8_t *>(m);
        memset(va, 0, TOTALH);
        for (int q = 0; q < N; q++) if (t[q]) t[q]->userMap(va, TOTALH);
        int32_t *in = reinterpret_cast<int32_t *>(va);
        for (uint64_t j = 0; j < S / 4; j++) in[j] = input(k, j);
    } else {
        v80 = std::make_unique<coyote::cThread>(0, getpid(), 0, nullptr, "loom_versal_fpga");
        L = std::make_unique<land_v80::Landing>(*v80, VT);
        int32_t *in = reinterpret_cast<int32_t *>(L->buf);
        for (uint64_t j = 0; j < S / 4; j++) in[j] = input(k, j);
        v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{L->buf, VT});
        va = static_cast<uint8_t *>(reserve_va(TOTAL));
        for (int q = 0; q < N; q++) if (q != k) t[q]->importDmabuf(L->export_fd(), va);
        if (mmap(va + VT, 8192, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0) == MAP_FAILED) {
            printf("FAIL: mmap\n"); return 1;
        }
        memset(va + VT, 0, 8192);
        for (int q = 0; q < N; q++) if (q != k) t[q]->userMap(va + VT, 8192);
    }

    // ---- control mesh (rank 0 = hub), then one QP per pair in a fixed order ----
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
    std::vector<Hello> hs(N);
    Hello mine{MAGIC, uint32_t(k), S, uint64_t(K), uint64_t(c), runs, uint64_t(stage), uint64_t(post_lock), uint64_t(sig16), uint64_t(fid)};
    if (k == 0) {
        hs[0] = mine;
        for (int j = 1; j < N; j++) if (!read_full(cfd[j], &hs[j], sizeof(Hello))) { printf("FAIL: hello\n"); return 1; }
        for (int j = 1; j < N; j++) if (!write_full(cfd[j], hs.data(), N * sizeof(Hello))) { printf("FAIL: hello\n"); return 1; }
    } else if (!write_full(cfd[0], &mine, sizeof(mine)) || !read_full(cfd[0], hs.data(), N * sizeof(Hello))) { printf("FAIL: hello\n"); return 1; }
    for (int q = 0; q < N; q++)
        if (hs[q].magic != MAGIC || int(hs[q].rank) != q || hs[q].size != S || hs[q].iters != uint64_t(K) || hs[q].coll != uint64_t(c) ||
            hs[q].runs != runs || hs[q].stage != uint64_t(stage) || hs[q].post_lock != uint64_t(post_lock) || hs[q].sig16 != uint64_t(sig16) || hs[q].fid != uint64_t(fid)) {
            printf("FAIL: hello from rank %d (--ranks, --coll, --size, --iters, --runs, --stage and --post-lock must match)\n", q); return 1;
        }
    // peers on this host: their buffer files, mapped shared (every rank made its file before the hello)
    std::vector<uint8_t *> peer(N, nullptr);
    for (int q = 0; q < N; q++) if (same(q)) {
        const int pfd = ::open(region_file(port, q).c_str(), O_RDWR);
        void *m = pfd < 0 ? MAP_FAILED : mmap(nullptr, TOTALH, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE, pfd, 0);
        if (pfd >= 0) ::close(pfd);
        if (m == MAP_FAILED) { printf("FAIL: buffer of rank %d on this host: %s\n", q, strerror(errno)); return 1; }
        peer[q] = static_cast<uint8_t *>(m);
    }
    int pair = 0;
    for (int i = 0; i < N; i++) for (int j = i + 1; j < N; j++, pair++) {
        if (!barrier()) { printf("FAIL: barrier before pair %d-%d\n", i, j); return 1; }
        if (hosts[size_t(i)] == hosts[size_t(j)]) continue;   // one host: CPU copies, no QP
        const uint16_t qport = uint16_t(port + 2 + 2 * pair);
        void *m = nullptr;
        if (k == i) m = t[j]->initRDMA(TOTAL, qport, nullptr, va);
        else if (k == j) {
            for (int a = 0; a < 100 && !m; a++) {
                try { usleep(200000); m = t[i]->initRDMA(TOTAL, qport, hosts[i].c_str(), va); }
                catch (const std::exception &e) { if (a == 99) printf("FAIL: QP %d-%d: %s\n", i, j, e.what()); }
            }
        } else continue;
        if (!m) { printf("FAIL: initRDMA pair %d-%d\n", i, j); return 1; }
    }

    // ---- V80 rank: the program of waits and reductions, a done word after each group ----
    std::unique_ptr<ce_prog::Program> pr;
    std::vector<std::vector<Op>> iters_ops;
    std::vector<std::vector<uint64_t>> need;    // per iteration, per op: the done count the CPU waits for before a COPY/SIGNAL
    volatile uint64_t *done = reinterpret_cast<uint64_t *>(va + DONE);
    for (int i = 1; i <= K; i++) { iters_ops.emplace_back(); program(i, iters_ops.back()); }
    uint64_t groups_per_iter = 0;
    {   // count the groups of WAIT/REDUCE in one iteration (the same for every iteration)
        bool in_grp = false;
        for (const Op &o : iters_ops[0]) {
            const bool dev = o.t == Op::WAIT || o.t == Op::REDUCE;
            if (dev && !in_grp) groups_per_iter++;
            in_grp = dev;
        }
    }
    if (!host) {
        uint8_t *me = reinterpret_cast<uint8_t *>(L->buf);
        uint64_t *d = const_cast<uint64_t *>(done);
        pr = std::make_unique<ce_prog::Program>(*v80);
        for (int i = 1; i <= K; i++) {
            const std::vector<Op> &ops = iters_ops[size_t(i - 1)];
            uint64_t g = 0;
            for (size_t n = 0; n < ops.size(); n++) {
                const Op &o = ops[n];
                if (o.t == Op::WAIT) pr->add(ce_prog::wait(me + o.a, i));
                else if (o.t == Op::REDUCE) pr->add(ce_prog::reduce(me + o.a, me + o.b, me + o.o, o.len, true));
                else continue;
                const bool last = n + 1 == ops.size() || !(ops[n + 1].t == Op::WAIT || ops[n + 1].t == Op::REDUCE);
                if (last) { pr->add(ce_prog::signal(d + g, i)); g++; }   // group g's done word = the iteration (+ RUN_BASE)
            }
        }
        if (pr->size() > ce_prog::N_PROG) { printf("FAIL: %zu program entries (at most %u): fewer --iters\n", pr->size(), ce_prog::N_PROG); return 1; }
        pr->load();
        for (int line : {60, 58, 56}) (void) L->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];   // every mode off first
        if (read_ahead & 1) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 61 * 64) / 8];
        if (read_ahead & 2) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 59 * 64) / 8];
        if (read_ahead & 4) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 57 * 64) / 8];
        const land_v80::Counters c0 = land_v80::Counters::read(L->win);
        printf("V80 window read-ahead %s, axi_main read-ahead %s, streams %s\n", c0.v[14] ? "ON" : "off", c0.x[0] ? "ON" : "off",
               c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT");
    }
    for (int q = 0; q < N; q++) if (t[q]) t[q]->clearCompleted();
    if (!barrier()) { printf("FAIL: barrier\n"); return 1; }
    printf("rank %d of %d (%s): up; %s, %lu B per rank (chunk %lu, block %lu, region %lu), %d iterations a run, %d runs (the first"
           " a warm-up), send queue %u%s%s%s%s%s%s%s\n", k, N, host ? "host memory, CPU waits and reduces" : "V80", NAMES[c], (unsigned long) S,
           (unsigned long) C, (unsigned long) BLK, (unsigned long) VT, K, runs, sq,
           pr ? (", " + std::to_string(pr->size()) + " entries").c_str() : "", acked ? ", ACKED" : "",
           nsame ? (", " + std::to_string(nsame) + " peer(s) on this host by CPU copy, " + std::to_string(nremote) + " QP(s)").c_str() : "",
           stage ? ", STAGED (512 KiB copies into a registered send buffer per QP)" : "",
           post_lock ? ", POST LOCK (one process posts to the card at a time)" : "",
           cap ? (", CAP " + std::to_string(cap) + " B in flight over all QPs, pieces of " + std::to_string(cpiece) + " B").c_str() : "",
           guard >= 0 ? (", CMD GUARD " + std::to_string(guard)).c_str() : "");

    // ---- posting ----
    std::vector<uint32_t> posted(N, 0), cdone(N, 0);
    uint64_t *fsrc = reinterpret_cast<uint64_t *>(va + FSRC);
    uint32_t fslot = 0;
    bool timeout = false;
    auto wait_done = [&](int q, uint32_t upto) {
        const auto tw = std::chrono::steady_clock::now();
        while (posted[q] - (cdone[q] = t[q]->checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)) > upto)
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
    };
    uint64_t lock_waits = 0;   // --post-lock: posts that found the lock held
    // --cmd-guard: the vFPGA's command-FIFO fill (CTRL_REG lane 0, as cThread::postCmd reads it)
    volatile __m256i *cnfg_avx = nullptr;
    if (guard >= 0) {
        const int fd = open("/dev/loom_fpga_0_v0", O_RDWR | O_SYNC);
        void *m = fd < 0 ? MAP_FAILED : mmap(nullptr, coyote::CNFG_AVX_REGION_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, coyote::MMAP_CNFG_AVX);
        if (m == MAP_FAILED) { printf("FAIL: --cmd-guard: cannot map the shell registers\n"); return 1; }
        cnfg_avx = static_cast<volatile __m256i *>(m);
    }
    auto cmd_fill = [&]() __attribute__((target("avx2"))) {
        const __m256i v = cnfg_avx[uint32_t(coyote::CnfgAvxRegs::CTRL_REG)];
        return uint32_t(_mm256_extract_epi32(v, 0));
    };
    uint32_t gest = 0;          // estimate of the fill: the last value read + this rank's posts since
    uint64_t guard_reads = 0, guard_waits = 0;
    // --cap: per QP the lengths of the posted, not yet completed WRITEs; reap() drops the completed ones
    std::vector<std::deque<uint32_t>> fl(N);
    std::vector<uint32_t> fdone(N, 0);
    uint64_t inflight = 0, cap_waits = 0;
    auto reap = [&]() {
        for (int q = 0; q < N; q++) {
            if (!t[q] || fl[q].empty()) continue;
            const uint32_t d = t[q]->checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE);
            while (fdone[q] != d && !fl[q].empty()) { inflight -= fl[q].front(); fl[q].pop_front(); fdone[q]++; }
        }
    };
    auto wr1 = [&](int q, uint64_t loff, uint64_t roff, uint64_t len) {
        if (posted[q] - cdone[q] >= sq) wait_done(q, sq - 1);
        if (timeout) return;
        coyote::rdmaSg sg; sg.local_offs = loff; sg.remote_offs = roff; sg.len = uint32_t(len);
        if (plock && plock->exchange(1, std::memory_order_acquire)) {   // --post-lock: held by the other rank of this host
            lock_waits++;
            while (plock->exchange(1, std::memory_order_acquire)) _mm_pause();
        }
        if (guard >= 0 && gest >= uint32_t(guard)) {
            guard_reads++;
            const auto tw = std::chrono::steady_clock::now();
            if ((gest = cmd_fill()) > uint32_t(guard)) guard_waits++;
            while (gest > uint32_t(guard)) {
                if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; if (plock) plock->store(0, std::memory_order_release); return; }
                gest = cmd_fill();
            }
        }
        t[q]->invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        gest++;
        if (plock) plock->store(0, std::memory_order_release);
        posted[q]++;
        if (cap) { fl[q].push_back(uint32_t(len)); inflight += len; }
    };
    auto wr = [&](int q, uint64_t loff, uint64_t roff, uint64_t len) {
        if (!cap) { wr1(q, loff, roff, len); return; }
        for (uint64_t o = 0; o < len && !timeout; o += cpiece) {
            const uint64_t n = std::min(cpiece, len - o);
            if (inflight + n > cap) {
                cap_waits++;
                const auto tw = std::chrono::steady_clock::now();
                while (inflight + n > cap && inflight) {
                    reap();
                    if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
                }
            }
            wr1(q, loff + o, roff + o, n);
        }
    };
    // --stage: an RDMA COPY as copies into this iteration's half of the QP's send buffer, each followed by sfence and its post
    uint64_t shalf = 0;
    std::vector<uint64_t> scur(N, 0);
    std::vector<std::array<uint32_t, 2>> smark(N, {0, 0});   // per QP: posts up to the end of the last iteration on that half
    auto post = [&](int q, uint64_t loff, uint64_t roff, uint64_t len) {
        if (!stage) { wr(q, loff, roff, len); return; }
        const uint64_t base = STG + uint64_t(idx(k, q)) * 2 * B + shalf * B;
        for (uint64_t o = 0; o < len && !timeout; o += SPIECE) {
            const uint64_t n = std::min(SPIECE, len - o), d = base + scur[q];
            memcpy(va + d, va + loff + o, n);
            _mm_sfence();
            wr(q, d, roff + o, n);
            scur[q] += n;
        }
    };
    auto stage_iter = [&](int i) {
        if (!stage) return;
        shalf = uint64_t(i & 1);
        for (int q = 0; q < N; q++) {
            if (!t[q]) continue;
            scur[q] = 0;
            smark[q][1 - shalf] = posted[q];
            if (cdone[q] < smark[q][shalf]) wait_done(q, posted[q] - smark[q][shalf]);
        }
    };
    auto spin = [&](const volatile uint64_t *w, uint64_t v) {
        const auto tw = std::chrono::steady_clock::now();
        while (*w < v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { timeout = true; return; }
    };

    std::vector<double> per_iter_us;
    int errors = 0;
    bool step_open = false;   // --acked-step: signals posted whose completions are not yet collected
    // 2026-10-27 (owner: the model's reductions from the collectives themselves): every reduce_cpu call of the timed runs,
    // (bytes, ns); printed as the median per call and length at the end
    std::vector<std::pair<uint64_t, double>> red_t;
    for (int r = 0; r < runs && !timeout; r++) {
        if (!barrier()) { printf("FAIL: barrier\n"); return 1; }
        const uint64_t base = uint64_t(r) * uint64_t(K);
        const auto t0 = std::chrono::steady_clock::now();
        if (pr) pr->start(base);
        for (int i = 1; i <= K && !timeout; i++) {
            const uint64_t v = base + uint64_t(i);
            const std::vector<Op> &ops = iters_ops[size_t(i - 1)];
            uint64_t g = 0;
            stage_iter(i);
            for (size_t n = 0; n < ops.size() && !timeout; n++) {
                const Op &o = ops[n];
                switch (o.t) {
                case Op::COPY:
                    if (o.b) { *reinterpret_cast<volatile uint64_t *>(va + o.a + o.len - 8) = v; _mm_sfence(); }   // --flag-in-data
                    if (same(o.peer)) {   // a peer on this host: the CPU copies, the last 8 B after the rest
                        uint8_t *d = peer[size_t(o.peer)] + o.o;
                        memcpy(d, va + o.a, o.len - 8);
                        _mm_sfence();
                        memcpy(d + o.len - 8, va + o.a + o.len - 8, 8);
                    } else post(o.peer, o.a, o.o, o.len);
                    if (o.b && !same(o.peer)) {   // --flag-in-data: this copy is also the signal
                        if (acked && !timeout) wait_done(o.peer, 0);
                        step_open = acked_step;
                    }
                    break;
                case Op::SIGNAL:
                    if (same(o.peer)) { _mm_sfence(); *reinterpret_cast<volatile uint64_t *>(peer[size_t(o.peer)] + o.o) = v; break; }
                    fsrc[FS / 8 * fslot] = v; if (sig16) fsrc[2 * fslot + 1] = v;
                    wr(o.peer, FSRC + FS * uint64_t(fslot), o.o, uint32_t(FS)); fslot = (fslot + 1) % FSLOTS;
                    if (acked && !timeout) wait_done(o.peer, 0);   // --acked: this peer's writes ACKed before going on
                    step_open = acked_step;                         // --acked-step: collected before the next WAIT/REDUCE
                    break;
                case Op::WAIT:
                case Op::REDUCE: {
                    if (step_open) { for (int q = 0; q < N && !timeout; q++) if (t[q]) wait_done(q, 0); step_open = false; }
                    const bool last = n + 1 == ops.size() || !(ops[n + 1].t == Op::WAIT || ops[n + 1].t == Op::REDUCE);
                    if (host) {
                        if (o.t == Op::WAIT) spin(reinterpret_cast<volatile uint64_t *>(va + o.a), v);
                        else {
                            const auto r0 = std::chrono::steady_clock::now();
                            reduce_cpu(reinterpret_cast<int32_t *>(va + o.a), reinterpret_cast<int32_t *>(va + o.b),
                                       reinterpret_cast<int32_t *>(va + o.o), o.len);
                            if (r) red_t.push_back({o.len, std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - r0).count()});
                        }
                    } else if (last) {
                        spin(done + g, v);   // the V80 finished this group
                        g++;
                    }
                    break;
                }
                }
            }
            if (step_open) { for (int q = 0; q < N && !timeout; q++) if (t[q]) wait_done(q, 0); step_open = false; }
        }
        const auto t1 = std::chrono::steady_clock::now();
        const bool fin = !pr || pr->finish(std::chrono::milliseconds(timeout ? 10 : 2000));   // ABORT on a timeout (rdma_coll 10-19)
        if (timeout || !fin) {
            printf("FAIL run %d: timed out (done %lu, engine %s)\n", r, (unsigned long) done[0],
                   pr ? (v80->getCSR(ce_prog::BUSY) ? "STILL BUSY" : "stopped") : "-");
            errors++; break;
        }
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count() / K;
        printf("%s run %d: %.2f us per %s\n", r ? "    " : "warm", r, us, NAMES[c]);
        if (r) per_iter_us.push_back(us);
        for (int q = 0; q < N; q++) if (t[q]) wait_done(q, 0);
    }
    const bool synced = errors == 0 && barrier();

    const uint8_t *res = va;
    if (!host) {
        if (v80->getCSR(ce_prog::BUSY)) { printf("FAIL: the engine did not stop; its buffers are left alone\n"); return 1; }
        L->pull();
        res = reinterpret_cast<uint8_t *>(L->buf);
    }
    const uint64_t par = (K & 1) ? B : 0;
    auto word = [&](uint64_t off, uint64_t j) { return reinterpret_cast<const int32_t *>(res + off)[j]; };
    auto sum = [&](uint64_t j) { int32_t s = 0; for (int w = 0; w < N; w++) s += input(w, j); return s; };
    uint64_t bad = 0, n = 0;
    auto chk = [&](int32_t got, int32_t want) { n++; bad += got != want; };
    auto chkb = [&](uint64_t j, uint64_t len, int32_t got, int32_t want) { if (!fid || 4 * j + 8 < len) chk(got, want); };   // flag words
    if (errors == 0) {
        for (int w = 0; w < N; w++) {
            if (w == k) continue;
            const uint64_t b = blk(k, w) + par;
            switch (c) {
            case AG:  for (uint64_t j = 0; j < S / 4; j++) chkb(j, S, word(b, j), input(w, j)); break;
            case A2A: for (uint64_t j = 0; j < clen(k) / 4; j++) chkb(j, clen(k), word(b, j), input(w, coff(k) / 4 + j)); break;
            case SHIFT: if (w == prev) for (uint64_t j = 0; j < S / 4; j++) chkb(j, S, word(b, j), input(w, j)); break;
            case BC:  if (w == 0) for (uint64_t j = 0; j < S / 4; j++) chkb(j, S, word(b, j), input(0, j)); break;
            default: break;
            }
        }
        if (c == RS) for (uint64_t j = 0; j < clen(k) / 4; j++) chkb(j, clen(k), word(OUT, j), sum(coff(k) / 4 + j));
        if (c == AR_DIRECT) for (uint64_t j = 0; j < S / 4; j++) chk(word(OUT, j), sum(j));
        if (c == AR_RING) {
            const int own = (k + 1) % N;
            for (uint64_t j = 0; j < clen(own) / 4; j++) chkb(j, clen(own), word(OUT + coff(own), j), sum(coff(own) / 4 + j));
            const uint64_t ag = blk(k, prev) + par + uint64_t(N - 1) * C;
            for (int tt = 0; tt < N - 1; tt++) {
                const int ch = (k - tt + N) % N;
                for (uint64_t j = 0; j < clen(ch) / 4; j++) chkb(j, clen(ch), word(ag + uint64_t(tt) * C, j), sum(coff(ch) / 4 + j));
            }
        }
        printf("rank %d: %lu of %lu result words wrong\n", k, (unsigned long) bad, (unsigned long) n);
        errors += bad != 0;
    }
    {
        std::map<uint64_t, std::vector<double>> by;
        for (const auto &[len, ns] : red_t) by[len].push_back(ns);
        for (auto &[len, v] : by)
            printf("rank %d reduce %lu B: %zu calls, median %.1f ns [p10 %.1f p90 %.1f]\n", k, (unsigned long) len, v.size(),
                   pct(v, 50), pct(v, 10), pct(v, 90));
    }
    if (!per_iter_us.empty()) {
        printf("rank %d %s %lu B (us per collective, %zu runs, median [min max]): %.2f [%.2f %.2f]\n", k, NAMES[c], (unsigned long) S,
               per_iter_us.size(), pct(per_iter_us, 50), pct(per_iter_us, 0), pct(per_iter_us, 100));
        if (!out.empty()) { FILE *f = fopen(out.c_str(), "w"); if (f) { for (double v : per_iter_us) fprintf(f, "%.3f\n", v); fclose(f); } }
    }
    if (!host) {
        if (read_ahead & 1) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 60 * 64) / 8];
        if (read_ahead & 2) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 58 * 64) / 8];
        if (read_ahead & 4) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 56 * 64) / 8];
    }
    if (plock) {
        uint64_t np = 0; for (int q = 0; q < N; q++) np += posted[q];
        printf("rank %d: post lock held by the other process at %lu of %lu posts\n", k, (unsigned long) lock_waits, (unsigned long) np);
    }
    if (cap) {
        uint64_t np = 0; for (int q = 0; q < N; q++) np += posted[q];
        printf("rank %d: cap: %lu of %lu posts waited for room\n", k, (unsigned long) cap_waits, (unsigned long) np);
    }
    if (guard >= 0) {
        uint64_t np = 0; for (int q = 0; q < N; q++) np += posted[q];
        printf("rank %d: cmd guard %d: %lu fill reads, %lu waits, %lu posts\n", k, guard, (unsigned long) guard_reads,
               (unsigned long) guard_waits, (unsigned long) np);
        munmap(const_cast<__m256i *>(cnfg_avx), coyote::CNFG_AVX_REGION_SIZE);
    }
    if (synced) barrier();
    if (plock) { munmap(plock, 4096); if (synced) ::unlink(lock_file(port).c_str()); }
    for (int q = 0; q < N; q++) if (peer[size_t(q)]) munmap(peer[size_t(q)], TOTALH);
    if (host) { for (int q = 0; q < N; q++) if (t[q]) t[q]->userUnmap(va); munmap(va, TOTALH); ::unlink(region_file(port, k).c_str()); }
    for (int fd : cfd) if (fd >= 0) ::close(fd);
    printf(errors ? "RDMA COLLN FAIL\n" : "RDMA COLLN PASS\n");
    return errors ? 1 : 0;
    };
    if (myranks.size() == 1) return rank_main(myranks[0]);
    std::vector<int> rc(myranks.size(), 0);
    std::vector<std::thread> th;
    for (size_t i = 0; i < myranks.size(); i++)
        th.emplace_back([&rc, &myranks, rank_main, i]() mutable { rc[i] = rank_main(myranks[i]); });   // own copy of the arguments
    for (auto &x : th) x.join();
    int e = 0;
    for (int r : rc) e |= r;
    return e;
}
