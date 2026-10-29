/*
 * rdma_coll - E5's RDMA baseline: the collectives of ce_coll (Loom) at two ranks over CPU-posted RDMA WRITEs
 * (perf_rdma-ackgap16 on both U280s), data in V80 HBM on both ranks, int32, same algorithms and layout:
 *   [V80 window: in S | scratch0 S | scratch1 S | out 2S | flags 4 KiB] [host: flag sources]; the V80 program's
 *   done words are host memory of the V80 thread (as ce_coll's)
 * The CPU stands in for the GPU core that posts in GPU-initiated RDMA (owner 2026-10-11): it posts each step's
 * WRITE (the U280 reads the payload from this V80's HBM peer-to-peer and writes it into the peer's V80 HBM) and
 * the 8 B flag WRITE behind it (from host memory, same QP: in order). The V80's copy engine does what the GPU
 * kernel would: it waits for the peer's flag in its HBM, reduces where the collective has a reduction, and
 * signals the step's end into host memory, where the CPU polls before posting the next step. One V80 program
 * of K iterations per run, started once. Per-iteration time = run time / K on the CPU's clock.
 *
 *   ag, a2a, rs, ar_ring (= rs + ag), ar_direct, bc (rank 0 -> rank 1, with the receiver's ack), as ce_coll
 *
 * --read-ahead M (2026-10-19): this V80 window's read-ahead for the U280's payload reads, as landing_client (0 none,
 * 2 uwin_ra STRICT, 6 uwin_ra WINDOW); set before the runs, off again at the end.
 *
 * --host (2026-10-19, the counterpart of ce_coll --engine ptdma): this rank's data is in HOST memory (the initRDMA
 * buffer, same layout, no V80): the U280 reads each payload from host memory, and the CPU itself waits for the peer's
 * flag and does the reduction (int32, one thread, as ce_coll's ptdma rank). Either rank can use either mode.
 * --acked (2026-10-19): every step waits until all its WRITEs have completed (the peer's RC ACK: the source buffer may be
 * reused only then) before it waits for the peer; without it completions are collected when the send queue fills.
 * --stage (--host only; 2026-10-24, owner: real RDMA stacks stage - DeepEP internode_ll.cu:102-164, NCCL prims_simple.h:143
 * unless registered): every payload WRITE is first copied, in pieces of 512 KiB (the model's STAGE_COPY chunk, NCCL's 4 MiB
 * connection buffer / 8 slots), from the data region (the user buffer: input, reduction output) into a registered send buffer
 * behind the flag sources, then sfence, then the piece is posted from there (one WR per piece). The flag WRITEs are signals
 * and are not staged (NCCL write-with-imm, DeepEP's atomic signal). The send buffer has two halves of S bytes that alternate
 * per iteration; a half is reused only once the WRITEs that read it two iterations earlier have completed.
 * Flag sources: a ring of 512 words (2026-10-19; was 2 words rewritten every iteration, which a flag write still
 * queued at the U280 could have read one iteration late).
 *
 *   amy:   rdma_coll --server --coll C --size S [--iters K] [--runs R] [--port P] [--sq N] [--read-ahead M] (rank 0)
 *   rose:  rdma_coll --client IP --coll C --size S [--iters K] [--runs R] [--port P] [--sq N] [--out FILE] [--host] [--acked]
 */
#include <immintrin.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
#include <array>

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/ce_prog.hpp"
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"

namespace {
void *reserve_va(uint64_t len) {
    constexpr uint64_t HUGE = 2ULL << 20;
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}
double pct(std::vector<double> v, double p) {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    return v[std::min(v.size() - 1, size_t(p / 100.0 * double(v.size())))];
}
uint64_t pages(uint64_t b) { return std::max<uint64_t>(4096, (b + 4095) & ~4095ULL); }
enum Coll { AG, A2A, RS, AR_RING, AR_DIRECT, BC, NCOLL };
const char *NAMES[NCOLL] = {"ag", "a2a", "rs", "ar_ring", "ar_direct", "bc"};
int32_t input(int rank, uint64_t j) { return int32_t(uint32_t(rank + 1) * 1000003u + uint32_t(j) * 7u); }   // as ce_coll
// a host rank's REDUCE, as ce_coll's ptdma rank
__attribute__((target("avx2"))) void reduce_cpu(const int32_t *a, const int32_t *b, int32_t *o, uint64_t bytes) {
    for (uint64_t j = 0; j < bytes / 4; j++) o[j] = a[j] + b[j];
}
}  // namespace

int main(int argc, char **argv) {
    std::string ip, out, cname;
    bool server = false;
    uint16_t port = coyote::DEF_PORT;
    uint64_t S = 65536;
    int K = 0, runs = 6;
    uint32_t sq = 32;
    uint64_t chunk = 0;   // --chunk B (2026-10-20): split every WRITE into WRs of <= B bytes; with --sq N = an ACK window of N x B
    int read_ahead = 0;
    bool host = false, acked = false, trace = false, stage = false;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--server")                       server = true;
        else if (a == "--client" && i + 1 < argc)  ip = argv[++i];
        else if (a == "--port" && i + 1 < argc)    port = uint16_t(atoi(argv[++i]));
        else if (a == "--coll" && i + 1 < argc)    cname = argv[++i];
        else if (a == "--size" && i + 1 < argc)    S = strtoull(argv[++i], nullptr, 0);
        else if (a == "--iters" && i + 1 < argc)   K = atoi(argv[++i]);
        else if (a == "--runs" && i + 1 < argc)    runs = atoi(argv[++i]);
        else if (a == "--sq" && i + 1 < argc)      sq = uint32_t(atoi(argv[++i]));
        else if (a == "--chunk" && i + 1 < argc)   chunk = strtoull(argv[++i], nullptr, 0);
        else if (a == "--out" && i + 1 < argc)     out = argv[++i];
        else if (a == "--read-ahead" && i + 1 < argc) read_ahead = atoi(argv[++i]);
        else if (a == "--host")                    host = true;
        else if (a == "--acked")                   acked = true;
        else if (a == "--stage")                   stage = true;
        else if (a == "--trace")                   trace = true;   // 2026-10-20: host ag / a2a, per-iteration stamps
        else { server = false; ip.clear(); break; }
    }
    const int c = int(std::find(NAMES, NAMES + NCOLL, cname) - NAMES);
    const uint64_t IN = 0, SCR0 = S, SCR1 = 2 * S, OUT = 3 * S, FLG = pages(5 * S), VT = FLG + 4096;
    const uint64_t FSRC = VT, STG = VT + 4096, TOTAL = STG + (stage ? 2 * S : 0), SPIECE = 512 * 1024;
    if (!K) K = S <= 65536 ? 200 : S <= (1ULL << 20) ? 50 : 10;
    if (server == !ip.empty() || c == NCOLL || S % 128 || S == 0 || runs < 2 || K < 1 || 5 * K + 2 > int(ce_prog::N_PROG) ||
        VT > land_v80::UWIN_SIZE - 4096 || sq == 0 || (host && read_ahead) || (stage && !host)) {
        fprintf(stderr, "usage: %s --server | --client IP --coll ag|a2a|rs|ar_ring|ar_direct|bc --size S (multiple of 128,"
                " <= 16 MiB) [--iters K] [--runs R >= 2] [--port P] [--sq N] [--out FILE] [--read-ahead M | --host [--stage]]\n", argv[0]);
        return 2;
    }
    const int k = server ? 0 : 1, p = 1 - k;
    const uint64_t half = S / 2;

    coyote::cThread t(0, getpid(), 0);
    constexpr uint32_t FSLOTS = 512;                                    // flag sources: FSRC .. FSRC + 4 KiB
    std::unique_ptr<coyote::cThread> v80;
    std::unique_ptr<land_v80::Landing> L;
    std::unique_ptr<ce_prog::Program> pr;
    uint8_t *va = nullptr;
    volatile uint64_t *done = nullptr;
    if (host) {
        va = static_cast<uint8_t *>(server ? t.initRDMA(TOTAL, port) : t.initRDMA(TOTAL, port, ip.c_str()));
        if (!va) { printf("FAIL: initRDMA\n"); return 1; }
        memset(va, 0, TOTAL);
        int32_t *in = reinterpret_cast<int32_t *>(va);
        for (uint64_t j = 0; j < S / 4; j++) in[j] = input(k, j);
    } else {
    v80 = std::make_unique<coyote::cThread>(0, getpid(), 0, nullptr, "loom_versal_fpga");
    L = std::make_unique<land_v80::Landing>(*v80, VT);                   // zeroed
    int32_t *in = reinterpret_cast<int32_t *>(L->buf);
    for (uint64_t j = 0; j < S / 4; j++) in[j] = input(k, j);
    v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{L->buf, VT});
    va = static_cast<uint8_t *>(reserve_va(TOTAL));
    t.importDmabuf(L->export_fd(), va);
    if (mmap(va + VT, 4096, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0) == MAP_FAILED) {
        printf("FAIL: mmap\n"); return 1;
    }
    memset(va + VT, 0, 4096);
    t.userMap(va + VT, 4096);
    void *mem = server ? t.initRDMA(TOTAL, port, nullptr, va) : t.initRDMA(TOTAL, port, ip.c_str(), va);
    if (!mem) { printf("FAIL: initRDMA\n"); return 1; }
    done = static_cast<uint64_t *>(v80->getMem({coyote::CoyoteAllocType::HPF, 4096}));   // host memory
    const_cast<uint64_t &>(done[0]) = 0; const_cast<uint64_t &>(done[1]) = 0;
    uint8_t *me = reinterpret_cast<uint8_t *>(L->buf);                   // card VAs
    uint64_t *fA = reinterpret_cast<uint64_t *>(me + FLG), *fB = fA + 1;

    pr = std::make_unique<ce_prog::Program>(*v80);
    uint64_t *d0 = const_cast<uint64_t *>(done), *d1 = d0 + 1;
    for (int i = 1; i <= K; i++) {
        const uint64_t scr = (i & 1) ? SCR1 : SCR0;
        switch (c) {
        case AG: case A2A:
            pr->add(ce_prog::wait(fA, i)); pr->add(ce_prog::signal(d0, i)); break;
        case RS: case AR_RING:
            pr->add(ce_prog::wait(fA, i));
            pr->add(ce_prog::reduce(me + IN + k * half, me + scr, me + OUT + (c == AR_RING ? k * half : 0), half, true));
            pr->add(ce_prog::signal(d0, i));
            if (c == AR_RING) { pr->add(ce_prog::wait(fB, i)); pr->add(ce_prog::signal(d1, i)); }
            break;
        case AR_DIRECT:
            pr->add(ce_prog::wait(fA, i)); pr->add(ce_prog::reduce(me + IN, me + scr, me + OUT, S, true)); pr->add(ce_prog::signal(d0, i));
            break;
        case BC:
            if (k == 0) { pr->add(ce_prog::wait(fB, i)); pr->add(ce_prog::signal(d1, i)); }
            else        { pr->add(ce_prog::wait(fA, i)); pr->add(ce_prog::signal(d0, i)); }
            break;
        }
    }
    pr->load();
    // 2026-10-19: every mode off first (a run that set one and did not reset it left it on for the next tool)
    for (int line : {60, 58, 56}) (void) L->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];
    if (read_ahead & 1) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 61 * 64) / 8];
    if (read_ahead & 2) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 59 * 64) / 8];
    if (read_ahead & 4) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 57 * 64) / 8];
    {
        const land_v80::Counters c0 = land_v80::Counters::read(L->win);
        printf("V80 window read-ahead %s, axi_main read-ahead %s, streams %s\n", c0.v[14] ? "ON" : "off", c0.x[0] ? "ON" : "off",
               c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT");
    }
    }
    uint64_t *fsrc = reinterpret_cast<uint64_t *>(va + FSRC);           // flag sources (a ring)
    uint32_t fslot = 0;
    t.clearCompleted();
    t.connSync(!server);
    printf("%s (rank %d, %s): up; %s, %lu B per rank, %d iterations a run, %d runs (the first a warm-up), send queue %u%s, chunk %lu%s\n",
           server ? "server" : "client", k, host ? "host memory, CPU waits and reduces" : "V80", NAMES[c], (unsigned long) S, K, runs, sq,
           acked ? ", ACKED (every step waits for its completions)" : "", (unsigned long) chunk,
           stage ? ", STAGED (512 KiB copies into a registered send buffer)" : "");

    uint32_t posted = 0, cdone = 0;
    bool timeout = false;
    auto wait_done = [&](uint32_t upto) {
        const auto tw = std::chrono::steady_clock::now();
        while (posted - (cdone = t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)) > upto)
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
    };
    // --chunk (2026-10-20, owner: a software ACK window like Loom's pacer): a WRITE goes out as WRs of <= chunk bytes, at most
    // sq of them unacknowledged, so the receiving U280 is never sent more than sq x chunk bytes ahead of its ACKs
    auto wr = [&](uint64_t loff, uint64_t roff, uint64_t len) {
        const uint64_t c = chunk ? chunk : len;
        for (uint64_t o = 0; o < len || (len == 0 && o == 0); o += c) {
            if (posted - cdone >= sq) wait_done(sq - 1);
            if (timeout) return;
            coyote::rdmaSg sg; sg.local_offs = loff + o; sg.remote_offs = roff + o; sg.len = uint32_t(std::min(c, len - o));
            t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
            posted++;
            if (len == 0) break;
        }
    };
    // --acked (2026-10-19): a step's writes count only once completed = ACKed by the peer (the source may be reused then);
    // the flag ends every step's posts, so wait for every completion right after it
    // --stage: a payload WRITE as copies into this iteration's half of the send buffer, each followed by sfence and its post
    uint64_t shalf = 0, scur = 0;
    uint32_t smark[2] = {0, 0};                                         // posts up to the end of the last iteration on that half
    auto post = [&](uint64_t loff, uint64_t roff, uint64_t len) {
        if (!stage) { wr(loff, roff, len); return; }
        for (uint64_t o = 0; o < len && !timeout; o += SPIECE) {
            const uint64_t n = std::min(SPIECE, len - o), d = STG + shalf * S + scur;
            memcpy(va + d, va + loff + o, n);
            _mm_sfence();
            wr(d, roff + o, n);
            scur += n;
        }
    };
    auto stage_iter = [&](int i) {
        if (!stage) return;
        shalf = uint64_t(i & 1); scur = 0;
        smark[1 - shalf] = posted;
        if (cdone < smark[shalf]) wait_done(posted - smark[shalf]);
    };
    auto flag = [&](int, uint64_t v, uint64_t roff) {
        fsrc[fslot] = v; wr(FSRC + 8 * fslot, roff, 8); fslot = (fslot + 1) % FSLOTS;
        if (acked && !timeout) wait_done(0);
    };
    // host rank: the V80 program's steps on the CPU: wait for the peer's flag (FLG / FLG + 8 in this buffer), reduce
    auto hspin = [&](uint64_t off, uint64_t v) {
        const volatile uint64_t *w = reinterpret_cast<uint64_t *>(va + off);
        const auto tw = std::chrono::steady_clock::now();
        while (*w < v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { timeout = true; return; }
    };
    auto hred = [&](uint64_t a, uint64_t b, uint64_t o, uint64_t len) {
        if (!timeout) reduce_cpu(reinterpret_cast<int32_t *>(va + a), reinterpret_cast<int32_t *>(va + b), reinterpret_cast<int32_t *>(va + o), len);
    };
    auto spin = [&](volatile uint64_t *w, uint64_t v) {
        const auto tw = std::chrono::steady_clock::now();
        while (*w < v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { timeout = true; return; }
    };
    std::vector<double> per_iter_us;
    int errors = 0;
    for (int r = 0; r < runs && !timeout; r++) {
        t.connSync(!server);
        const uint64_t base = uint64_t(r) * uint64_t(K);
        const auto t0 = std::chrono::steady_clock::now();
        if (pr) pr->start(base);
        // --trace (2026-10-20): per iteration of a host ag / a2a, us from the iteration's start: the step's WRITE and flag
        // posted, (--acked) every completion back, the peer's flag seen
        std::vector<std::array<double, 3>> tr;
        auto stamp = [](std::chrono::steady_clock::time_point a) {
            return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - a).count(); };
        for (int i = 1; i <= K && !timeout && host; i++) {
            stage_iter(i);
            const uint64_t v = base + uint64_t(i), scr = (i & 1) ? SCR1 : SCR0;
            const auto ti = std::chrono::steady_clock::now();
            switch (c) {
            case AG:
            case A2A: {
                if (c == AG) post(IN, OUT + k * S, S); else post(IN + p * half, OUT + k * half, half);
                const bool a0 = acked; acked = false; flag(0, v, FLG); acked = a0;          // post the flag without waiting
                const double tp = stamp(ti);
                if (acked && !timeout) wait_done(0);
                const double ta = stamp(ti);
                hspin(FLG, v);
                if (trace) tr.push_back({tp, ta, stamp(ti)});
                break;
            }
            case RS:        post(IN + p * half, scr, half); flag(0, v, FLG); hspin(FLG, v); hred(IN + k * half, scr, OUT, half); break;
            case AR_RING:   post(IN + p * half, scr, half); flag(0, v, FLG); hspin(FLG, v); hred(IN + k * half, scr, OUT + k * half, half);
                            post(OUT + k * half, OUT + k * half, half); flag(1, v, FLG + 8); hspin(FLG + 8, v); break;
            case AR_DIRECT: post(IN, scr, S); flag(0, v, FLG); hspin(FLG, v); hred(IN, scr, OUT, S); break;
            case BC:
                if (k == 0) { post(IN, OUT, S); flag(0, v, FLG); hspin(FLG + 8, v); }
                else        { hspin(FLG, v); flag(1, v, FLG + 8); }
                break;
            }
        }
        for (int i = 1; i <= K && !timeout && !host; i++) {
            const uint64_t v = base + uint64_t(i), scr = (i & 1) ? SCR1 : SCR0;
            switch (c) {
            case AG:        post(IN, OUT + k * S, S); flag(0, v, FLG); spin(done, v); break;
            case A2A:       post(IN + p * half, OUT + k * half, half); flag(0, v, FLG); spin(done, v); break;
            case RS:        post(IN + p * half, scr, half); flag(0, v, FLG); spin(done, v); break;
            case AR_RING:   post(IN + p * half, scr, half); flag(0, v, FLG); spin(done, v);
                            post(OUT + k * half, OUT + k * half, half); flag(1, v, FLG + 8); spin(done + 1, v); break;
            case AR_DIRECT: post(IN, scr, S); flag(0, v, FLG); spin(done, v); break;
            case BC:
                if (k == 0) { post(IN, OUT, S); flag(0, v, FLG); spin(done + 1, v); }
                else        { spin(done, v); flag(1, v, FLG + 8); }
                break;
            }
        }
        const auto t1 = std::chrono::steady_clock::now();
        // 2026-10-19: always end the program first: after a timeout finish() ABORTs it. `timeout || !pr.finish()` skipped
        // that, the engine kept polling the flag page while L.pull() and the exit dropped its card mapping -> V80 page
        // fault at L.buf + FLG (amy 10-11 10:14, length 64, stream 0) -> NULL dereference in the versal driver -> rmmod hung
        const bool fin = !pr || pr->finish(std::chrono::milliseconds(timeout ? 10 : 2000));
        if (timeout || !fin) {
            if (host)
                printf("FAIL run %d: timed out (posted %u, completed %u, flags %lu/%lu)\n", r, posted, cdone,
                       (unsigned long) reinterpret_cast<volatile uint64_t *>(va + FLG)[0],
                       (unsigned long) reinterpret_cast<volatile uint64_t *>(va + FLG)[1]);
            else
                printf("FAIL run %d: timed out (posted %u, completed %u, done %lu/%lu, engine entry %lu, engine %s)\n", r, posted, cdone,
                       (unsigned long) done[0], (unsigned long) done[1], (unsigned long) v80->getCSR(ce_prog::PC),
                       v80->getCSR(ce_prog::BUSY) ? "STILL BUSY" : "aborted");
            errors++; break;
        }
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count() / K;
        printf("%s run %d: %.2f us per %s\n", r ? "    " : "warm", r, us, NAMES[c]);
        for (size_t j = 0; j < tr.size(); j++)
            printf("     trace run %d iter %zu: posted %.1f acked %.1f peer flag %.1f us\n", r, j + 1, tr[j][0], tr[j][1], tr[j][2]);
        if (r) per_iter_us.push_back(us);
        wait_done(0);
    }
    const uint8_t *res = va;
    if (!host) {
        if (v80->getCSR(ce_prog::BUSY)) { printf("FAIL: the engine did not stop; its buffers are left alone\n"); return 1; }
        L->pull();
        res = reinterpret_cast<uint8_t *>(L->buf);
    }
    const int32_t *o = reinterpret_cast<const int32_t *>(res + OUT);
    uint64_t bad = 0, n = 0;
    auto chk = [&](uint64_t idx, int32_t want) { n++; bad += (o[idx] != want); };
    switch (c) {
    case AG:        for (uint64_t j = 0; j < S / 4; j++) chk(p * S / 4 + j, input(p, j)); break;
    case A2A:       for (uint64_t j = 0; j < half / 4; j++) chk(p * half / 4 + j, input(p, k * half / 4 + j)); break;
    case RS:        for (uint64_t j = 0; j < half / 4; j++) chk(j, input(k, k * half / 4 + j) + input(p, k * half / 4 + j)); break;
    case AR_RING:
    case AR_DIRECT: for (uint64_t j = 0; j < S / 4; j++) chk(j, input(0, j) + input(1, j)); break;
    case BC:        if (k == 1) for (uint64_t j = 0; j < S / 4; j++) chk(j, input(0, j)); break;
    }
    printf("%s: %lu of %lu result words wrong\n", server ? "server" : "client", (unsigned long) bad, (unsigned long) n);
    errors += bad != 0;
    if (!per_iter_us.empty()) {
        printf("%s %s %lu B (us per collective, %zu runs, median [min max]): %.2f [%.2f %.2f]\n", server ? "server" : "client",
               NAMES[c], (unsigned long) S, per_iter_us.size(), pct(per_iter_us, 50), pct(per_iter_us, 0), pct(per_iter_us, 100));
        if (!out.empty()) {
            FILE *f = fopen(out.c_str(), "w");
            if (f) { for (double v : per_iter_us) fprintf(f, "%.3f\n", v); fclose(f); }
        }
    }
    t.connSync(!server);
    if (read_ahead & 1) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 60 * 64) / 8];
    if (read_ahead & 2) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 58 * 64) / 8];
    if (read_ahead & 4) (void) L->win[(land_v80::UWIN_SIZE - 4096 + 56 * 64) / 8];
    printf("%s: completions written back %d (all runs' posts)\n", server ? "server" : "client",
           t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
    printf(errors ? "RDMA COLL FAIL\n" : "RDMA COLL PASS\n");
    return errors ? 1 : 0;
}
