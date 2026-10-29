/*
 * rdma_dispatch - E4's RDMA baseline on the testbed (perf_rdma-ackgap16 on both U280s): the Section 2
 * dispatch / combine as CPU-posted RDMA WRITEs, the like-for-like of ce_dispatch (Loom). The CPU stands in for
 * the GPU core that posts in GPU-initiated RDMA (owner 2026-10-11); the U280 reads each payload from V80 HBM
 * peer-to-peer (--src-v80, the default) or from host memory (--src-host).
 *
 * Routing and message order exactly as ce_dispatch / dispatch_bd.cu: top-8 of 256 experts, 8 destination
 * regions of the one peer, one message of H bytes per (token, destination), sorted by destination; combine: one
 * H-byte unit per message back to its region.
 *
 *   sender (client), per run:  t0; post one WRITE per message (send queue of --sq slots, freed by completions);
 *                              ordered: post the 8 B signal WRITE at once (t_issued), then collect every
 *                              completion (t_reaped); flush: wait for every data completion, then post the
 *                              signal (t_issued = t_reaped); wait for the ack in host memory (t_ack)
 *   receiver (server), per run: poll the signal in host memory, post the 8 B ack WRITE
 *
 * All times on the sender CPU's clock (steady_clock). t_issued - t0 = the sender is busy until it has issued the
 * arrival signal (Fig 3's end point, as ce_dispatch's t2 - t0); ordered collects its completions later before it
 * may reuse its buffers (t_reaped). Delivery = t_ack - the one-way flag time (--tokens 0: t_ack = flag round trip).
 * RUNS runs, the first a warm-up; the receiver checks every message of the last run.
 *
 *   buffer (each side, one registered range): [source units: V80 window | host] [receive: messages | host]
 *                                              [flag page: signal word, ack word | host] [flag sources | host]
 *   Host parts are on 2 MiB huge pages from a 2 MiB boundary (Coyote's own RDMA buffers are getMem HPF): on
 *   4 KiB pages the receiving U280 page-faults 1 MiB into the receive region and the rest never lands (E4 10-11).
 *
 *   amy:   rdma_dispatch --server [--port P] [--tokens T] [--H B] [--combine] [--runs R] [--src-host]
 *   rose:  rdma_dispatch --client IP [same] [--flush] [--sq N] [--out FILE] [--read-ahead M]
 * --stage (2026-10-24, --src-host only; owner: real RDMA stacks stage, DeepEP internode_ll.cu:102-164): each message is
 * first copied from its source unit into its own slot of a registered send buffer behind the flag sources (memcpy), then
 * sfence, then posted from there. Every run collects its completions before the next, so the slots are reused safely.
 * --flag-in-data (both sides, 2026-10-25, owner: one protocol for every experiment, as rdma_colln --flag-in-data;
 * ordered only, --src-host): no signal WRITE; the run's last message carries the run number in its last 8 B and the
 * receiver polls that word (--tokens 0: the 8 B signal is the message, as without the option). Registered: the last
 * message is posted from its own slot (O_FMSG), filled before the run's t0 with its unit and the flag (the source is in
 * place, as for every other message); --stage: the flag goes into the last message's send slot after its copy. The
 * receiver's check skips that word; its ack (no data) stays an 8 B WRITE.
 * --read-ahead M (2026-10-19, V80 source): the source V80 window's read-ahead as landing_client (0 none, 6 WINDOW)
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

#include <coyote/cThread.hpp>
#include "/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/src/land_v80.hpp"

namespace {

constexpr int R = 8, E = 256, TOPK = 8;
uint64_t pattern(uint64_t unit, uint64_t off) { return 0x4449000000000000ULL ^ (unit * 0xD6E8FEB86659FD93ULL) ^ (off * 0x9E3779B97F4A7C15ULL); }

// dispatch_bd.cu's routing (identical to ce_dispatch)
unsigned hash(unsigned x) { x ^= x >> 16; x *= 0x7feb352d; x ^= x >> 15; x *= 0x846ca68b; x ^= x >> 16; return x; }
unsigned rank_mask(int t) {
    unsigned mask = 0; int got = 0; unsigned long long used[4] = {0, 0, 0, 0};
    for (int j = 0; got < TOPK; j++) {
        int e = int(hash(unsigned(t * 131 + j)) % E);
        if (used[e >> 6] >> (e & 63) & 1) continue;
        used[e >> 6] |= 1ull << (e & 63); got++;
        mask |= 1u << (e / (E / R));
    }
    return mask;
}
struct Msg { uint64_t unit, slot; };

constexpr uint64_t HUGE = 2ULL << 20;
void *reserve_va(uint64_t len) {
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
uint64_t huge(uint64_t b) { return (b + HUGE - 1) & ~(HUGE - 1); }

}  // namespace

int main(int argc, char **argv) {
    std::string ip, out;
    bool server = false, combine = false, flush = false, src_host = false, stage = false, fid = false;
    int read_ahead = 0;
    uint16_t port = coyote::DEF_PORT;
    int tokens = 1, runs = 22;
    uint64_t H = 7168;
    uint32_t sq = 32;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--server")                       server = true;
        else if (a == "--client" && i + 1 < argc)  ip = argv[++i];
        else if (a == "--port" && i + 1 < argc)    port = uint16_t(atoi(argv[++i]));
        else if (a == "--tokens" && i + 1 < argc)  tokens = atoi(argv[++i]);
        else if (a == "--H" && i + 1 < argc)       H = strtoull(argv[++i], nullptr, 0);
        else if (a == "--combine")                 combine = true;
        else if (a == "--flush")                   flush = true;
        else if (a == "--src-host")                src_host = true;
        else if (a == "--stage")                   stage = true;
        else if (a == "--flag-in-data")            fid = true;
        else if (a == "--read-ahead" && i + 1 < argc) read_ahead = atoi(argv[++i]);
        else if (a == "--sq" && i + 1 < argc)      sq = uint32_t(atoi(argv[++i]));
        else if (a == "--runs" && i + 1 < argc)    runs = atoi(argv[++i]);
        else if (a == "--out" && i + 1 < argc)     out = argv[++i];
        else { server = false; ip.clear(); break; }
    }
    std::vector<Msg> msgs;
    std::vector<std::vector<uint64_t>> by_dest(R);
    for (int t = 0; t < tokens; t++)
        for (unsigned m = rank_mask(t); m; m &= m - 1) by_dest[__builtin_ctz(m)].push_back(uint64_t(t));
    uint64_t slot = 0, unit = 0;
    for (int r = 0; r < R; r++)
        for (uint64_t t : by_dest[r]) msgs.push_back({combine ? unit++ : t, slot++});
    const uint64_t units = combine ? msgs.size() : uint64_t(tokens);
    if (server == !ip.empty() || H % 64 || H == 0 || tokens < 0 || runs < 2 || sq == 0 || msgs.size() * H > (16ULL << 20) ||
        (stage && !src_host) || (fid && (flush || !src_host))) {
        fprintf(stderr, "usage: %s --server | --client IP [--port P] [--tokens T] [--H B, multiple of 64] [--combine]"
                " [--runs R >= 2] [--src-host [--stage] [--flag-in-data]] [--flush (not with --flag-in-data)] [--sq N] [--out FILE]\n", argv[0]);
        return 2;
    }
    // layout, identical on both sides (the peer's offsets index the same layout)
    const uint64_t SRC = pages(units * H), RCV = pages(msgs.size() * H);
    const uint64_t O_RCV = huge(SRC), O_FLAG = O_RCV + RCV, O_FSRC = O_FLAG + 4096, O_STG = O_FSRC + 4096;
    const uint64_t O_FMSG = O_STG + (stage ? RCV : 0);       // --flag-in-data (registered): the last message's own slot
    const uint64_t TOTAL = huge(O_FMSG + (fid ? pages(H) : 0));   // --stage: one send slot per message
    coyote::cThread t(0, getpid(), 0);
    std::unique_ptr<coyote::cThread> v80;
    std::unique_ptr<land_v80::Landing> S;
    uint8_t *va = static_cast<uint8_t *>(reserve_va(TOTAL));
    uint64_t host_from = 0;                               // first offset backed by host memory
    if (!src_host) {
        v80.reset(new coyote::cThread(0, getpid(), 0, nullptr, "loom_versal_fpga"));
        S.reset(new land_v80::Landing(*v80, SRC));
        for (uint64_t u = 0; u < SRC / 8; u++) S->buf[u] = 0;
        for (uint64_t u = 0; u < units; u++)
            for (uint64_t j = 0; j < H / 8; j++) S->buf[u * H / 8 + j] = pattern(u, j);
        v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{S->buf, SRC});
        t.importDmabuf(S->export_fd(), va);
        host_from = O_RCV;
    }
    if (mmap(va + host_from, TOTAL - host_from, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE,
             -1, 0) == MAP_FAILED) { printf("FAIL: mmap\n"); return 1; }
    memset(va + host_from, 0, TOTAL - host_from);
    if (src_host)
        for (uint64_t u = 0; u < units; u++)
            for (uint64_t j = 0; j < H / 8; j++) reinterpret_cast<uint64_t *>(va)[u * H / 8 + j] = pattern(u, j);
    t.userMap(va + host_from, TOTAL - host_from);
    void *mem = server ? t.initRDMA(TOTAL, port, nullptr, va) : t.initRDMA(TOTAL, port, ip.c_str(), va);
    if (!mem) { printf("FAIL: initRDMA\n"); return 1; }
    // the run's arrival word the server polls: the signal, or (--flag-in-data) the last message's last 8 B
    const bool fidm = fid && !msgs.empty();
    volatile uint64_t *sig = fidm ? reinterpret_cast<uint64_t *>(va + O_RCV + msgs.back().slot * H + H - 8)
                                  : reinterpret_cast<uint64_t *>(va + O_FLAG);  // written by the client
    volatile uint64_t *ackw = reinterpret_cast<uint64_t *>(va + O_FLAG + 8);   // written by the server
    uint64_t *fsrc = reinterpret_cast<uint64_t *>(va + O_FSRC);
    // 2026-10-19: every mode off first (a run that set one and did not reset it left it on for the next tool)
    if (S) for (int line : {60, 58, 56}) (void) S->win[(land_v80::UWIN_SIZE - 4096 + line * 64) / 8];
    if (S && (read_ahead & 1)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 61 * 64) / 8];
    if (S && (read_ahead & 2)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 59 * 64) / 8];
    if (S && (read_ahead & 4)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 57 * 64) / 8];
    if (S) {
        const land_v80::Counters c0 = land_v80::Counters::read(S->win);
        printf("V80 source: window read-ahead %s, axi_main read-ahead %s, streams %s\n", c0.v[14] ? "ON" : "off",
               c0.x[0] ? "ON" : "off", c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT");
    }
    t.clearCompleted();
    t.connSync(!server);
    printf("%s: up; %s, %d tokens, %zu messages of %lu B (%.2f MB), source %s, %s, send queue %u, %d runs (the first a warm-up)\n",
           server ? "server" : "client", combine ? "combine" : "dispatch", tokens, msgs.size(), (unsigned long) H,
           double(msgs.size() * H) / 1e6, src_host ? "host memory" : "V80 HBM (peer-to-peer read)",
           flush ? "flush" : "ordered", sq, runs);
    if (fid) printf("%s: flag in data: %s\n", server ? "server" : "client",
                    fidm ? "the last message's last 8 B carry the run number, no signal WRITE" : "no messages, the 8 B signal is the message");

    uint32_t posted = 0, done = 0;
    bool timeout = false;
    auto completed = [&]() { return done = t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE); };
    auto wait_done = [&](uint32_t upto) {   // until at most `upto` WRITEs are outstanding
        const auto tw = std::chrono::steady_clock::now();
        while (posted - completed() > upto)
            if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
    };
    auto post = [&](uint64_t loff, uint64_t roff, uint64_t len) {
        if (posted - done >= sq) wait_done(sq - 1);   // a full send queue waits for a completion
        if (timeout) return;
        coyote::rdmaSg sg; sg.local_offs = loff; sg.remote_offs = roff; sg.len = uint32_t(len);
        t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        posted++;
    };
    auto spin = [&](volatile uint64_t *w, uint64_t v, int secs) {
        const auto tw = std::chrono::steady_clock::now();
        while (*w < v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(secs)) return false;
        return true;
    };
    using clk = std::chrono::steady_clock;
    auto us = [](clk::time_point a, clk::time_point b) { return std::chrono::duration<double, std::micro>(b - a).count(); };
    std::vector<double> issued, reaped, ack;
    FILE *of = (!server && !out.empty()) ? fopen(out.c_str(), "w") : nullptr;
    if (of) fprintf(of, "op,tokens,msgs,H,run,signal_issued_us,reaped_us,ack_us\n");
    int errors = 0;
    for (int r = 0; r < runs && !timeout; r++) {
        const uint64_t v = uint64_t(r) + 1;
        if (!server && fidm && !stage) {                  // the last message's slot: its unit + the flag, before t0
            memcpy(va + O_FMSG, va + msgs.back().unit * H, H);
            reinterpret_cast<uint64_t *>(va + O_FMSG)[H / 8 - 1] = v;
            _mm_sfence();
        }
        t.connSync(!server);                              // both ready (the server polls before the client posts)
        if (server) {
            if (!spin(sig, v, r ? 10 : 60)) { printf("FAIL run %d: no signal\n", r); errors++; break; }
            *fsrc = v;
            post(O_FSRC, O_FLAG + 8, 8);                  // the ack
            wait_done(0);                                 // off the client's timed path (it already has the ack)
        } else {
            const auto t0 = clk::now();
            for (size_t i = 0; i < msgs.size() && !timeout; i++) {
                const Msg &m = msgs[i];
                const bool last = fidm && i + 1 == msgs.size();
                if (stage) {   // --stage: copy the unit into its send slot, sfence, post from the slot
                    memcpy(va + O_STG + i * H, va + m.unit * H, H);
                    if (last) reinterpret_cast<uint64_t *>(va + O_STG + i * H)[H / 8 - 1] = v;   // --flag-in-data
                    _mm_sfence();
                    post(O_STG + i * H, O_RCV + m.slot * H, H);
                } else if (last) {
                    post(O_FMSG, O_RCV + m.slot * H, H);  // --flag-in-data: the last message carries the flag
                } else {
                    post(m.unit * H, O_RCV + m.slot * H, H);
                }
            }
            clk::time_point ti, tr;
            if (flush) { wait_done(0); tr = clk::now(); }
            if (!fidm) {
                *fsrc = v;
                post(O_FSRC, O_FLAG, 8);                  // the signal, behind the data on the one QP
            }
            ti = clk::now();
            if (!flush) { wait_done(0); tr = clk::now(); }   // ordered: the completions, collected later
            if (!spin(ackw, v, 10)) { printf("FAIL run %d: no ack\n", r); errors++; break; }
            const auto ta = clk::now();
            const double i = us(t0, ti), rp = us(t0, tr), a = us(t0, ta);
            printf("%s run %d: signal issued %.2f us, completions %.2f us, ack back %.2f us\n", r ? "    " : "warm", r, i, rp, a);
            if (r) { issued.push_back(i); reaped.push_back(rp); ack.push_back(a); }
            if (of && r) fprintf(of, "%s,%d,%zu,%lu,%d,%.3f,%.3f,%.3f\n", combine ? "combine" : "dispatch", tokens, msgs.size(),
                                 (unsigned long) H, r, i, rp, a);
        }
    }
    if (of) fclose(of);
    if (timeout) { printf("FAIL: timed out (%u posted, %u completed)\n", posted, done); errors++; }
    if (server) {
        const uint64_t *rcv = reinterpret_cast<uint64_t *>(va + O_RCV);
        uint64_t bad = 0;
        for (const Msg &m : msgs)
            for (uint64_t j = 0; j < H / 8; j++)
                bad += (!(fidm && &m == &msgs.back() && j == H / 8 - 1) && rcv[m.slot * H / 8 + j] != pattern(m.unit, j));
        printf("server: %lu of %lu words wrong, signal %lu (want %d)\n", (unsigned long) bad,
               (unsigned long) (msgs.size() * H / 8), (unsigned long) *sig, runs);
        errors += (bad != 0) + (*sig != uint64_t(runs));
    } else if (!issued.empty()) {
        printf("%s %d tokens, %zu x %lu B, %s, source %s (us, %zu runs, median [min max]): signal issued %.2f [%.2f %.2f]"
               "  completions %.2f [%.2f %.2f]  ack back %.2f [%.2f %.2f]\n", combine ? "combine" : "dispatch", tokens,
               msgs.size(), (unsigned long) H, flush ? "flush" : "ordered", src_host ? "host" : "V80", issued.size(),
               pct(issued, 50), pct(issued, 0), pct(issued, 100), pct(reaped, 50), pct(reaped, 0), pct(reaped, 100),
               pct(ack, 50), pct(ack, 0), pct(ack, 100));
    }
    t.connSync(!server);
    if (S && (read_ahead & 1)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 60 * 64) / 8];
    if (S && (read_ahead & 2)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 58 * 64) / 8];
    if (S && (read_ahead & 4)) (void) S->win[(land_v80::UWIN_SIZE - 4096 + 56 * 64) / 8];
    printf("%s: completions written back %d (last run)\n", server ? "server" : "client", t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE));
    printf(errors ? "RDMA DISPATCH FAIL\n" : "RDMA DISPATCH PASS\n");
    return errors ? 1 : 0;
}
