# 2026-12-18 15:12-15:14 CET, hacc-gpu-u55c-01: the network card's side of a fair comparison with Loom (nic/nic_floor.sh; no U55C set-up)
- Card: Mellanox ConnectX-5 Ex (MT28800, part 4121), fw 16.35.3006, RoCE, one 100 G port, NUMA 0 like both MI210s, but under another PCIe root port
  (GPU 0 00:01.1, GPU 1 20:03.1, card 60:03.1). perftest without ROCm; no peer-memory module loaded.
- Card's floor, CPU-driven, host memory, both ends on this server (the card turns the traffic around inside, never reaches the switch):
  ib_write_lat 2 B 1.02 us (one way = half the round trip), 4 KiB 2.24, 64 KiB 5.95, 1 MiB 73.8; ib_write_bw 141 Gb/s from 8 KiB (more than the port's
  100 G: the traffic stays inside the card).
- RCCL over the card (rccl_check, CPU-timed, 84 of 84 right where it ran):
  gdr (NCCL_NET_GDR_LEVEL=SYS): FAILS at set-up, ibv_reg_mr_iova2 on GPU memory "Invalid argument" (no peer memory)
  gdrdmabuf (+ NCCL_DMABUF_ENABLE=1): works, GPUDirect via dma-buf: send 4 B 48.9 us, 1 KiB 38.0, 64 MiB 6.46 ms (10.4 GB/s); all-reduce 4 B 50.2, 64 MiB 9.67 ms
  nogdr (as the 12-17 references, copies through host memory): send 4 B 49.1 us, 64 MiB 8.60 ms; all-reduce 4 B 43.7, 64 MiB 8.29 ms
- rocSHMEM GDA (GPU-driven networking): rdma-core 39 has the mlx5 functions it calls (DevX, umem from dma-buf, UAR, ibv_reg_dmabuf_mr); today's rocSHMEM
  (rocm-systems 5a3e8f0) does not compile with ROCm 6.3.3's compiler (__scoped_atomic_thread_fence missing); GDA came with ROCm 7.1.1, lists ConnectX-7.
