/*
 * land_server - the stock-Coyote landing half for landing_client --plain: the
 * perf_rdma bitstream on this host's U280 receives plain RDMA WRITEs, and
 * with --land-v80 its receive buffer is this host's V80 HBM window (the V80
 * exports the window as a dma-buf, the U280 imports it, and that VA is the
 * buffer initRDMA exchanges). No Loom logic and no Loom CSRs: the baseline
 * for loom_switch's receive path (ce_remote --passive).
 *
 * Two barriers frame the client's runs; afterwards every byte is checked
 * (int i at word i, MSG bytes per write, each write MSG further on). Each of
 * the REPS runs is timed here, from its first 8 bytes landing to its last 8
 * (read in host memory, or through the V80's window), both cleared between
 * runs: the perf_rdma image reports no write completions to the sender.
 *
 * --stamp (with --land-v80): the V80's own copy engine times each run, as
 * ce_remote times Loom's V80 landings: a program (WAIT for the run's first
 * 8 B, STAMP, WAIT for its last 8 B, STAMP) armed before the run, polling
 * HBM through the engine's card port, so no host reads the window during
 * the run (those wait behind the writes). Re-armed between runs: the client
 * needs --gap-ms (50 is plenty).
 *
 * --trace (with --land-v80, 2026-10-15): the V80 window's W-beat counter (its counter page, read through
 * the window while the run streams in) clocks each run, first change to last (2 ms quiet ends a run): no
 * HBM polling (the --stamp program slows the landing it times, measured 2026-10-15) and no data reads.
 *
 * --ack (2026-10-19, with landing_client --ack 1): once a run's last byte has landed (host: its last word; V80
 * --trace: the expected W-beat count, not 2 ms quiet; --stamp: the program's end) this receiver writes the run's
 * number (8 B RDMA WRITE from its registered host page at huge(receive region)) into the client's ack word at
 * registered offset huge(SIZE); the client polls it. Host landings then land in this program's 2 MiB pages.
 *
 * Usage: land_server [--size B] [--msg B] [--reps N] [--port P] [--land-v80 [--stamp | --trace]] [--ack]
 */
#include <sys/mman.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <stdexcept>
#include <string>

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/ce_prog.hpp"

constexpr uint64_t HUGE = 2ULL << 20;
static uint64_t huge(uint64_t b) { return (b + HUGE - 1) & ~(HUGE - 1); }

// 2 MiB-aligned VA range, so the driver maps the peer's window as huge TLB entries
static void *reserve_va(uint64_t len) {
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}

int main(int argc, char **argv) {
    uint64_t size = 16ULL << 20, msg = 1ULL << 20;
    uint16_t port = coyote::DEF_PORT;
    bool land = false, stamp = false, trace = false, ack = false;
    int reps = 6;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--size" && i + 1 < argc)      size = strtoull(argv[++i], nullptr, 0);
        else if (a == "--msg" && i + 1 < argc)  msg = strtoull(argv[++i], nullptr, 0);
        else if (a == "--port" && i + 1 < argc) port = uint16_t(atoi(argv[++i]));
        else if (a == "--land-v80")             land = true;
        else if (a == "--stamp")                stamp = true;
        else if (a == "--trace")                trace = true;
        else if (a == "--ack")                  ack = true;
        else if (a == "--reps" && i + 1 < argc) reps = atoi(argv[++i]);
        else { fprintf(stderr, "usage: %s [--size B] [--msg B] [--port P] [--land-v80]\n", argv[0]); return 2; }
    }
    coyote::cThread u280(0, getpid(), 0, nullptr, "loom_fpga");
    coyote::cThread *v80 = nullptr;
    land_v80::Landing *L = nullptr;
    void *mem = nullptr;
    // --ack: one registered range [receive: V80 window or host][host: the ack source page at O_AS]
    const uint64_t RS = land ? size + 8192 : size, O_AS = huge(RS), TOTAL = O_AS + HUGE;
    if (land) {
        v80 = new coyote::cThread(0, getpid(), 0, nullptr, "loom_versal_fpga");
        L = new land_v80::Landing(*v80, size + 8192);
        mem = reserve_va(ack ? TOTAL : size + 8192);
        u280.importDmabuf(L->export_fd(), mem);
        printf("land_server: V80 window imported into the U280 at %p, landing at card VA %p\n", mem, (void *) L->buf);
    } else if (ack) {
        mem = reserve_va(TOTAL);
    }
    if (ack) {
        uint8_t *hb = static_cast<uint8_t *>(mem) + (land ? O_AS : 0);
        const uint64_t hl = TOTAL - (land ? O_AS : 0);
        if (mmap(hb, hl, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE, -1, 0) == MAP_FAILED) {
            printf("FAIL: mmap of the host pages\n"); return 1;
        }
        memset(hb, 0, hl);
        u280.userMap(hb, hl);
    }
    printf("land_server: waiting for the QP exchange on port %u ...\n", port);
    void *buf = u280.initRDMA(ack ? TOTAL : size, port, nullptr, mem);
    if (!buf) { printf("FAIL: initRDMA\n"); return 1; }
    // --ack: run r's acknowledgement, r + 1 into the client's ack word (its registered offset huge(size))
    uint64_t *asrc = ack ? reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(buf) + O_AS) : nullptr;
    int acks = 0;
    auto post_ack = [&](int r) {
        if (!ack) return;
        *asrc = uint64_t(r + 1);
        coyote::rdmaSg sg; sg.local_offs = O_AS; sg.remote_offs = huge(size); sg.len = 8;
        u280.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        acks++;
    };
    if (!land) memset(buf, 0, size);
    land_v80::Counters u0{}, u1{};
    if (land) u0 = land_v80::Counters::read(L->win);
    printf("land_server: receive buffer %p (%lu B); waiting for the client\n", buf, (unsigned long) size);
    // the words a run's first and last 8 bytes land as
    volatile uint64_t *first = land ? L->win : static_cast<volatile uint64_t *>(buf);
    volatile uint64_t *last  = first + size / 8 - 1;
    const uint64_t v_first = uint64_t(1) << 32;
    const uint64_t v_last  = (uint64_t(msg / 4 - 1) << 32) | uint64_t(msg / 4 - 2);
    *first = 0; *last = 0;
    // --stamp: the V80's engine waits for the first and last words, stamping each
    ce_prog::Program *sp = nullptr;
    uint64_t *st = nullptr;
    auto arm = [&]() {
        *first = 0; *last = 0;
        (void) *first; (void) *last;      // a read through the window returns after the writes landed
        sp->start(0);
    };
    if (land && stamp) {
        st = static_cast<uint64_t *>(v80->getMem({coyote::CoyoteAllocType::HPF, 4096}));
        memset(st, 0, 4096);
        v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{st, 4096});
        sp = new ce_prog::Program(*v80);
        sp->add(ce_prog::wait(L->buf, v_first));
        sp->add(ce_prog::stamp(&st[0], true));
        sp->add(ce_prog::wait(L->buf + size / 8 - 1, v_last));
        sp->add(ce_prog::stamp(&st[1], true));
        sp->load();
        arm();
    }
    const uint64_t wi = (land_v80::UWIN_SIZE - 4096) / 8 + land_v80::Counters::W;
    uint64_t w_prev = land && trace ? L->win[wi] : 0;   // --trace: before the client may start
    u280.connSync(false);                 // the client may start
    std::chrono::steady_clock::time_point t_start, t_prev;
    for (int r = 0; sp && r < reps; r++) {
        const bool ok = sp->finish(std::chrono::milliseconds(10000));
        if (ok) post_ack(r);
        v80->invoke(coyote::CoyoteOper::LOCAL_SYNC, coyote::syncSg{st, 4096});
        const double us = double(st[1] - st[0]) * ce_prog::CLK_NS / 1e3;
        printf("%s run %d: first to last 8 B landed in %.1f us = %.2f GB/s (V80 stamps)\n",
               ok ? "ok  " : "FAIL", r, us, ok ? double(size) / (us * 1e3) : 0.0);
        if (!ok) break;
        if (r + 1 < reps) arm();
    }
    for (int r = 0; land && trace && !sp && r < reps; r++) {
        using clk = std::chrono::steady_clock;
        const auto tz = clk::now();
        const uint64_t w0 = w_prev;
        double wf = -1, wl = -1, gap = 0, prev = 0;
        for (;;) {
            const uint64_t w1 = L->win[wi];
            const double t = std::chrono::duration<double, std::micro>(clk::now() - tz).count();
            if (w1 != w_prev) { if (wf < 0) wf = t; wl = t; w_prev = w1; }
            if (wf >= 0 && t - prev > gap) gap = t - prev;
            prev = t;
            if ((wf >= 0 && t - wl > 2000) || t > 10e6) break;
            if (ack && w_prev - w0 == size / 64) break;   // every beat is in: acknowledge at once
        }
        const bool ok = wf >= 0 && wl > wf && w_prev - w0 == size / 64;
        if (ok) post_ack(r);
        printf("%s run %d: first to last W beat in %.1f us = %.2f GB/s (V80 W-beat counter: %lu beats, want %lu; "
               "largest gap %.1f us)\n", ok ? "ok  " : "FAIL", r, wl - wf, wl > wf ? double(size) / ((wl - wf) * 1e3) : 0.0,
               (unsigned long) (w_prev - w0), (unsigned long) (size / 64), gap);
        if (!ok) break;
    }
    for (int r = 0; !(land && trace) && !sp && r < reps; r++) {
        const auto tw = std::chrono::steady_clock::now();
        bool ok = true;
        while (*first != v_first)
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(10)) { ok = false; break; }
        const auto t0 = std::chrono::steady_clock::now();
        if (r == 0) t_start = t0;
        while (ok && *last != v_last)
            if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(10)) { ok = false; break; }
        const auto t1 = std::chrono::steady_clock::now();
        if (ok) post_ack(r);
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        printf("%s run %d: first to last 8 B landed in %.1f us = %.2f GB/s at t=%.1f ms (idle before: %.1f ms)\n",
               ok ? "ok  " : "FAIL", r, us, double(size) / (us * 1e3),
               std::chrono::duration<double, std::milli>(t0 - t_start).count(),
               r ? std::chrono::duration<double, std::milli>(t0 - t_prev).count() : 0.0);
        if (!ok) break;
        t_prev = t1;
        if (r + 1 < reps) { *first = 0; *last = 0; }   // the next run writes them again
    }
    u280.connSync(false);                 // the client is done
    if (ack) printf("land_server: %d acks posted, %d completed\n", acks, u280.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
    if (land) u1 = land_v80::Counters::read(L->win);

    const uint32_t *w;
    if (land) { L->pull(); w = reinterpret_cast<const uint32_t *>(L->buf); }
    else      w = static_cast<const uint32_t *>(buf);
    uint64_t bad = 0;
    for (uint64_t i = 0; i < size / 4; i++) {
        if (w[i] == uint32_t(i % (msg / 4))) continue;
        if (bad < 8) printf("land_server: word %lu (byte offset 0x%lx, msg %lu) = 0x%x, want 0x%x\n", (unsigned long) i,
                            (unsigned long) (4 * i), (unsigned long) (4 * i / msg), w[i], uint32_t(i % (msg / 4)));
        bad++;
    }
    printf("land_server: %lu of %lu words wrong\n", (unsigned long) bad, (unsigned long) (size / 4));
    if (land) u1.print(u0);
    delete sp;
    delete L;
    delete v80;
    printf(bad ? "LAND SERVER FAIL\n" : "LAND SERVER PASS\n");
    return bad ? 1 : 0;
}
