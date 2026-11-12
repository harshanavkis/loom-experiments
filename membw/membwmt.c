// membwmt: multi-thread memcpy bandwidth (2026-11-01, clara node 1 has 5 of 8 memory channels; membw.c is single-thread and
// cannot load the channels): T threads, each copies its own SRC of B bytes into its own DST, R rounds after one warm-up; all
// threads start each round together (barrier); prints the aggregate copy rate (bytes copied / slowest thread's time) p50/min/max.
// A copy reads B and writes B: the memory traffic is twice the printed rate.
//   membwmt <threads> <bytes per thread> <rounds>      (bind with numactl -C <cores> -m <node>)
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static double now() { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static int T, R; static size_t B; static pthread_barrier_t bar; static double *tt;
static void *run(void *arg) {
    long k = (long) arg;
    char *s = aligned_alloc(4096, B), *d = aligned_alloc(4096, B);
    memset(s, 1, B); memset(d, 2, B);
    for (int r = 0; r <= R; r++) {
        pthread_barrier_wait(&bar);
        double t0 = now();
        memcpy(d, s, B);
        tt[r * T + k] = now() - t0;
        s[r % B]++;
    }
    return (void *)(long) d[0];
}
int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s threads bytes rounds\n", argv[0]); return 2; }
    T = atoi(argv[1]); B = strtoull(argv[2], 0, 0); R = atoi(argv[3]);
    tt = calloc((size_t)(R + 1) * T, sizeof(double));
    pthread_barrier_init(&bar, 0, T);
    pthread_t *th = malloc(sizeof(pthread_t) * T);
    for (long k = 0; k < T; k++) pthread_create(&th[k], 0, run, (void *) k);
    for (int k = 0; k < T; k++) pthread_join(th[k], 0);
    double *g = malloc(sizeof(double) * R);
    for (int r = 1; r <= R; r++) {
        double m = 0;
        for (int k = 0; k < T; k++) if (tt[r * T + k] > m) m = tt[r * T + k];
        g[r - 1] = (double) B * T / m / 1e9;
    }
    qsort(g, R, sizeof(double), cmp);
    printf("membwmt %d threads x %zu B, %d rounds: copy p50 %.2f GB/s min %.2f max %.2f (memory traffic 2x)\n", T, B, R, g[R / 2], g[0], g[R - 1]);
    return 0;
}
