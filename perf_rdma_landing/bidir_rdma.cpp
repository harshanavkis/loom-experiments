/*
 * bidir_rdma - one-way vs bidirectional RDMA WRITE bandwidth between two
 * hosts' U280s on a plain Coyote RDMA image (perf_rdma's bitstream), one QP.
 *
 * Each side's RDMA buffer is 2 x SIZE: the lower half receives the peer's
 * writes, the upper half is this side's source. A run: a barrier (connSync),
 * then, if this side sends, SIZE as SIZE/MSG writes of MSG bytes into the
 * peer's lower half; meanwhile, if the peer sends, this side times its
 * incoming data from the first 8 B landing to the last 8 B landing (both
 * carry a marker unique to the run and the sender), and checks every byte
 * after the run. Then GAP ms idle, and the next run. Both sides print their
 * incoming rate per run: one-way when only one side sends, each direction's
 * share when both do. The perf_rdma image reports no write completions to
 * the sender, so nothing waits on them.
 *
 * Every MSG chunk starts with a marker, so the receiver also records when
 * each chunk lands (us after the run's barrier; all chunks are polled on
 * every pass, so a chunk that becomes visible late does not hide the others):
 * the timeline line. The run's rate is SIZE / (all chunks and the last 8 B
 * present - first chunk seen).
 * --delay-us D: this side starts sending D us after the barrier.
 * --msg-gap-us G: this side waits G us between its writes (a paced sender).
 * --pace G --pace-window W: perf_rdma_pace image only: this card spaces its
 *   landings G cycles apart while it sent payload within the last W cycles
 *   (CSRs 0/1; 0 = off); prints the pacer's counters at the end.
 *
 * No RDMA READs: they are not implemented in hardware, and a READ run crashed
 * rose's driver (NULL pointer in tlb_put_user_pages_ctid at process exit).
 *
 * 2026-10-19: one registered range per side, [incoming: host, SIZE][source: SIZE, host or --src-v80 1 this host's
 * V80 HBM window (the U280 reads it peer-to-peer; --read-ahead 0|2|6 as landing_client)][ack page: host]; the source
 * is refilled (and offloaded to the V80) before each run, as ce_remote --bidir does.
 * --wait 1: a sender waits until its writes have completed (the receiver's RoCE ACKs, written back);
 * --ack 1: a receiver, once all incoming data is present, writes the run's number (8 B WRITE) into the peer's ack
 * word and the sender polls it. With either, each sender prints posted / completions / ack times after the barrier.
 *
 * Usage: bidir_rdma --server | --client SERVER_IP
 *                   [--size B] [--msg B] [--reps N] [--gap-ms G] [--port P]
 *                   [--send 0|1] [--peer-sends 0|1] [--delay-us D] [--msg-gap-us G]
 *                   [--pace G --pace-window W] [--src-v80 1 [--read-ahead M]] [--wait 1] [--ack 1]
 */
#include <sys/mman.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
#include <algorithm>
#include <thread>
#include <stdexcept>
#include <cstring>

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"

constexpr uint64_t HUGE = 2ULL << 20;
static uint64_t huge(uint64_t b) { return (b + HUGE - 1) & ~(HUGE - 1); }
static void *reserve_va(uint64_t len) {
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}

static uint64_t marker(int side, int run) { return 0xB1D1000000000000ULL | (uint64_t(side) << 32) | uint64_t(run); }
static uint64_t word(int side, int run, uint64_t i) { return (uint64_t(side + 1) << 56) ^ (uint64_t(run) << 40) ^ i; }
static uint64_t chunk_marker(int side, int run, uint64_t k) { return 0xC4C4000000000000ULL | (uint64_t(side) << 40) | (uint64_t(run) << 20) | k; }

// The pacer takes wdata[31:0] of every AXI-Lite write and ignores wstrb; a 64-bit
// setCSR arrives as two 32-bit writes (low, then high with zeros in the low lane)
// and leaves 0, so its registers are written with one 32-bit store to the low half.
struct PaceThread : coyote::cThread {
    using coyote::cThread::cThread;
    void set32(uint32_t reg, uint32_t v) { reinterpret_cast<volatile uint32_t *>(ctrl_reg)[2 * reg] = v; }
};

int main(int argc, char **argv) {
    std::string ip;
    bool server = false;
    uint64_t size = 16ULL << 20, msg = 1ULL << 20;
    int reps = 8, gap_ms = 200, send = 1, peer_sends = 1, delay_us = 0, msg_gap_us = 0;
    long pace = -1, pace_window = -1;
    int src_v80 = 0, read_ahead = 0, wait = 0, ack = 0;
    uint16_t port = coyote::DEF_PORT;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--server")                         server = true;
        else if (a == "--client" && i + 1 < argc)    ip = argv[++i];
        else if (a == "--size" && i + 1 < argc)      size = strtoull(argv[++i], nullptr, 0);
        else if (a == "--msg" && i + 1 < argc)       msg = strtoull(argv[++i], nullptr, 0);
        else if (a == "--reps" && i + 1 < argc)      reps = atoi(argv[++i]);
        else if (a == "--gap-ms" && i + 1 < argc)    gap_ms = atoi(argv[++i]);
        else if (a == "--port" && i + 1 < argc)      port = uint16_t(atoi(argv[++i]));
        else if (a == "--send" && i + 1 < argc)      send = atoi(argv[++i]);
        else if (a == "--peer-sends" && i + 1 < argc) peer_sends = atoi(argv[++i]);
        else if (a == "--delay-us" && i + 1 < argc)  delay_us = atoi(argv[++i]);
        else if (a == "--msg-gap-us" && i + 1 < argc) msg_gap_us = atoi(argv[++i]);
        else if (a == "--pace" && i + 1 < argc)      pace = atol(argv[++i]);
        else if (a == "--pace-window" && i + 1 < argc) pace_window = atol(argv[++i]);
        else if (a == "--src-v80" && i + 1 < argc)   src_v80 = atoi(argv[++i]);
        else if (a == "--read-ahead" && i + 1 < argc) read_ahead = atoi(argv[++i]);
        else if (a == "--wait" && i + 1 < argc)      wait = atoi(argv[++i]);
        else if (a == "--ack" && i + 1 < argc)       ack = atoi(argv[++i]);
        else { fprintf(stderr, "usage: see source\n"); return 2; }
    }
    if (server == !ip.empty() || msg == 0 || size % msg || size % 8) { fprintf(stderr, "usage: see source\n"); return 2; }
    const int me = server ? 0 : 1, peer = 1 - me;
    const uint64_t n = size / msg;

    if (src_v80 && (size % 4096)) { fprintf(stderr, "--src-v80 needs --size a multiple of 4 KiB\n"); return 2; }
    PaceThread t(0, getpid(), 0);
    // [incoming: host][source: host or V80 window][ack page: host], the same layout on both sides
    const uint64_t O_IN = 0, O_SRC = huge(size), O_ACK = O_SRC + huge(size), TOTAL = O_ACK + HUGE;
    coyote::cThread *v80 = nullptr;
    land_v80::Landing *S = nullptr;
    uint8_t *va = static_cast<uint8_t *>(reserve_va(TOTAL));
    auto host = [&](uint64_t from, uint64_t to) {
        if (mmap(va + from, to - from, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE,
                 -1, 0) == MAP_FAILED) return false;
        memset(va + from, 0, to - from);
        t.userMap(va + from, to - from);
        return true;
    };
    if (src_v80) {
        v80 = new coyote::cThread(0, getpid(), 0, nullptr, "loom_versal_fpga");
        S = new land_v80::Landing(*v80, size);
        t.importDmabuf(S->export_fd(), va + O_SRC);
        if (!host(O_IN, O_SRC) || !host(O_ACK, TOTAL)) { printf("FAIL: mmap\n"); return 1; }
    } else if (!host(0, TOTAL)) { printf("FAIL: mmap\n"); return 1; }
    uint64_t *buf = static_cast<uint64_t *>(server ? t.initRDMA(TOTAL, port, nullptr, va) : t.initRDMA(TOTAL, port, ip.c_str(), va));
    if (!buf) { printf("FAIL: initRDMA\n"); return 1; }
    volatile uint64_t *in = buf + O_IN / 8;                                              // the peer's writes land here
    uint64_t *src = src_v80 ? reinterpret_cast<uint64_t *>(S->buf) : buf + O_SRC / 8;  // this side's source (V80: its host copy)
    volatile uint64_t *ackw = buf + O_ACK / 8;                                           // the peer's acks of my runs
    uint64_t *asrc = buf + O_ACK / 8 + 1;                                                // my acks' source word
    const uint64_t rva = reinterpret_cast<uint64_t>(t.getQpair()->remote.vaddr);
    (void) rva;
    // --read-ahead (with --src-v80): the source V80 window's read-ahead modes, as landing_client (counter-page reads)
    // 2026-10-19: every mode off first (a run that set one and did not reset it left it on for the next tool)
    if (S) for (int line : {60, 58, 56}) (void) S->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];
    if (S && (read_ahead & 1)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 61 * 64) / 8];
    if (S && (read_ahead & 2)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 59 * 64) / 8];
    if (S && (read_ahead & 4)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 57 * 64) / 8];
    if (S) {
        const land_v80::Counters c0 = land_v80::Counters::read(S->win);
        printf("source: this V80's HBM window; read-ahead %s / axi_main %s / streams %s\n", c0.v[14] ? "ON" : "off",
               c0.x[0] ? "ON" : "off", c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT");
    }
    const bool paced = pace >= 0 || pace_window >= 0;
    if (paced) {
        t.set32(0, uint32_t(pace > 0 ? pace : 0));
        t.set32(1, uint32_t(pace_window > 0 ? pace_window : 0));
        printf("pacer: gap %lu cycles, window %lu cycles\n", (unsigned long) t.getCSR(0), (unsigned long) t.getCSR(1));
    }
    printf("%s: QP up; %d runs of %lu x %lu B, gap %d ms; this side %s, the peer %s\n",
           server ? "server" : "client", reps, (unsigned long) n, (unsigned long) msg, gap_ms,
           send ? "writes" : "does not write", peer_sends ? "writes" : "does not write");

    double sum = 0;
    int counted = 0, failed = 0;
    for (int r = 0; r < reps; r++) {
        if (send) {
            for (uint64_t i = 0; i < size / 8; i++) src[i] = word(me, r, i);
            for (uint64_t k = 1; k < n; k++) src[k * msg / 8] = chunk_marker(me, r, k);
            src[0] = marker(me, r);
            src[size / 8 - 1] = marker(me, r);
            if (S) v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{S->buf, size});
        }
        if (r && gap_ms) usleep(1000 * gap_ms);
        t.clearCompleted();
        t.connSync(!server);                // both sides start the run together
        const auto t0 = std::chrono::steady_clock::now();
        auto spin_us = [&](int us) {
            const auto e = std::chrono::steady_clock::now() + std::chrono::microseconds(us);
            while (std::chrono::steady_clock::now() < e) { }
        };
        // the writes go out from their own thread, so the incoming side is
        // polled from the barrier on even while this side delays or paces
        std::thread poster;
        std::chrono::steady_clock::time_point t_posted = t0;
        // the sender's completions (--wait) and the receiver's ack (--ack), stamped when first seen: polled in the
        // incoming loop too (not after this side's own byte check)
        using clk = std::chrono::steady_clock;
        bool c_in = !(send && wait), a_in = !(send && ack);
        clk::time_point tc = t0, ta = t0;
        auto poll_out = [&]() {
            const auto now = clk::now();
            if (!c_in && uint64_t(t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE)) >= n) { c_in = true; tc = now; }
            if (!a_in && *ackw >= uint64_t(r + 1)) { a_in = true; ta = now; }
        };
        if (send)
            poster = std::thread([&] {
                if (delay_us) spin_us(delay_us);
                for (uint64_t k = 0; k < n; k++) {
                    if (k && msg_gap_us) spin_us(msg_gap_us);
                    coyote::rdmaSg sg;
                    sg.local_offs  = O_SRC + k * msg;       // our source
                    sg.remote_offs = O_IN + k * msg;        // the peer's incoming region
                    sg.len         = uint32_t(msg);
                    t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
                }
                t_posted = std::chrono::steady_clock::now();
            });
        if (peer_sends) {
            const uint64_t m = marker(peer, r);
            bool ok = true;
            std::vector<double> tk(n + 1, 0.0);    // chunk k's first 8 B landed, us after t0; [n] = the last 8 B
            auto us_since = [&](std::chrono::steady_clock::time_point a) {
                return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - a).count();
            };
            std::vector<bool> seen(n + 1, false);
            uint64_t left = n + 1;
            while (left) {
                for (uint64_t k = 0; k <= n; k++) {
                    if (seen[k]) continue;
                    const bool here = (k == 0) ? in[0] == m
                                    : (k == n) ? in[size / 8 - 1] == m
                                    : in[k * msg / 8] == chunk_marker(peer, r, k);
                    if (here) { seen[k] = true; tk[k] = us_since(t0); left--; }
                }
                poll_out();
                if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(10)) { ok = false; break; }
            }
            if (ack && ok) {                // every incoming byte is present: acknowledge the run (after our own posts: one poster)
                if (poster.joinable()) poster.join();
                *asrc = uint64_t(r + 1);
                coyote::rdmaSg sg; sg.local_offs = O_ACK + 8; sg.remote_offs = O_ACK; sg.len = 8;
                t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
            }
            double first = 1e18, last = 0;
            for (uint64_t k = 0; k <= n; k++) if (seen[k]) { first = std::min(first, tk[k]); last = std::max(last, tk[k]); }
            uint64_t bad = 0;
            if (ok)
                for (uint64_t i = 1; i < size / 8 - 1; i++)
                    if (i % (msg / 8)) bad += (in[i] != word(peer, r, i));
            const double us = last - first;
            printf("%s run %d: incoming %lu B first chunk seen to all present in %.1f us = %.2f GB/s, %lu words wrong\n",
                   ok && !bad ? "ok  " : "FAIL", r, (unsigned long) size, us, double(size) / (us * 1e3), (unsigned long) bad);
            if (ok && !bad && r > 0) { sum += double(size) / (us * 1e3); counted++; }
            failed += !(ok && !bad);
            printf("     timeline run %d (us after the barrier, chunk 0..%lu then the last 8 B):", r, (unsigned long) (n - 1));
            for (uint64_t k = 0; k <= n; k++) printf(" %.0f", tk[k]);
            printf("\n");
        }
        if (poster.joinable()) poster.join();
        if (send && (wait || ack)) {        // the sender: its completions (the receiver's RoCE ACKs) and the receiver's ack
            auto us_of = [&](clk::time_point a) { return std::chrono::duration<double, std::micro>(a - t0).count(); };
            const auto tp = t_posted;
            bool ok = true;
            while (!(c_in && a_in)) {
                poll_out();
                if (clk::now() - t0 > std::chrono::seconds(10)) { ok = false; break; }
            }
            const double e = ack ? us_of(ta) : us_of(tc);
            printf("%s out run %d: %lu x %lu B, after the barrier: posts done %.1f us, completions %.1f us, receiver ack %.1f us"
                   " = %.2f GB/s (by the %s)\n", ok ? "ok  " : "FAIL", r, (unsigned long) n, (unsigned long) msg, us_of(tp),
                   wait ? us_of(tc) : 0.0, ack ? us_of(ta) : 0.0, double(size) / (e * 1e3), ack ? "ack" : "completions");
            failed += !ok;
        }
        t.connSync(!server);                // the run is over on both sides
    }
    if (counted) printf("%s: incoming mean of runs 1-%d: %.2f GB/s\n", server ? "server" : "client", reps - 1, sum / counted);
    if (paced) printf("pacer: landings %lu, held %lu cycles\n", (unsigned long) t.getCSR(3), (unsigned long) t.getCSR(2));
    printf("%s: completions written back (last run) %d\n", server ? "server" : "client",
           t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
    if (S) for (int line : {60, 58, 56}) (void) S->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];   // read-ahead off again
    delete S;
    delete v80;
    printf(failed ? "BIDIR FAIL\n" : "BIDIR DONE\n");
    return failed ? 1 : 0;
}
