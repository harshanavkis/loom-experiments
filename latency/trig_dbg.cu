// which host call blocks when a copy is enqueued behind a pending cuStreamWaitValue32?
#include <cstdio>
#include <cuda.h>
#include <cuda_runtime.h>
int main() {
  cudaSetDevice(0); cudaFree(0);
  unsigned* flag; char *src, *dst; cudaMalloc(&flag, 4); cudaMalloc(&src, 4096); cudaHostAlloc(&dst, 4096, 0);
  cudaMemset(flag, 0, 4); cudaDeviceSynchronize();
  cudaStream_t ce; cudaStreamCreateWithFlags(&ce, cudaStreamNonBlocking);
  for (int i = 1; i <= 400; i++) {
    cuStreamWaitValue32((CUstream)ce, (CUdeviceptr)flag, i, CU_STREAM_WAIT_VALUE_GEQ);
    void* d0[1] = {dst}; void* s0[1] = {src}; size_t z0[1] = {8};
    cudaMemcpyAttributes a0 = {}; a0.srcAccessOrder = cudaMemcpySrcAccessOrderStream;
    a0.srcLocHint.type = cudaMemLocationTypeDevice; a0.dstLocHint.type = cudaMemLocationTypeHost;
    a0.flags = cudaMemcpyFlagPreferOverlapWithCompute; size_t i0 = 0, f0 = 0;
    cudaMemcpyBatchAsync(d0, s0, z0, 1, &a0, &i0, 1, &f0, ce);
    if (i % 10 == 0) fprintf(stderr, "enqueued %d pairs\n", i);
  }
  unsigned big = 1000; cudaMemcpy(flag, &big, 4, cudaMemcpyHostToDevice); cudaStreamSynchronize(ce);
  fprintf(stderr, "loop part done\n"); cudaMemset(flag, 0, 4); cudaDeviceSynchronize();
  fprintf(stderr, "1 wait enqueue...\n");
  CUresult r = cuStreamWaitValue32((CUstream)ce, (CUdeviceptr)flag, 1, CU_STREAM_WAIT_VALUE_GEQ);
  fprintf(stderr, "  -> %d\n2 cudaMemcpyAsync D2H enqueue...\n", (int)r);
  cudaError_t e = cudaMemcpyAsync(dst, src, 8, cudaMemcpyDeviceToHost, ce);
  fprintf(stderr, "  -> %d\n3 batch D2H enqueue...\n", (int)e);
  void* d[1] = {dst}; void* s[1] = {src}; size_t sz[1] = {8};
  cudaMemcpyAttributes a = {}; a.srcAccessOrder = cudaMemcpySrcAccessOrderStream;
  a.srcLocHint.type = cudaMemLocationTypeDevice; a.dstLocHint.type = cudaMemLocationTypeHost;
  a.flags = cudaMemcpyFlagPreferOverlapWithCompute; size_t idx = 0, fail = 0;
  e = cudaMemcpyBatchAsync(d, s, sz, 1, &a, &idx, 1, &fail, ce);
  fprintf(stderr, "  -> %d\n4 release flag from host...\n", (int)e);
  unsigned one = 1; cudaMemcpy(flag, &one, 4, cudaMemcpyHostToDevice);
  cudaStreamSynchronize(ce); fprintf(stderr, "5 done\n");
  return 0;
}
