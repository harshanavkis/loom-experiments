#include <cstdio>
#include <cuda.h>
#include <cuda_runtime.h>
int main() {
  cudaSetDevice(0); cudaFree(0);
  unsigned* flag; char *src, *dst; cudaMalloc(&flag, 4); cudaMalloc(&src, 4096); cudaMalloc(&dst, 4096);
  cudaMemset(flag, 0, 4); cudaDeviceSynchronize();
  cudaStream_t ce; cudaStreamCreateWithFlags(&ce, cudaStreamNonBlocking);
  cuStreamWaitValue32((CUstream)ce, (CUdeviceptr)flag, 1, CU_STREAM_WAIT_VALUE_GEQ);
  fprintf(stderr, "wait enqueued; batch D2D enqueue...\n");
  void* d[1] = {dst}; void* s[1] = {src}; size_t sz[1] = {8};
  cudaMemcpyAttributes a = {}; a.srcAccessOrder = cudaMemcpySrcAccessOrderStream;
  a.srcLocHint.type = cudaMemLocationTypeDevice; a.dstLocHint.type = cudaMemLocationTypeDevice;
  a.flags = cudaMemcpyFlagPreferOverlapWithCompute; size_t idx = 0, fail = 0;
  cudaError_t e = cudaMemcpyBatchAsync(d, s, sz, 1, &a, &idx, 1, &fail, ce);
  fprintf(stderr, "  -> %d; plain cudaMemcpyAsync D2D enqueue...\n", (int)e);
  e = cudaMemcpyAsync(dst, src, 8, cudaMemcpyDeviceToDevice, ce);
  fprintf(stderr, "  -> %d; release\n", (int)e);
  unsigned one = 1; cudaMemcpy(flag, &one, 4, cudaMemcpyHostToDevice); cudaStreamSynchronize(ce); fprintf(stderr, "done\n");
}
