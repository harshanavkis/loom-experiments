# 2026-12-19 09:46-09:54 CET: perf_rdma image again: Coyote's own perf_rdma (CPU, host memory) as baseline, gpu_rdma repeats, the rare MoE error
- perf_rdma (examples/09_perf_rdma sw with LOOM_DEV, built for the GPU server's CPU: -march=native from hacc-build-01 gave SIGILL = rc 132 in a_base):
  write 64 B 0.16 GB/s (5.2 us), 4 KiB 7.70, 16 KiB 10.38, 64 KiB 11.33, 1 MiB 11.66 GB/s; read 4 KiB 4.24, 16 KiB 9.80, 1 MiB 11.65 GB/s (64 B 7.6 us).
- gpu_rdma lat/stream third repeat: as 20261219_0945_rdma. moe direct 512: 1000 + 10000 rounds 0 wrong; pack 512 10000 rounds 0 wrong; full moe set passes.
