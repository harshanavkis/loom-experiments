/*
 * rdma_mqp - N RDMA WRITE QPs between two U280s from one process (2026-10-24): isolates the 4-rank RDMA loss (rdma_colln
 * fails wherever both ranks of a card send at once, with one process per rank, with --post-lock, and with one process per
 * card). Pattern of CREED's multi-QP evaluation (BALBOA_AE bandwidth_distribution client_scaling: one process, one cThread
 * per QP, one thread posting to the QPs in turn), but with WRITEs, optionally from both ends at once.
 *
 * Per QP q: this side's buffer [send S | receive S | flag 8 B]. Per rep, the sending side posts one S-byte WRITE per QP in
 * turn (QP 0, 1, ..., N-1), at most --sq outstanding per QP (completions free slots, as rdma_colln), then an 8 B flag WRITE
 * per QP with the rep number. A receiving side waits for every QP's flag and checks the last rep's data.
 *
 * --cap B [--cap-piece P] (2026-10-25, owner: the software workaround): at most B bytes of WRITEs posted and not yet
 * completed over all QPs of this side (= the card), Loom's card-wide window being 16 packets = 64 KiB; every WRITE goes out in
 * pieces of P bytes (default 16 KiB), each posted once it fits.
 *
 * --cmd-guard T (2026-10-25): before every post, wait until the vFPGA's command FIFO holds at most T commands (CTRL_REG, the
 * fill level cThread::postCmd reads). cThread counts its own posts (cmd_cnt) and reads the shared fill only past
 * CMD_FIFO_DEPTH - CMD_FIFO_THR = 22, so several cThreads posting into one vFPGA can overrun the 32-deep FIFO.
 *
 * 2026-10-27 (owner: the rate vs the number of QPs, both directions): a sending side prints its rate = N x R x S / (its start
 * after the barrier .. the completion of its last WRITE, i.e. the receiver's ACK). (A receiver-side rate to the last flag is
 * wrong with --flag-in-data: every rep sends from the same buffer, so a later rep's flag can ride in an earlier WRITE.)
 *
 * --flag-in-data (2026-10-25): no separate 8 B flag WRITE; the rep number goes into the last 8 B of the data itself and the
 * receiver polls the last word of its receive half. (Coyote's icrc.sv drops the packet right behind one whose length is a
 * multiple of 64 B; the 8 B flag WRITE is exactly 64 B, so back-to-back flags of different QPs lost one - RTL testbench.)
 *
 *   rdma_mqp --server | --client IP  --qps N --size S [--reps R] [--sq Q] [--send 0|1] [--peer-sends 0|1] [--port P]
 *            [--cap B [--cap-piece P]] [--cmd-guard T] [--flag-in-data]
 */
#include <immintrin.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <string>
#include <vector>

#include <coyote/cThread.hpp>

// the shell's AVX config registers (as rdma_pingpong): per ctid, lane 3 of STAT_DMA_REG + ctid = RDMA WRITE completions counted
struct ShellRegs {
    volatile __m256i *avx = nullptr;
    bool map(uint32_t vfid) {
        const std::string dev = "/dev/loom_fpga_0_v" + std::to_string(vfid);
        const int fd = open(dev.c_str(), O_RDWR | O_SYNC);
        if (fd < 0) return false;
        void *p = mmap(nullptr, coyote::CNFG_AVX_REGION_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, coyote::MMAP_CNFG_AVX);
        if (p == MAP_FAILED) return false;
        avx = static_cast<volatile __m256i *>(p);
        return true;
    }
    __attribute__((target("avx2"))) uint32_t cmd_fill() const {   // as cThread::postCmd
        const __m256i v = avx[uint32_t(coyote::CnfgAvxRegs::CTRL_REG)];
        return uint32_t(_mm256_extract_epi32(v, 0));
    }
    __attribute__((target("avx2"))) uint32_t wr_done(int32_t ctid) const {
        const __m256i v = avx[uint32_t(coyote::CnfgAvxRegs::STAT_DMA_REG) + uint32_t(ctid)];
        return uint32_t(_mm256_extract_epi32(v, 3));
    }
};

static uint64_t pattern(uint64_t off, int side, int q) { return 0x4D51500000000000ULL ^ (off * 0x9E3779B97F4A7C15ULL) ^ (uint64_t(side) << 8) ^ uint64_t(q); }

int main(int argc, char **argv) {
    std::string ip;
    bool server = false;
    int N = 1, R = 20, send = 1, peer_sends = 1, guard = -1;
    bool fid = false;
    uint32_t sq = 32;
    uint64_t S = 65536, cap = 0, cpiece = 16384;
    uint16_t port = 37000;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--server")                          server = true;
        else if (a == "--client" && i + 1 < argc)     ip = argv[++i];
        else if (a == "--qps" && i + 1 < argc)        N = atoi(argv[++i]);
        else if (a == "--size" && i + 1 < argc)       S = strtoull(argv[++i], nullptr, 0);
        else if (a == "--reps" && i + 1 < argc)       R = atoi(argv[++i]);
        else if (a == "--sq" && i + 1 < argc)         sq = uint32_t(atoi(argv[++i]));
        else if (a == "--send" && i + 1 < argc)       send = atoi(argv[++i]);
        else if (a == "--peer-sends" && i + 1 < argc) peer_sends = atoi(argv[++i]);
        else if (a == "--port" && i + 1 < argc)       port = uint16_t(atoi(argv[++i]));
        else if (a == "--cap" && i + 1 < argc)        cap = strtoull(argv[++i], nullptr, 0);
        else if (a == "--cap-piece" && i + 1 < argc)  cpiece = strtoull(argv[++i], nullptr, 0);
        else if (a == "--cmd-guard" && i + 1 < argc)  guard = atoi(argv[++i]);
        else if (a == "--flag-in-data")               fid = true;
        else { N = 0; break; }
    }
    if (server == !ip.empty() || N < 1 || N > 16 || S % 8 || S == 0 || R < 1 || sq == 0 || (cap && (cpiece == 0 || cpiece > cap))) {
        fprintf(stderr, "usage: %s --server | --client IP --qps N --size S [--reps R] [--sq Q] [--send 0|1] [--peer-sends 0|1] [--port P] [--cap B [--cap-piece P]] [--cmd-guard T] [--flag-in-data]\n", argv[0]);
        return 2;
    }
    const int side = server ? 0 : 1;
    const uint64_t TOTAL = ((2 * S + 8 + 4095) & ~4095ULL);
    std::vector<std::unique_ptr<coyote::cThread>> t(N);
    std::vector<uint64_t *> mem(N);
    for (int q = 0; q < N; q++) {   // one QP per cThread, in a fixed order on both sides (as BALBOA)
        t[q] = std::make_unique<coyote::cThread>(0, getpid(), 0);
        void *m = nullptr;
        for (int a = 0; a < 100 && !m; a++) {
            try { if (!server) usleep(200000); m = server ? t[q]->initRDMA(TOTAL, uint16_t(port + q)) : t[q]->initRDMA(TOTAL, uint16_t(port + q), ip.c_str()); }
            catch (const std::exception &e) { if (a == 99) printf("FAIL: QP %d: %s\n", q, e.what()); }
        }
        if (!m) { printf("FAIL: initRDMA QP %d\n", q); return 1; }
        mem[q] = static_cast<uint64_t *>(m);
        memset(m, 0, TOTAL);
        for (uint64_t w = 0; w < S / 8; w++) mem[q][w] = pattern(8 * w, side, q);
        t[q]->clearCompleted();
    }
    for (int q = 0; q < N; q++) t[q]->connSync(!server);
    printf("%s: %d QPs, %lu B per WRITE, %d reps, send queue %u, this side sends %d, peer sends %d%s%s\n", server ? "server" : "client",
           N, (unsigned long) S, R, sq, send, peer_sends,
           cap ? (", CAP " + std::to_string(cap) + " B in flight over all QPs, pieces of " + std::to_string(cpiece) + " B").c_str() : "",
           fid ? ", FLAG IN DATA (no separate flag WRITE)" : "");

    std::vector<uint32_t> posted(N, 0), done(N, 0);
    bool timeout = false;
    ShellRegs gregs;
    if (guard >= 0 && !gregs.map(0)) { printf("FAIL: --cmd-guard: cannot map the shell registers\n"); return 1; }
    uint64_t guard_waits = 0;
    auto wait_done = [&](int q, uint32_t upto) {
        const auto tw = std::chrono::steady_clock::now();
        while (posted[q] - (done[q] = t[q]->checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)) > upto)
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
    };
    // --cap: per QP the lengths of the posted, not yet completed WRITEs; reap() drops the completed ones
    std::vector<std::deque<uint32_t>> fl(N);
    std::vector<uint32_t> fdone(N, 0);
    uint64_t inflight = 0, cap_waits = 0, npieces = 0;
    auto reap = [&]() {
        for (int q = 0; q < N; q++) {
            if (fl[q].empty()) continue;
            const uint32_t d = t[q]->checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE);
            while (fdone[q] != d && !fl[q].empty()) { inflight -= fl[q].front(); fl[q].pop_front(); fdone[q]++; }
        }
    };
    auto post1 = [&](int q, uint64_t loff, uint64_t roff, uint64_t len) {
        if (posted[q] - done[q] >= sq) wait_done(q, sq - 1);
        if (timeout) return;
        coyote::rdmaSg sg; sg.local_offs = loff; sg.remote_offs = roff; sg.len = uint32_t(len);
        if (guard >= 0 && gregs.cmd_fill() > uint32_t(guard)) {
            guard_waits++;
            const auto tw = std::chrono::steady_clock::now();
            while (gregs.cmd_fill() > uint32_t(guard))
                if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
        }
        t[q]->invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        posted[q]++;
        if (cap) { fl[q].push_back(uint32_t(len)); inflight += len; }
    };
    auto post = [&](int q, uint64_t loff, uint64_t roff, uint64_t len) {
        if (!cap) { post1(q, loff, roff, len); return; }
        for (uint64_t o = 0; o < len && !timeout; o += cpiece) {
            const uint64_t n = std::min(cpiece, len - o);
            npieces++;
            if (inflight + n > cap) {
                cap_waits++;
                const auto tw = std::chrono::steady_clock::now();
                while (inflight + n > cap && inflight) {
                    reap();
                    if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
                }
            }
            post1(q, loff + o, roff + o, n);
        }
    };
    const auto t0 = std::chrono::steady_clock::now();
    for (int r = 1; r <= R && send && !timeout; r++) {
        if (fid) {   // --flag-in-data: the flag is the data's last word, one WRITE per QP and rep
            for (int q = 0; q < N && !timeout; q++) {
                mem[q][S / 8 - 1] = uint64_t(r) | (uint64_t(q) << 48);
                _mm_sfence();
                post(q, 0, S, S);
            }
            continue;
        }
        for (int q = 0; q < N && !timeout; q++) post(q, 0, S, S);                   // data, QPs in turn
        for (int q = 0; q < N && !timeout; q++) {                                   // then each QP's flag behind its data
            // flag source = the send half's last word (the receiver does not check that word)
            mem[q][S / 8 - 1] = uint64_t(r) | (uint64_t(q) << 48);
            _mm_sfence();
            post(q, S - 8, 2 * S, 8);
        }
    }
    const auto t1 = std::chrono::steady_clock::now();
    bool ok = !timeout;
    if (peer_sends) {   // wait for every QP's last flag
        for (int q = 0; q < N && ok; q++) {
            volatile uint64_t *f = fid ? mem[q] + (2 * S) / 8 - 1 : mem[q] + (2 * S) / 8;
            const uint64_t want = uint64_t(R) | (uint64_t(q) << 48);
            const auto tw = std::chrono::steady_clock::now();
            while (*f != want) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { ok = false; printf("FAIL: QP %d flag %lx, want %lx\n", q, (unsigned long) *f, (unsigned long) want); break; }
        }
        uint64_t bad = 0;
        for (int q = 0; q < N && ok; q++)   // the data half except its last word (the flag source, rewritten per rep)
            for (uint64_t w = 0; w + 1 < S / 8; w++) bad += mem[q][S / 8 + w] != pattern(8 * w, 1 - side, q);
        printf("%s: received %d QPs x %d reps, %lu words wrong\n", server ? "server" : "client", N, R, (unsigned long) bad);
        ok = ok && bad == 0;
    }
    for (int q = 0; q < N && send && ok; q++) { wait_done(q, 0); ok = !timeout; }
    if (send && ok) {
        const double cus = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
        printf("%s: sent %d QPs x %d x %lu B in %.1f us = %.2f GB/s (start .. every completion)\n", server ? "server" : "client",
               N, R, (unsigned long) S, cus, double(N) * R * S / cus / 1e3);
    }
    if (send) {
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        printf("%s: posted %d QPs x %d x %lu B in %.1f us (posting only)%s\n", server ? "server" : "client", N, R, (unsigned long) S, us,
               timeout ? ", TIMED OUT waiting for completions" : "");
        if (cap) printf("%s: cap: %lu of %lu pieces waited for room\n", server ? "server" : "client", (unsigned long) cap_waits, (unsigned long) npieces);
        if (guard >= 0) printf("%s: cmd guard %d: %lu posts waited for the command FIFO\n", server ? "server" : "client", guard, (unsigned long) guard_waits);
        if (!timeout) printf("%s: %.2f GB/s posted-to-completed (posting time; incl. waits)\n", server ? "server" : "client", double(N) * R * S / us / 1e3);
    }
    {   // per-QP completions (2026-10-24 diagnosis: 3+ QPs lose completions or packets)
        ShellRegs regs;
        const bool have = regs.map(0);
        for (int q = 0; q < N; q++)
            printf("%s: QP %d ctid %d: posted %u, completions written back %u, status register %u\n", server ? "server" : "client", q,
                   int(t[q]->getCtid()), posted[q], uint32_t(t[q]->checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)),
                   have ? regs.wr_done(t[q]->getCtid()) : 0);
    }
    for (int q = 0; q < N; q++) t[q]->connSync(!server);
    printf(ok ? "RDMA MQP PASS\n" : "RDMA MQP FAIL\n");
    return ok ? 0 : 1;
}
