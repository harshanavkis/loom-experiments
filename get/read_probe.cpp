// read_probe: one 8 B CPU load from the U280's uwin at an offset with no
// window bound (loom_read answers it on the card, all ones, no network),
// with the reader counters (CSR 192-198) before and after. A smoke test of
// the shell's read path before any read that needs the network.
//   read_probe [offset]   (default 0x400000)
#include <unistd.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <chrono>
#include <immintrin.h>
#include <coyote/cThread.hpp>

int main(int argc, char *argv[]) {
    const uint64_t off = argc > 1 ? strtoull(argv[1], nullptr, 0) : 0x400000;
    coyote::cThread t(0, getpid(), 0, nullptr, "coyote_fpga");
    const char *win = static_cast<const char *>(t.mapUwin(off + 4096));
    uint64_t c0[7], c1[7];
    for (int i = 0; i < 7; i++) c0[i] = t.getCSR(192 + i);
    _mm_lfence();
    const auto t0 = std::chrono::steady_clock::now();
    const uint64_t v = *reinterpret_cast<const volatile uint64_t *>(win + off);
    _mm_lfence();
    const auto t1 = std::chrono::steady_clock::now();
    for (int i = 0; i < 7; i++) c1[i] = t.getCSR(192 + i);
    printf("load at uwin 0x%lx: %016lx in %.2f us\n", (unsigned long) off, (unsigned long) v,
           std::chrono::duration<double, std::micro>(t1 - t0).count());
    const char *n[7] = {"reads", "answered", "failed", "far rejected", "slot wait", "stray", "lines"};
    for (int i = 0; i < 7; i++) printf("  %-13s %lu\n", n[i], (unsigned long) (c1[i] - c0[i]));
    t.unmapUwin();
    const bool ok = v == ~0ULL && c1[0] - c0[0] == 1 && c1[1] - c0[1] == 1 && c1[2] - c0[2] == 1;
    printf(ok ? "READ PROBE PASS\n" : "READ PROBE FAIL\n");
    return ok ? 0 : 1;
}
