// In-kernel staging copy (the RDMA sender's copy of a message into its registered buffer before it posts: DeepEP's
// send buffer, internode_ll.cu; NCCL's connection buffer slot, prims_simple.h): C CTAs x 512 threads copy N bytes HBM ->
// HBM with 16 B vector loads/stores (grid-stride), then __threadfence. Time = from the first CTA's start until the last
// CTA's copy is complete (%globaltimer, atomics on device memory), one kernel per measurement (launch not included).
// Prints CSV: bytes,ctas,runs,copy_med_ns,copy_p10_ns,copy_p90_ns,gbps_med.
//   stage_copy [runs, default 100]
#include <cuda_runtime.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <vector>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { fprintf(stderr, "%s: %s\n", #x, cudaGetErrorString(e)); exit(1); } } while (0)

__device__ __forceinline__ unsigned long long gtimer() {
    unsigned long long t; asm volatile("mov.u64 %0, %%globaltimer;" : "=l"(t)); return t;
}

__global__ void copy(const int4* src, int4* dst, size_t n16, unsigned long long* t, unsigned* done) {
    if (threadIdx.x == 0) atomicMin(&t[0], gtimer());
    for (size_t i = blockIdx.x * (size_t)blockDim.x + threadIdx.x; i < n16; i += (size_t)gridDim.x * blockDim.x)
        dst[i] = src[i];
    __threadfence();
    __syncthreads();
    if (threadIdx.x == 0 && atomicAdd(done, 1) == gridDim.x - 1) t[1] = gtimer();
}

int main(int argc, char** argv) {
    const int runs = argc > 1 ? atoi(argv[1]) : 100;
    const size_t maxb = 64ull << 20;
    char *src, *dst; unsigned long long* t; unsigned* done;
    CK(cudaMalloc(&src, maxb)); CK(cudaMalloc(&dst, maxb)); CK(cudaMemset(src, 1, maxb));
    CK(cudaMalloc(&t, 2 * sizeof(unsigned long long))); CK(cudaMalloc(&done, sizeof(unsigned)));
    const unsigned long long init[2] = {~0ull, 0}; unsigned long long h[2];
    printf("bytes,ctas,runs,copy_med_ns,copy_p10_ns,copy_p90_ns,gbps_med\n");
    for (size_t b : {64ul, 1024ul, 7168ul, 65536ul, 524288ul, 4ul << 20, 64ul << 20}) {
        for (int c : {1, 2, 4, 8, 16, 32, 132}) {
            std::vector<double> v;
            for (int r = 0; r < runs + 5; r++) {
                CK(cudaMemcpy(t, init, sizeof(init), cudaMemcpyHostToDevice)); CK(cudaMemset(done, 0, sizeof(unsigned)));
                copy<<<c, 512>>>((const int4*)src, (int4*)dst, std::max<size_t>(b / 16, 1), t, done);
                CK(cudaDeviceSynchronize());
                CK(cudaMemcpy(h, t, sizeof(h), cudaMemcpyDeviceToHost));
                if (r >= 5) v.push_back((double)(h[1] - h[0]));   // first 5 = warm-up
            }
            std::sort(v.begin(), v.end());
            auto q = [&](double f) { return v[(size_t)(f * (v.size() - 1))]; };
            printf("%zu,%d,%zu,%.0f,%.0f,%.0f,%.1f\n", b, c, v.size(), q(0.5), q(0.1), q(0.9), b / q(0.5));
        }
    }
    return 0;
}
