# 2026-12-19 09:37-09:42 CET, hacc-gpu-u55c-01: GPU-initiated RDMA on Coyote's own RDMA, first run (perf_rdma image u55c-perf-rdma, md5 00e026db; drivers hacc-two-rdma)
Card 81 held another user's image (903f) at the start: reverted over JTAG (hdev program revert -d 2) before the run.
- probe: a CPU-posted write (cThread::invoke) and a GPU-posted one (32 B command written by the GPU into the exported command page) both arrive, 0 wrong.
- lat (GPU<->GPU ping-pong, data + flag): one way 12.2-13.0 us for 8 B-16 KiB, 15.8 us at 64 KiB (2 repeats).
- stream 64 MiB: 4 KiB messages 1.43 GB/s, 16 KiB 5.48, 64 KiB 10.45, 1 MiB 10.49 (2 repeats; each command ~2.9 us on the GPU).
- moe: pack 32/128/512 tokens 61-68 / 151-171 / 480-507 us; direct 90-99 / 304-324 / 1020-1043 us. moe_2: GPU 1 direct 512: 4096 wrong words (2 tokens)
  in 1 of 200 rounds; not reproduced in 21,400 more rounds (20261219_0950_rdma2). The series stopped there (|| break); then released.
