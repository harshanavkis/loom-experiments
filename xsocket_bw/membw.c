// CPU write bandwidth into a buffer bound by numactl -m: T threads each stream
// non-temporal stores over their slice (write-only, like a device DMA), reps passes.
//   membw <MiB> <threads> <reps>
#include <immintrin.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static char *buf; static size_t slice; static int reps;
static void *worker(void *a) {
    char *p = buf + (size_t)(long) a * slice;
    __m256i v = _mm256_set1_epi64x(0x5a5a5a5a5a5a5a5aLL);
    for (int r = 0; r < reps; r++)
        for (size_t i = 0; i < slice; i += 32) _mm256_stream_si256((__m256i *)(p + i), v);
    _mm_sfence();
    return NULL;
}
int main(int argc, char **argv) {
    size_t mib = atol(argv[1]); int t = atoi(argv[2]); reps = atoi(argv[3]);
    size_t len = mib << 20; slice = len / t;
    buf = aligned_alloc(2 << 20, len);
    memset(buf, 1, len);                        // fault in under the numactl policy
    pthread_t th[256]; struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    for (long i = 0; i < t; i++) pthread_create(&th[i], NULL, worker, (void *) i);
    for (int i = 0; i < t; i++) pthread_join(th[i], NULL);
    clock_gettime(CLOCK_MONOTONIC, &b);
    double s = (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9;
    printf("%zu MiB x %d reps, %d threads: %.2f GB/s\n", mib, reps, t, (double) len * reps / s / 1e9);
    return 0;
}
