// membw: single-thread memcpy bandwidth (2026-10-25, clara's unbalanced DIMMs): copies a SRC buffer of B bytes into DST
// in pieces of P bytes (rdma_colln --stage copies 512 KiB pieces), R rounds; first round = warm-up; prints p50/min GB/s.
//   membw <bytes> <piece> <rounds>      (bind with numactl -C <cores> -m <node>)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static double now() { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s bytes piece rounds\n", argv[0]); return 2; }
    size_t B = strtoull(argv[1], 0, 0), P = strtoull(argv[2], 0, 0); int R = atoi(argv[3]);
    char *s = aligned_alloc(4096, B), *d = aligned_alloc(4096, B);
    memset(s, 1, B); memset(d, 2, B);
    double *g = malloc(sizeof(double) * R);
    for (int r = 0; r <= R; r++) {
        double t0 = now();
        for (size_t o = 0; o < B; o += P) memcpy(d + o, s + o, o + P <= B ? P : B - o);
        double t = now() - t0;
        if (r) g[r - 1] = B / t / 1e9;
        s[r % B]++;
    }
    qsort(g, R, sizeof(double), cmp);
    printf("membw %zu B in %zu B pieces, %d rounds: p50 %.2f GB/s min %.2f max %.2f\n", B, P, R, g[R / 2], g[0], g[R - 1]);
    return d[B - 1] == 3;
}
