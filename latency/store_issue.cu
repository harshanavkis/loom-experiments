// SM time to issue one message as stores (the Loom side of the post-chain measurement, deepep_post.cu --test lat):
// one warp writes the message (8 B: lane 0; 7 KiB token: every lane 224 B as 16 B stores) and then lane 0 stores the
// signal with st.release.sys (orders the data before it, as Loom's sender does). Time = clock64 from before the first
// store until the release store has issued (__syncwarp), converted with the SM clock calibrated against %globaltimer.
// Targets: host-mapped pinned memory (posted PCIe writes, the stand-in for Loom's window behind PCIe) and the GPU's
// own HBM (reference). Prints CSV: target,size,iters,issue_med_ns,issue_p10_ns,issue_p90_ns.
//   store_issue [iters, default 2000]
#include <cuda_runtime.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <vector>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { fprintf(stderr, "%s: %s\n", #x, cudaGetErrorString(e)); exit(1); } } while (0)

__device__ __forceinline__ unsigned long long gtimer() {
    unsigned long long t; asm volatile("mov.u64 %0, %%globaltimer;" : "=l"(t)); return t;
}
__device__ __forceinline__ void st_release_sys(int* p, int v) {
    asm volatile("st.release.sys.global.s32 [%0], %1;" :: "l"(p), "r"(v) : "memory");
}

__global__ void issue(char* dst, int* flag, int bytes, int iters, long long* cyc, unsigned long long* g) {
    const int lane = threadIdx.x;
    const unsigned long long g0 = gtimer();
    const long long c0 = clock64();
    for (int i = 0; i < iters; i++) {
        __syncwarp();
        const long long t0 = clock64();
        if (bytes <= 16) {
            if (lane == 0) *(volatile unsigned long long*)dst = (unsigned long long)i;
        } else {
            int4 v = make_int4(i, lane, i, lane);
            int4* d = (int4*)dst;
            for (int o = lane; o < bytes / 16; o += 32) d[o] = v;
        }
        __syncwarp();
        if (lane == 0) st_release_sys(flag, i + 1);
        __syncwarp();
        const long long t1 = clock64();
        if (lane == 0) cyc[i] = t1 - t0;
        for (long long w = clock64(); clock64() - w < 20000;) {}   // ~10 us between messages: one message at a time
    }
    if (lane == 0) { g[0] = gtimer() - g0; g[1] = (unsigned long long)(clock64() - c0); }
}

int main(int argc, char** argv) {
    const int iters = argc > 1 ? atoi(argv[1]) : 2000;
    long long* cyc; unsigned long long* g;
    CK(cudaMallocManaged(&cyc, iters * sizeof(long long))); CK(cudaMallocManaged(&g, 2 * sizeof(unsigned long long)));
    char *hbuf, *hbuf_d, *dbuf;
    CK(cudaHostAlloc(&hbuf, 1 << 16, cudaHostAllocMapped)); CK(cudaHostGetDevicePointer(&hbuf_d, hbuf, 0));
    CK(cudaMalloc(&dbuf, 1 << 16));
    printf("target,size,iters,issue_med_ns,issue_p10_ns,issue_p90_ns\n");
    for (int target = 0; target < 2; target++) {
        for (int bytes : {8, 7168}) {
            char* d = target ? dbuf : hbuf_d;
            issue<<<1, 32>>>(d + 4096, (int*)d, bytes, iters, cyc, g);
            CK(cudaDeviceSynchronize());
            const double ns_per_cyc = (double)g[0] / (double)g[1];
            std::vector<double> v(iters);
            for (int i = 0; i < iters; i++) v[i] = cyc[i] * ns_per_cyc;
            std::sort(v.begin() + iters / 10, v.end());   // first 10% = warm-up, dropped
            std::vector<double> w(v.begin() + iters / 10, v.end());
            auto q = [&](double f) { return w[(size_t)(f * (w.size() - 1))]; };
            printf("%s,%d,%zu,%.0f,%.0f,%.0f\n", target ? "own_hbm" : "host_mapped_pcie", bytes, w.size(), q(0.5), q(0.1), q(0.9));
        }
    }
    return 0;
}
