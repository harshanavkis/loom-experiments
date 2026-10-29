#include <cstdio>
#include <cuda.h>
#include <cuda_runtime.h>
int main(int argc, char** argv) {
  int d2h = argc > 1 ? atoi(argv[1]) : 0;
  cudaSetDevice(0); cudaFree(0);
  unsigned* flag; char *src, *ddst, *hdst; cudaMalloc(&flag, 4); cudaMalloc(&src, 1 << 22); cudaMalloc(&ddst, 1 << 22);
  cudaHostAlloc(&hdst, 1 << 22, cudaHostAllocMapped);
  cudaMemset(flag, 0, 4); cudaDeviceSynchronize();
  cudaStream_t ce; cudaStreamCreateWithFlags(&ce, cudaStreamNonBlocking);
  for (int i = 1; i <= 200; i++) {
    cuStreamWaitValue32((CUstream)ce, (CUdeviceptr)flag, i, CU_STREAM_WAIT_VALUE_GEQ);
    void* d[1] = {d2h ? hdst : ddst}; void* s[1] = {src}; size_t sz[1] = {8};
    cudaMemcpyAttributes a = {}; a.srcAccessOrder = cudaMemcpySrcAccessOrderStream;
    a.srcLocHint.type = cudaMemLocationTypeDevice; a.dstLocHint.type = d2h ? cudaMemLocationTypeHost : cudaMemLocationTypeDevice;
    a.flags = cudaMemcpyFlagPreferOverlapWithCompute; size_t idx = 0, fail = 0;
    cudaMemcpyBatchAsync(d, s, sz, 1, &a, &idx, 1, &fail, ce);
    if (i % 20 == 0) fprintf(stderr, "d2h=%d enqueued %d\n", d2h, i);
  }
  unsigned big = 1000; cudaMemcpy(flag, &big, 4, cudaMemcpyHostToDevice); cudaStreamSynchronize(ce); fprintf(stderr, "done\n");
}
