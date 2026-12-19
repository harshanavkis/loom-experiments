# 2026-12-19 10:21-10:27 CET: perf_rdma image: gpu_rdma with GPU_RDMA_BATCH=1 (data released once a batch) against the earlier way, same programming
- lat one way 8 B/4 KiB/64 KiB: batch 12.2/12.4/16.4 us, each 12.4/12.8/16.6. stream 4 KiB/16 KiB/1 MiB: batch 1.55/5.5-5.6/10.5 GB/s, each 1.35/5.0/10.6.
- moe direct 32/128/512: batch 84-93/278-298/930-954 us, each 92-101/313-333/1046-1073; pack unchanged. A GPU-posted command still costs ~2.6 us (the command's own
  L2 write-back to the cached command page); the CPU posts in 0.5 us. All right, 0 retransmissions.
