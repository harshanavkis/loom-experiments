# 2026-12-18 14:38-14:58 CET, hacc-gpu-u55c-01: PyTorch's gradient sums by the copy engine (DDP hook), everything over Loom (Coyote gpu/README.md 3.11)
Image loom-u55c-w38hdr1g2, add-on Coyote e88f3512 (hook_1, hook_2), then with the fixed placement (h_fix.cmds: hookb_*, and everything after it).
- gpu_allreduce on this link: 8-256 MiB 10.0 GB/s, 0 wrong.
- References: both 55.0 ms; RCCL over the network card net_1..3 36.3-41.1 ms; RCCL over Loom (pause 100 us) loom100_1..2 71.2-71.8 ms; all identical to both.
- Hook (pause 100 us): hook_1 + hookb_2..9 = 9 of 9 pass, 39.4-41.3 ms, identical, 598 of 598 sums checked a run, 0 wrong; long_1 1000 steps identical, 40.1/40.9 ms.
- hook_2 FAILED in loom_ddp_init: 32 of 32 GPU allocations of 2 MiB fell into the same TLB half, nothing sent -> fix: the card sees the region at an address
  of the add-on's choice (cva). In 6 of 8 later runs RCCL's 4 buffers were all in one half.
- Pause 500 us: hook_gap500 35.8/38.0, gap500_a 36.3/36.7 ms, both identical. gap500_a was reported "ok=0" only because long_1 had replaced the 200-step
  reference with a 1000-step one (its 201 lines equal the reference's first 201). The rest of h_gap was stopped: booking handed back early (owner).
- Cards restored 14:58, SERVER RESTORED, 0 Oops.
