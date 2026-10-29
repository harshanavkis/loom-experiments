/*
 * landing_client - one-way RDMA WRITE load into a loom_switch receiver, from
 * the perf_rdma bitstream (plain Coyote RDMA, no Loom on the sender).
 *
 * The far host runs `ce_remote --server --passive [--land-v80] --size SIZE`:
 * it exports the landing buffer as export 1 and waits. Every packet's RETH is
 * a remote reference {export index [47:40], offset [39:0]}, so this client
 * writes to export_ref(1) + offset: it sets remote_offs relative to the
 * address exchanged with the QP (cThread adds qpair->remote.vaddr back).
 *
 * Each run posts SIZE as SIZE/MSG writes of MSG bytes walking the export,
 * then idles GAP ms. The receiver times the runs (its landed-packet count):
 * against loom_switch's (merged) stack this perf_rdma (old stack) image gets
 * every ack but completes no writes, so --wait (wait for the completions) is
 * only for a receiver that completes them. Two barriers frame the runs: the receiver programs its exports
 * before the first, and checks every byte after the second.
 *
 * --plain 1 writes plain offsets into the buffer the server exchanged (a
 * stock Coyote receiver: land_server), instead of export references.
 *
 * --src-v80 1: the writes' source is this host's V80 HBM (the RDMA baseline
 * for Loom's copy-engine puts, which move accelerator-resident data): the
 * V80's window (its last HBM block) holds MSG bytes of the pattern, the V80
 * exports it as a dma-buf, the U280 imports it, and that VA is the buffer
 * initRDMA uses, so the U280 reads every payload peer-to-peer from the V80.
 *
 * --ack 1 (2026-10-19, with --plain 1 and land_server --ack): the sender waits for the receiver's acknowledgement:
 * land_server writes the run's number (8 B RDMA WRITE) into this client's host ack word (registered offset
 * huge(SIZE): the source, V80 window or host, comes first) once the run's last byte has landed, and every run
 * ends when this client has seen it (and, with --wait 1, every WRITE's completion = the receiver's RoCE ACK).
 * Each run prints posted, completions and ack-seen times; the run's rate is the ack's (else the completions').
 * At the end: completions as written back to host memory and as the shell's status register counts them.
 *
 * --stage 1 (2026-10-24, host source only; owner: real RDMA stacks stage): the source lives in a separate user buffer (not
 * registered); every write first copies its msg bytes into the registered range at the same offset (memcpy), then sfence,
 * then posts. The posting time includes the copies.
 *
 * Usage: landing_client SERVER_IP [--size B] [--msg B] [--reps N] [--gap-ms G] [--port P] [--wait 1] [--plain 1] [--src-v80 1] [--read-ahead 1|2|3|6] [--contig 0|1] [--pace-ns N] [--run-counters 1] [--ack 1] [--stage 1]
 */
#include <fcntl.h>
#include <immintrin.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include <sys/mman.h>
#include <stdexcept>

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"

constexpr uint64_t HUGE = 2ULL << 20;
static uint64_t huge(uint64_t b) { return (b + HUGE - 1) & ~(HUGE - 1); }

// The shell's AVX config registers, mapped a second time (as rdma_pingpong): the RDMA WRITE completions the shell counts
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
    __attribute__((target("avx2"))) uint32_t rdma_wr_done(int32_t ctid) const {
        const __m256i v = avx[uint32_t(coyote::CnfgAvxRegs::STAT_DMA_REG) + uint32_t(ctid)];
        return uint32_t(_mm256_extract_epi32(v, 3));
    }
};

// 2 MiB-aligned VA range, so the driver maps the peer's window as huge TLB entries
static void *reserve_va(uint64_t len) {
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}

// One run's source-V80 read counters (deltas of two reads taken in the gaps around it): uwin_ra (axi_main) and uwin_hbm
// read-ahead stream breaks, late and passed-through reads, and axi_main's reads (mean in flight, AR to last R)
static void print_run_counters(int r, const land_v80::Counters &a, const land_v80::Counters &b) {
    using C = land_v80::Counters;
    auto x = [&](int i) { return (unsigned long) (b.x[i] - a.x[i]); };
    auto g = [&](int i) { return (unsigned long) (b.a[i] - a.a[i]); };
    auto m = [&](int i) { return (unsigned long) (b.m[i] - a.m[i]); };
    const double life = m(C::M_RD_DONE) ? double(m(C::M_RD_OUT_SUM)) / m(C::M_RD_DONE) * C::XCLK_NS : 0.0;
    const double infl = m(C::M_RD_OUT_CYC) ? double(m(C::M_RD_OUT_SUM)) / m(C::M_RD_OUT_CYC) : 0.0;
    printf("     run %d counters: axi_main %lu AR, AR->last R %.0f ns, mean %.1f in flight; uwin_ra jumps %lu, idle %lu, "
           "late %lu, passed %lu, fill out %.0f ns, out of order %lu (taken %lu); uwin_hbm jumps %lu, late %lu, passed %lu\n",
           r, m(C::M_AR), life, infl, x(C::X_END_JUMP), x(C::X_END_IDLE), x(C::X_LATE), x(C::X_PASS),
           x(C::X_AR) ? double(x(C::X_FILL_OUT_SUM)) / x(C::X_AR) * C::XCLK_NS : 0.0, x(C::X_OOO), x(C::X_OOO_TAKEN),
           g(C::RA_END_JUMP), g(C::RA_LATE), g(C::RA_PASS));
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s SERVER_IP [--size B] [--msg B] [--reps N] [--gap-ms G] [--port P]\n", argv[0]); return 2; }
    const std::string ip = argv[1];
    uint64_t size = 16ULL << 20, msg = 1ULL << 20;
    int reps = 6, gap_ms = 0, wait = 0, plain = 0, src_v80 = 0, read_ahead = 0, contig = 1, stage = 0;   // contig 1 = the RDMA baseline default since 2026-10-15
    int ack = 0;                        // --ack 1: wait for land_server's acknowledgement per run
    uint64_t pace_ns = 0;               // --pace-ns N: write k is posted no earlier than N*k ns into the run (0: back to back)
    int run_ctr = 0;                    // --run-counters 1 (with --src-v80): the source V80's read counters per run
    uint16_t port = coyote::DEF_PORT;
    for (int i = 2; i + 1 < argc; i += 2) {
        const std::string a = argv[i];
        if (a == "--size")        size = strtoull(argv[i + 1], nullptr, 0);
        else if (a == "--msg")    msg = strtoull(argv[i + 1], nullptr, 0);
        else if (a == "--reps")   reps = atoi(argv[i + 1]);
        else if (a == "--gap-ms") gap_ms = atoi(argv[i + 1]);
        else if (a == "--port")   port = uint16_t(atoi(argv[i + 1]));
        else if (a == "--wait")   wait = atoi(argv[i + 1]);
        else if (a == "--plain")  plain = atoi(argv[i + 1]);
        else if (a == "--src-v80") src_v80 = atoi(argv[i + 1]);
        else if (a == "--read-ahead") read_ahead = atoi(argv[i + 1]);
        else if (a == "--stage") stage = atoi(argv[i + 1]);
        else if (a == "--contig") contig = atoi(argv[i + 1]);   // 1: write k reads source bytes [k*msg, (k+1)*msg) of a size-B source
        else if (a == "--pace-ns") pace_ns = strtoull(argv[i + 1], nullptr, 0);
        else if (a == "--run-counters") run_ctr = atoi(argv[i + 1]);
        else if (a == "--ack")    ack = atoi(argv[i + 1]);
        else { fprintf(stderr, "unknown option %s\n", a.c_str()); return 2; }
    }
    if (msg == 0 || size % msg) { fprintf(stderr, "--size must be a multiple of --msg\n"); return 2; }
    if (ack && !plain) { fprintf(stderr, "--ack needs --plain 1 (a land_server receiver)\n"); return 2; }
    const uint64_t n = size / msg;
    const uint64_t ref = 1ULL << 40;    // export_ref(1): index 1 in [47:40], offset 0

    // --contig 1 (2026-10-15, the default): the source holds size bytes and every write sends its own msg bytes (distinct data, one
    // sequential read stream); --contig 0: one msg-B source re-sent by every write (each write re-reads it: on a V80
    // source that restarts the read-ahead every write). Same content per message either way (word i = i % (msg/4)).
    const uint64_t slen = contig ? size : msg;
    // --ack: one registered range [source: slen, V80 window or host][host to huge(size) + 2 MiB], the ack word at
    // huge(size) (land_server writes it there: it knows size, not the layout)
    const uint64_t O_ACK = huge(size), TOTAL = O_ACK + HUGE;
    coyote::cThread t(0, getpid(), 0);
    int *mem = nullptr;
    volatile uint64_t *ackw = nullptr;
    coyote::cThread *v80 = nullptr;
    land_v80::Landing *S = nullptr;
    if (src_v80) {
        if (msg % 4096) { fprintf(stderr, "--src-v80 needs --msg a multiple of 4 KiB\n"); return 2; }
        v80 = new coyote::cThread(0, getpid(), 0, nullptr, "loom_versal_fpga");
        S = new land_v80::Landing(*v80, slen);
        int *h = reinterpret_cast<int *>(S->buf);
        for (uint64_t i = 0; i < slen / sizeof(int); i++) h[i] = int(i % (msg / sizeof(int)));
        v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{S->buf, slen});
        uint8_t *va = static_cast<uint8_t *>(reserve_va(ack ? TOTAL : slen));
        t.importDmabuf(S->export_fd(), va);
        if (ack) {
            const uint64_t hf = huge(slen);   // host memory from here (2 MiB pages: the U280 faults on 4 KiB ones, E4 10-11)
            if (mmap(va + hf, TOTAL - hf, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE,
                     -1, 0) == MAP_FAILED) { printf("FAIL: mmap of the ack pages\n"); return 1; }
            memset(va + hf, 0, TOTAL - hf);
            t.userMap(va + hf, TOTAL - hf);
            ackw = reinterpret_cast<volatile uint64_t *>(va + O_ACK);
        }
        mem = static_cast<int *>(t.initRDMA(ack ? TOTAL : slen, port, ip.c_str(), va));
        printf("client: source = the V80's HBM window (card VA %p), imported into the U280 at %p\n", (void *) S->buf, (void *) va);
    } else if (ack) {
        uint8_t *va = static_cast<uint8_t *>(reserve_va(TOTAL));
        if (mmap(va, TOTAL, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE,
                 -1, 0) == MAP_FAILED) { printf("FAIL: mmap of the host buffer\n"); return 1; }
        memset(va, 0, TOTAL);
        int *h = reinterpret_cast<int *>(va);
        for (uint64_t i = 0; i < slen / sizeof(int); i++) h[i] = int(i % (msg / sizeof(int)));
        t.userMap(va, TOTAL);
        ackw = reinterpret_cast<volatile uint64_t *>(va + O_ACK);
        mem = static_cast<int *>(t.initRDMA(TOTAL, port, ip.c_str(), va));
    } else {
        mem = static_cast<int *>(t.initRDMA(slen, port, ip.c_str()));
        if (mem) for (uint64_t i = 0; i < slen / sizeof(int); i++) mem[i] = int(i % (msg / sizeof(int)));
    }
    if (!mem) { printf("FAIL: initRDMA\n"); return 1; }
    if (stage && src_v80) { fprintf(stderr, "--stage needs a host source\n"); return 2; }
    std::vector<int> ubuf;   // --stage: the user buffer, same content as the registered source
    if (stage) {
        ubuf.resize(slen / sizeof(int));
        for (uint64_t i = 0; i < slen / sizeof(int); i++) ubuf[i] = int(i % (msg / sizeof(int)));
        printf("client: staged: every write copies its %lu B from a user buffer into the registered source, sfence, post\n",
               (unsigned long) msg);
    }
    uint8_t *const regsrc = reinterpret_cast<uint8_t *>(mem);
    ShellRegs regs;
    const bool have_regs = regs.map(0);
    const uint32_t reg0 = have_regs ? regs.rdma_wr_done(t.getCtid()) : 0;
    uint64_t posted_all = 0, cmpl_all = 0;   // completions as written back, summed over the runs (each run clears them)
    if (ack) printf("client: acks from the receiver at registered offset 0x%lx (host memory)\n", (unsigned long) O_ACK);
    const uint64_t rva = reinterpret_cast<uint64_t>(t.getQpair()->remote.vaddr);
    const uint64_t base = plain ? rva : ref;
    printf("client: QP up, %d runs of %lu x %lu B into %s 0x%lx, gap %d ms, source %s, pace %lu ns\n",
           reps, (unsigned long) n, (unsigned long) msg, plain ? "the exchanged buffer" : "export 1, ref",
           (unsigned long) base, gap_ms, contig ? "contiguous (one stream)" : "one message re-sent", (unsigned long) pace_ns);
    t.connSync(true);                    // the receiver's exports are programmed

    const auto t_start = std::chrono::steady_clock::now();
    int failed = 0;
    // --src-v80: the window's counters (uwin_hbm, uwin_mon) over all runs: where the U280's reads of V80 memory wait
    // --read-ahead (with --src-v80), a mask: 1 = uwin_hbm's read-ahead on for these runs (a counter-page read of
    // line 61; line 60 turns it off again at the end), 2 = uwin_ra's on axi_main (line 59 on, 58 off; keep uwin_hbm's
    // off with it), 4 = uwin_ra's WINDOW streams (line 57; 56 = STRICT again at the end; with 2: --read-ahead 6);
    // images without them ignore the reads (word 14, word 64, word 77 stay 0)
    // 2026-10-19: every mode off first (a run that set one and did not reset it left it on for the next tool)
    if (S) for (int line : {60, 58, 56}) (void) S->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];
    if (S && (read_ahead & 1)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 61 * 64) / 8];
    if (S && (read_ahead & 2)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 59 * 64) / 8];
    if (S && (read_ahead & 4)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 57 * 64) / 8];
    const land_v80::Counters c0 = S ? land_v80::Counters::read(S->win) : land_v80::Counters{};
    if (S) printf("client: V80 window read-ahead %s (word 14 = %lu), axi_main read-ahead %s (word 64 = %lu), streams %s (word 77 = %lu)\n",
                  c0.v[14] ? "ON" : "off", (unsigned long) c0.v[14], c0.x[0] ? "ON" : "off", (unsigned long) c0.x[0],
                  c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT", (unsigned long) c0.x[land_v80::Counters::X_WM]);
    land_v80::Counters cr = c0;          // --run-counters: read in the gap before each run
    for (int r = 0; r < reps; r++) {
        if (r && gap_ms) usleep(1000 * gap_ms);
        if (S && run_ctr && r) { const land_v80::Counters c = land_v80::Counters::read(S->win); print_run_counters(r - 1, cr, c); cr = c; }
        if (r) cmpl_all += uint64_t(t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
        t.clearCompleted();
        const auto t0 = std::chrono::steady_clock::now();
        for (uint64_t k = 0; k < n; k++) {
            if (pace_ns) { const auto due = t0 + std::chrono::nanoseconds(k * pace_ns); while (std::chrono::steady_clock::now() < due) {} }
            coyote::rdmaSg sg;
            sg.local_offs  = contig ? k * msg : 0;
            if (stage) {
                memcpy(regsrc + sg.local_offs, reinterpret_cast<const uint8_t *>(ubuf.data()) + sg.local_offs, msg);
                _mm_sfence();
            }
            sg.remote_offs = base + k * msg - rva;  // wraps; cThread adds rva back
            sg.len         = uint32_t(msg);
            t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        }
        posted_all += n;
        using clk = std::chrono::steady_clock;
        const auto tp = clk::now();
        auto us_of = [&](clk::time_point a) { return std::chrono::duration<double, std::micro>(a - t0).count(); };
        // --wait: every completion (the receiver's RoCE ACKs); --ack: the receiver's write-back; whichever comes first
        // is stamped when seen, the run ends when both are in
        bool ok = true, c_in = !wait, a_in = !ack;
        clk::time_point tc = tp, ta = tp;
        while (!(c_in && a_in)) {
            const auto now = clk::now();
            if (!c_in && uint64_t(t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)) >= n) { c_in = true; tc = now; }
            if (!a_in && *ackw >= uint64_t(r + 1)) { a_in = true; ta = now; }
            if (now - t0 > std::chrono::seconds(5)) { ok = false; break; }
        }
        const double us = (ack && a_in) ? us_of(ta) : (wait && c_in) ? us_of(tc) : us_of(clk::now());
        printf("%s run %d: %lu x %lu B %s in %.1f us = %.2f GB/s at t=%.1f ms%s\n",
               ok ? "ok  " : "FAIL", r, (unsigned long) n, (unsigned long) msg, ack ? "receiver-acked" : wait ? "acked" : "posted", us,
               double(size) / (us * 1e3), std::chrono::duration<double, std::milli>(t0 - t_start).count(),
               ok ? "" : " (TIMEOUT: not all writes completed / no ack)");
        if (wait || ack)
            printf("     sender: posted %.1f us (%.2f GB/s), completions %s%.1f us (%.2f GB/s), receiver ack %s%.1f us (%.2f GB/s)\n",
                   us_of(tp), double(size) / (us_of(tp) * 1e3), wait ? "" : "(not waited) ", wait ? us_of(tc) : 0.0,
                   wait ? double(size) / (us_of(tc) * 1e3) : 0.0, ack ? "" : "(none) ", ack ? us_of(ta) : 0.0,
                   ack ? double(size) / (us_of(ta) * 1e3) : 0.0);
        if (!ok) printf("     completed %d of %lu, ack word %lu (want %d)\n", t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE),
                        (unsigned long) n, ack ? (unsigned long) *ackw : 0ul, r + 1);
        failed += !ok;
        if (!ok) break;
    }
    if (!wait && gap_ms) usleep(1000 * gap_ms);   // let the last run land
    if (S && run_ctr && reps) print_run_counters(reps - 1, cr, land_v80::Counters::read(S->win));
    if (S) land_v80::Counters::read(S->win).print(c0);
    if (S && (read_ahead & 1)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 60 * 64) / 8];
    if (S && (read_ahead & 2)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 58 * 64) / 8];
    if (S && (read_ahead & 4)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 56 * 64) / 8];
    t.connSync(true);                    // the receiver checks every byte now
    cmpl_all += uint64_t(t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
    printf("client: %lu WRITEs posted, completed %lu (written back) / %u (status register)\n", (unsigned long) posted_all,
           (unsigned long) cmpl_all, have_regs ? regs.rdma_wr_done(t.getCtid()) - reg0 : 0u);
    delete S;
    delete v80;
    printf(failed ? "LANDING CLIENT FAIL\n" : "LANDING CLIENT DONE\n");
    return failed ? 1 : 0;
}
