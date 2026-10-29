/*
 * rdma_pingpong - one-way latency of plain Coyote RDMA WRITEs, host to host
 * (the E2 baseline for uwin_pingpong; perf_rdma bitstream on both U280s).
 * ib_write_lat style: each round one CPU-posted RDMA WRITE of the message
 * with the flag in its last 8 B, into the peer's receive half; the peer's
 * CPU polls that flag and writes back the same way. No completions are
 * used (the perf_rdma image reports none to the sender).
 *
 *   buffer (each side): [send: msg | flag] ... [receive: msg | flag] at R
 *
 * One-way = round trip / 2 on the client's clock; the first WARM rounds are
 * not counted. --size 0: the 8 B flag only.
 *
 * --chunk C: the like-for-like of uwin_pingpong (CPU stores through Loom):
 * per round the CPU stores each C-byte chunk (8 B stores) and posts one RDMA
 * WRITE for it, then posts the flag as its own 8 B WRITE - one work request
 * per chunk instead of one the NIC pulls in bulk (the bulk mode is the
 * baseline for the copy engine's pushes).
 *
 * --sq N: a send queue of N slots, as in any RDMA stack: a post waits while
 * N WRITEs are outstanding, until a completion frees a slot. Without it,
 * bursts of >= 65 posts lose a WRITE and wedge the RoCE stack
 * (20261007_2115_rdma_diag, old perf_rdma image). Completions: the written-back
 * count (checkCompleted), and the shell's status register (STAT_DMA_REG + ctid,
 * lane 3) only while the queue looks full - the old image never wrote the
 * count back (20261007_2126_rdma_sq).
 * --drain N: instead, after every N posts wait until the shell's command
 * queue is empty (CTRL_REG read, as cThread::postCmd does).
 *
 * --src-v80 (both sides): the like-for-like of ce_pingpong --host (E2, Fig 8a): the
 * message's source is this host's V80 HBM (its window imported into the U280, as
 * landing_client --src-v80), so the U280 reads the payload peer-to-peer from the
 * V80; it still lands in the peer's host memory, where its CPU polls the flag.
 * The CPU cannot write a fresh flag into V80 memory each round, so a round is two
 * WRITEs on the QP (in order): the message from V80 memory, then the 8 B flag from
 * host memory - Loom's ce_pingpong --host likewise issues a COPY and a SIGNAL.
 *   buffer (each side): [V80 window: msg] [host: receive msg | flag] [host: flag source]
 *
 * --cqe (client, 2026-10-22, the prototype's stage breakdown): also time each round's post -> the completion count
 * (checkCompleted: the shell writes it back when the RoCE stack has the peer's ACK, cnfg_slave_avx s_rdma_done), i.e.
 * when an RDMA sender may reuse its buffer; then the one-way as usual (polling the count adds host reads to it).
 * --read (2026-10-22, --size 0): no ping-pong; per round the client READs the peer's 8 B word into its receive half and
 * polls it (cleared before the round): round trip = post + doorbell + request on the wire + the peer's payload read +
 * the response on the wire + landing. The server only keeps the word.
 * --read --size S (2026-10-25, Fig 9 (d) reads over sizes): the client READs S bytes (the server's send half: the pattern,
 * its last word a marker) into its receive half per round and polls the last word (cleared before the round; responses
 * land in order); before the last round the whole landing area is cleared and afterwards every word is checked.
 *
 * --read --size S --chunk C (2026-10-26, owner: RDMA's reads at the granularity Loom's window reads arrive in - the PCIe
 * peer-to-peer path hands them over as 256 B pieces): per round the client posts one READ per C bytes of the message,
 * back to back (as a copy engine issues its reads; one cThread, so cThread's own command-FIFO guard holds), and polls the
 * last word (responses land in order); as many READs are out as the RoCE stack lets out.
 *
 * --stage (both sides, 2026-10-24, owner: real RDMA stacks stage - DeepEP internode_ll.cu:102-164, NCCL prims_simple.h:143
 * unless registered): the message lives in a separate user buffer (heap, not registered); every payload WRITE is first
 * copied from it into the registered send half (memcpy), then sfence, then posted. One WRITE per message: the flag is
 * stored into the user buffer and copied with the message (--size 0: the 8 B flag word is the message). --chunk: per chunk
 * the CPU's stores go into the user buffer, then the chunk's copy + sfence + post; the separate flag WRITE is a signal and
 * is not staged. The post time includes the copies.
 *
 * --flag-in-data (both sides, 2026-10-25, owner: one protocol for every experiment, as rdma_colln --flag-in-data): no
 * separate or appended flag; the flag (the round number) overlays the message's last 8 B, so a WRITE is exactly the
 * message (--size 0: the 8 B flag word is the message, as without the option). --chunk: the last chunk carries the flag
 * in its last 8 B, no flag WRITE behind it. The receiver polls the message's last 8 B; the data check skips that word.
 * Not with --src-v80 / --read.
 *
 * Usage: rdma_pingpong --server | --client IP  [--port P] [--size B] [--chunk C] [--sq N | --drain N]
 *        [--rounds N] [--out FILE] [--src-v80 [--read-ahead M]] [--cqe] [--read] [--stage] [--flag-in-data]
 * --read-ahead M (with --src-v80, this side's V80): as landing_client - a mask, 1 = uwin_hbm (line 61), 2 = uwin_ra
 * (line 59), 4 = uwin_ra WINDOW streams (line 57); off again at the end; the V80 read counters are printed.
 * The client also prints the CPU's time to post a round (its WRITEs), as ce_pingpong --host prints its program start.
 */
#include <fcntl.h>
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

static void *reserve_va(uint64_t len) {   // as landing_client: 2 MiB aligned, PROT_NONE until mapped
    constexpr uint64_t HUGE = 2ULL << 20;
    void *p = mmap(nullptr, len + HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::runtime_error("mmap for a reserved address failed");
    return reinterpret_cast<void *>((reinterpret_cast<uint64_t>(p) + HUGE - 1) & ~(HUGE - 1));
}

static double pct(std::vector<double> v, double p) {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    return v[std::min(v.size() - 1, size_t(p / 100.0 * double(v.size())))];
}
static uint64_t pattern(uint64_t off, int side) { return 0x5244000000000000ULL ^ (off * 0x9E3779B97F4A7C15ULL) ^ uint64_t(side); }

// The shell's AVX config registers, mapped a second time (cThread keeps its mapping private)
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
    __attribute__((target("avx2"))) uint32_t lane(uint32_t reg, int i) const {
        const __m256i v = avx[reg];
        switch (i) { case 0: return uint32_t(_mm256_extract_epi32(v, 0)); case 3: return uint32_t(_mm256_extract_epi32(v, 3)); }
        return 0;
    }
    uint32_t rdma_wr_done(int32_t ctid) const { return lane(uint32_t(coyote::CnfgAvxRegs::STAT_DMA_REG) + uint32_t(ctid), 3); }
    uint32_t cmd_queue_used() const { return lane(uint32_t(coyote::CnfgAvxRegs::CTRL_REG), 0); }
};

int main(int argc, char **argv) {
    constexpr int WARM = 100;
    std::string ip, out;
    bool server = false, src_v80 = false, cqe = false, rd = false, stage = false, fid = false;
    uint16_t port = coyote::DEF_PORT;
    uint64_t size = 64, chunk = 0;
    uint32_t sq = 0, drain = 0;
    int rounds = 2100;
    int read_ahead = 0;
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--server")                       server = true;
        else if (a == "--client" && i + 1 < argc)  ip = argv[++i];
        else if (a == "--port" && i + 1 < argc)    port = uint16_t(atoi(argv[++i]));
        else if (a == "--size" && i + 1 < argc)    size = strtoull(argv[++i], nullptr, 0);
        else if (a == "--chunk" && i + 1 < argc)   chunk = strtoull(argv[++i], nullptr, 0);
        else if (a == "--sq" && i + 1 < argc)      sq = uint32_t(atoi(argv[++i]));
        else if (a == "--drain" && i + 1 < argc)   drain = uint32_t(atoi(argv[++i]));
        else if (a == "--rounds" && i + 1 < argc)  rounds = atoi(argv[++i]);
        else if (a == "--out" && i + 1 < argc)     out = argv[++i];
        else if (a == "--src-v80")                 src_v80 = true;
        else if (a == "--cqe")                     cqe = true;
        else if (a == "--read")                    rd = true;
        else if (a == "--stage")                   stage = true;
        else if (a == "--flag-in-data")            fid = true;
        else if (a == "--read-ahead" && i + 1 < argc) read_ahead = atoi(argv[++i]);
        else { server = false; ip.clear(); break; }
    }
    if (server == !ip.empty() || size % 8 || chunk % 8 || (sq && drain) || size > (16ULL << 20) || rounds <= WARM ||
        (src_v80 && chunk) || (rd && (src_v80 || cqe)) || (stage && (src_v80 || rd)) || (fid && (src_v80 || rd))) {
        fprintf(stderr, "usage: %s --server | --client IP [--port P] [--size B, multiple of 8] [--chunk C, multiple of 8]"
                " [--sq N | --drain N] [--rounds N > %d] [--out FILE] [--src-v80 (not with --chunk)] [--stage (not with --src-v80, --read)] [--flag-in-data (not with --src-v80, --read)]\n",
                argv[0], WARM);
        return 2;
    }
    const int side = server ? 0 : 1;
    const uint64_t R = (size + 8 + 4095) & ~4095ULL;       // the receive half
    coyote::cThread t(0, getpid(), 0);
    uint64_t *mem;
    std::unique_ptr<coyote::cThread> v80;
    std::unique_ptr<land_v80::Landing> S;
    uint64_t *flag_src = nullptr;                          // --src-v80: host memory, the flag WRITE's source
    if (src_v80) {
        // [0, R): the V80 window; [R, 2R): host receive half; [2R, 2R + 4096): host flag source
        v80.reset(new coyote::cThread(0, getpid(), 0, nullptr, "loom_versal_fpga"));
        S.reset(new land_v80::Landing(*v80, R));
        for (uint64_t i = 0; i < R / 8; i++) S->buf[i] = i < size / 8 ? pattern(8 * i, side) : 0;
        v80->invoke(coyote::CoyoteOper::LOCAL_OFFLOAD, coyote::syncSg{S->buf, R});
        uint8_t *va = static_cast<uint8_t *>(reserve_va(2 * R + 4096));
        t.importDmabuf(S->export_fd(), va);
        if (mmap(va + R, R + 4096, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0) == MAP_FAILED) {
            printf("FAIL: mmap of the host half\n"); return 1;
        }
        t.userMap(va + R, R + 4096);
        memset(va + R, 0, R + 4096);
        mem = static_cast<uint64_t *>(server ? t.initRDMA(2 * R + 4096, port, nullptr, va)
                                             : t.initRDMA(2 * R + 4096, port, ip.c_str(), va));
        flag_src = reinterpret_cast<uint64_t *>(va + 2 * R);
        printf("source = the V80's HBM window (card VA %p, imported at %p); receive half and flag source in host memory\n",
               (void *) S->buf, (void *) va);
    } else {
        mem = static_cast<uint64_t *>(server ? t.initRDMA(2 * R, port) : t.initRDMA(2 * R, port, ip.c_str()));
    }
    if (!mem) { printf("FAIL: initRDMA\n"); return 1; }
    if (!src_v80) {
        memset(mem, 0, 2 * R);
        for (uint64_t i = 0; i < size / 8; i++) mem[i] = pattern(8 * i, side);
    }
    // --flag-in-data: the flag is the message's last 8 B (FOFF), a WRITE carries exactly the message (FLEN); else it follows it
    const uint64_t FOFF = fid && size ? size - 8 : size, FLEN = fid ? std::max<uint64_t>(size, 8) : size + 8;
    volatile uint64_t *my_flag = mem + (R + FOFF) / 8;     // the peer writes it (host memory in both modes)
    uint64_t *send_flag = mem + FOFF / 8;                   // bulk host mode only
    t.clearCompleted();
    land_v80::Counters c0{};
    if (S) {
        const uint64_t cp = (land_v80::UWIN_SIZE - 4096) / 8;
        if (read_ahead & 1) (void) S->win[cp + 61 * 8];
        if (read_ahead & 2) (void) S->win[cp + 59 * 8];
        if (read_ahead & 4) (void) S->win[cp + 57 * 8];
        c0 = land_v80::Counters::read(S->win);
        printf("V80 read-ahead: uwin_hbm %s, uwin_ra %s, streams %s\n", c0.v[14] ? "ON" : "off", c0.x[0] ? "ON" : "off",
               c0.x[land_v80::Counters::X_WM] ? "WINDOW" : "STRICT");
    }
    t.connSync(!server);                                   // both buffers ready

    std::vector<uint64_t> msg(size / 8);
    for (uint64_t i = 0; i < size / 8; i++) msg[i] = pattern(8 * i, side);
    std::vector<uint64_t> ubuf(msg);                       // --stage: the user buffer (message + flag word), not registered
    ubuf.push_back(0);
    if (stage) printf("staged: every payload WRITE copied from a user buffer into the registered buffer, sfence, then posted\n");
    if (chunk && !rd) printf("chunked: %lu B writes, %lu per message%s\n", (unsigned long) chunk,
                      (unsigned long) ((size + chunk - 1) / chunk), fid ? ", the last one carries the flag" : " + an 8 B flag write");
    if (fid) printf("flag in data: the flag is the message's last 8 B (offset %lu), one WRITE of %lu B per message%s\n",
                    (unsigned long) FOFF, (unsigned long) FLEN, chunk ? " (bulk), or the last chunk" : "");
    ShellRegs regs;
    if ((sq || drain) && !regs.map(0)) { printf("FAIL: cannot map the shell registers\n"); return 1; }
    const int32_t ctid = t.getCtid();
    if (sq) printf("send queue: %u slots, freed by completions (status register)\n", sq);
    if (drain) printf("drain: the command queue empties after every %u posts\n", drain);
    bool timeout = false;
    uint32_t posted = 0, done = 0;                       // done: the last completion count read
    uint64_t waits = 0;                                    // posts that found the send queue full
    auto post = [&](const coyote::rdmaSg &sg) {
        // completions are polled only when the last count says the queue is full, as a stack
        // reaps its CQ: the written-back count (an uncached host read, ~0.1 us - polling it every
        // post cost 1 KiB 2.2 us, 20261007_2208_rdma_ackgap16), and the status register (~1 us
        // MMIO) only while that still says full - the 2026-08-20 perf_rdma never wrote it back
        if (sq && posted - done >= sq) {
            waits++;
            const auto tw = std::chrono::steady_clock::now();
            while (posted - (done = std::max(t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE),
                                             regs.rdma_wr_done(ctid))) >= sq)
                if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
        }
        t.invoke(coyote::CoyoteOper::REMOTE_RDMA_WRITE, sg);
        posted++;
        if (drain && posted % drain == 0) {
            waits++;
            const auto tw = std::chrono::steady_clock::now();
            while (regs.cmd_queue_used())
                if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; return; }
        }
    };
    // bulk: one WRITE of the message and its flag; chunked: store + WRITE per chunk, then the flag
    auto send = [&](uint64_t v) {
        coyote::rdmaSg sg;
        if (src_v80) {   // the message from V80 memory, then the flag from host memory (same QP: in order)
            if (size) { sg.local_offs = 0; sg.remote_offs = R; sg.len = uint32_t(size); post(sg); }
            *flag_src = v;
            sg.local_offs = 2 * R; sg.remote_offs = R + size; sg.len = 8;
            if (!timeout) post(sg);
            return;
        }
        if (!chunk || (fid && !size)) {
            if (stage) {   // the flag into the user buffer, then message + flag into the registered buffer
                ubuf[FOFF / 8] = v;
                memcpy(mem, ubuf.data(), FLEN);
                _mm_sfence();
            } else {
                *send_flag = v;
            }
            sg.local_offs = 0; sg.remote_offs = R; sg.len = uint32_t(FLEN);
            post(sg);
            return;
        }
        for (uint64_t off = 0; off < size && !timeout; off += chunk) {
            const uint64_t len = std::min(chunk, size - off);
            uint64_t *dst = stage ? ubuf.data() : mem;
            for (uint64_t w = off / 8; w < (off + len) / 8; w++) dst[w] = msg[w];
            if (fid && off + len == size) dst[FOFF / 8] = v;   // --flag-in-data: the last chunk carries the flag
            if (stage) { memcpy(mem + off / 8, ubuf.data() + off / 8, len); _mm_sfence(); }
            sg.local_offs = off; sg.remote_offs = R + off; sg.len = uint32_t(len);
            post(sg);
        }
        if (fid) return;
        *send_flag = v;
        sg.local_offs = size; sg.remote_offs = R + size; sg.len = 8;
        if (!timeout) post(sg);
    };
    std::vector<double> oneway, post_ns, cqe_ns;           // client: one-way, the CPU's time to post a round, post -> completion
    if (rd) {
        // --read: the server's word at offset 0 (its send half), READ into the client's receive half at R
        const uint64_t RW = size ? size / 8 : 1;               // words read per round
        volatile uint64_t *land = mem + R / 8 + RW - 1;
        if (server) { for (uint64_t w = 0; w + 1 < RW; w++) mem[w] = pattern(8 * w, 0); mem[RW - 1] = 0x5245414457524421ULL; }
        const uint64_t RC = chunk ? chunk : 8 * RW;            // bytes per READ
        if (!server && chunk) printf("chunked reads: %lu B per READ, %lu READs per message, posted back to back\n",
                                     (unsigned long) RC, (unsigned long) ((8 * RW + RC - 1) / RC));
        t.connSync(!server);
        for (int i = 1; i <= rounds && !server && !timeout; i++) {
            if (i == rounds) memset(mem + R / 8, 0, 8 * RW);
            *land = 0;
            _mm_mfence();
            coyote::rdmaSg sg;
            const auto t0 = std::chrono::steady_clock::now();
            for (uint64_t off = 0; off < 8 * RW; off += RC) {
                sg.local_offs = R + off; sg.remote_offs = off; sg.len = uint32_t(std::min(RC, 8 * RW - off));
                t.invoke(coyote::CoyoteOper::REMOTE_RDMA_READ, sg);
            }
            while (*land == 0) if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(5)) { timeout = true; break; }
            const auto t1 = std::chrono::steady_clock::now();
            if (i > WARM) oneway.push_back(std::chrono::duration<double, std::nano>(t1 - t0).count());
        }
        if (timeout) printf("FAIL: READ timed out\n");
        if (!server && !timeout && *land != 0x5245414457524421ULL) { printf("FAIL: READ landed %lx\n", (unsigned long) *land); timeout = true; }
        if (!server && !timeout) {
            uint64_t bad = 0;
            for (uint64_t w = 0; w + 1 < RW; w++) bad += mem[R / 8 + w] != pattern(8 * w, 0);
            printf("client: last READ %lu of %lu words wrong\n", (unsigned long) bad, (unsigned long) RW);
            if (bad) timeout = true;
        }
        if (!server && !oneway.empty())
            printf("read %lu B%s round trip (ns, %zu samples): p0 %.0f  p1 %.0f  p10 %.0f  p50 %.0f  p90 %.0f  p99 %.0f  max %.0f  (p50 %.3f GB/s)\n",
                   (unsigned long) (8 * RW), chunk ? (" in " + std::to_string(RC) + " B READs").c_str() : "", oneway.size(), pct(oneway, 0), pct(oneway, 1), pct(oneway, 10), pct(oneway, 50), pct(oneway, 90),
                   pct(oneway, 99), pct(oneway, 100), 8.0 * RW / pct(oneway, 50));
        if (!server && !out.empty()) {
            FILE *f = fopen(out.c_str(), "w");
            if (f) { for (double x : oneway) fprintf(f, "%.1f\n", x); fclose(f); }
        }
        t.connSync(!server);
        printf(timeout ? "RDMA PINGPONG FAIL\n" : "RDMA PINGPONG PASS\n");
        return timeout ? 1 : 0;
    }
    for (int i = 1; i <= rounds && !timeout; i++) {
        const uint64_t v = uint64_t(i);
        if (server) {
            const auto tw = std::chrono::steady_clock::now();
            while (*my_flag != v) if (std::chrono::steady_clock::now() - tw > std::chrono::seconds(5)) { timeout = true; break; }
            if (timeout) break;
            send(v);
        } else {
            const auto t0 = std::chrono::steady_clock::now();
            send(v);
            const auto tp = std::chrono::steady_clock::now();
            if (i > WARM) post_ns.push_back(std::chrono::duration<double, std::nano>(tp - t0).count());
            if (cqe) {   // the completion of this round's WRITE(s): the written-back count reaches `posted`
                while (!timeout && t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE) < posted)
                    if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(5)) { timeout = true; break; }
                const auto tc = std::chrono::steady_clock::now();
                if (i > WARM) cqe_ns.push_back(std::chrono::duration<double, std::nano>(tc - t0).count());
            }
            while (!timeout && *my_flag != v) if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(5)) { timeout = true; break; }
            const auto t1 = std::chrono::steady_clock::now();
            if (i > WARM) oneway.push_back(std::chrono::duration<double, std::nano>(t1 - t0).count() / 2);
        }
    }
    if (timeout) printf("FAIL: round timed out (flag %lu)\n", (unsigned long) *my_flag);
    uint64_t bad = 0;
    for (uint64_t i = 0; i < size / 8; i++) bad += (!(fid && i == FOFF / 8) && mem[R / 8 + i] != pattern(8 * i, 1 - side));
    printf("%s: last message %lu of %lu words wrong, flag %lu (want %d)\n", server ? "server" : "client",
           (unsigned long) bad, (unsigned long) (size / 8), (unsigned long) *my_flag, rounds);
    printf("%s: %u WRITEs posted, completed %u (written back) / %u (status register), %lu waits\n", server ? "server" : "client",
           posted, t.checkCompleted(coyote::CoyoteOper::REMOTE_RDMA_WRITE), regs.avx ? regs.rdma_wr_done(ctid) : 0,
           (unsigned long) waits);
    const int errors = timeout + (bad != 0) + (*my_flag != uint64_t(rounds));
    if (!server && !oneway.empty()) {
        printf("one-way %lu B (ns, %zu samples): p0 %.0f  p1 %.0f  p10 %.0f  p50 %.0f  p90 %.0f  p99 %.0f  p99.9 %.0f  max %.0f\n",
               (unsigned long) size, oneway.size(), pct(oneway, 0), pct(oneway, 1), pct(oneway, 10), pct(oneway, 50),
               pct(oneway, 90), pct(oneway, 99), pct(oneway, 99.9), pct(oneway, 100));
        if (!out.empty()) {
            FILE *f = fopen(out.c_str(), "w");
            if (f) { for (double x : oneway) fprintf(f, "%.1f\n", x); fclose(f); }
        }
        printf("post %lu B (ns, %zu samples): p0 %.0f  p50 %.0f  p90 %.0f  p99 %.0f  max %.0f  (CPU time to post a round)\n",
               (unsigned long) size, post_ns.size(), pct(post_ns, 0), pct(post_ns, 50), pct(post_ns, 90), pct(post_ns, 99),
               pct(post_ns, 100));
        if (!cqe_ns.empty())
            printf("cqe %lu B (ns, %zu samples): p0 %.0f  p50 %.0f  p90 %.0f  p99 %.0f  max %.0f  (post -> completion count)\n",
                   (unsigned long) size, cqe_ns.size(), pct(cqe_ns, 0), pct(cqe_ns, 50), pct(cqe_ns, 90), pct(cqe_ns, 99),
                   pct(cqe_ns, 100));
    }
    if (S) {
        land_v80::Counters::read(S->win).print(c0);
        const uint64_t cp = (land_v80::UWIN_SIZE - 4096) / 8;
        if (read_ahead & 1) (void) S->win[cp + 60 * 8];
        if (read_ahead & 2) (void) S->win[cp + 58 * 8];
        if (read_ahead & 4) (void) S->win[cp + 56 * 8];
    }
    t.connSync(!server);
    printf(errors ? "RDMA PINGPONG FAIL\n" : "RDMA PINGPONG PASS\n");
    return errors ? 1 : 0;
}
