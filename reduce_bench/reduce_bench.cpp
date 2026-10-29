/*
 * reduce_bench (2026-10-27, for the validation model of Fig 9): the time of one CPU reduction step of ce_colln /
 * rdma_colln --host, the same reduce_cpu (int32 a + b -> o, one thread, target avx2, g++ -O3), on 2 MiB huge pages.
 * Per call as in the collectives: b = the block a peer's DMA just wrote (flushed from the caches before the call: DMA
 * writes on the EPYC land in memory), a and o stay where the previous iteration left them. Prints the median, p10 and
 * p90 of ITERS calls per length. COLD=1 (2026-10-27): a and o are flushed too (in a 16 MiB collective the buffers exceed
 * one CCD's 32 MB L3).
 *   [COLD=1] reduce_bench <iters> <len> [<len> ...]       (run with numactl -C <core> -m 1)
 */
#include <immintrin.h>
#include <sys/mman.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

__attribute__((target("avx2"))) void reduce_cpu(const int32_t *a, const int32_t *b, int32_t *o, uint64_t bytes) {
    for (uint64_t j = 0; j < bytes / 4; j++) o[j] = a[j] + b[j];
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: reduce_bench <iters> <len> [<len> ...]\n"); return 2; }
    const int iters = atoi(argv[1]);
    uint64_t mx = 0;
    for (int i = 2; i < argc; i++) mx = std::max<uint64_t>(mx, strtoull(argv[i], nullptr, 0));
    const uint64_t len2m = ((mx + (2 << 20) - 1) >> 21) << 21;
    auto alloc = [&]() {
        void *p = mmap(nullptr, len2m, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_HUGETLB | MAP_POPULATE, -1, 0);
        if (p == MAP_FAILED) { perror("mmap huge"); exit(1); }
        return static_cast<int32_t *>(p);
    };
    int32_t *a = alloc(), *b = alloc(), *o = alloc();
    for (uint64_t j = 0; j < len2m / 4; j++) { a[j] = int32_t(j); b[j] = int32_t(3 * j); o[j] = 0; }
    volatile int64_t sink = 0;
    const bool cold = getenv("COLD") && atoi(getenv("COLD"));
    for (int i = 2; i < argc; i++) {
        const uint64_t len = strtoull(argv[i], nullptr, 0);
        std::vector<double> t;
        for (int k = 0; k < iters + 1; k++) {
            for (uint64_t x = 0; x < len; x += 64) _mm_clflushopt(reinterpret_cast<char *>(b) + x);
            if (cold)
                for (uint64_t x = 0; x < len; x += 64) { _mm_clflushopt(reinterpret_cast<char *>(a) + x); _mm_clflushopt(reinterpret_cast<char *>(o) + x); }
            _mm_mfence();
            const auto t0 = std::chrono::steady_clock::now();
            reduce_cpu(a, b, o, len);
            const auto t1 = std::chrono::steady_clock::now();
            sink += o[len / 4 - 1];
            b[0] += 1;
            if (k) t.push_back(std::chrono::duration<double, std::nano>(t1 - t0).count());
        }
        std::sort(t.begin(), t.end());
        const double med = t[t.size() / 2];
        printf("len %9lu B: median %10.1f ns  p10 %10.1f  p90 %10.1f  (%.2f GB/s of b at the median)\n", (unsigned long) len, med,
               t[t.size() / 10], t[t.size() * 9 / 10], len / med);
    }
    printf("REDUCE BENCH DONE\n");
    return 0;
}
