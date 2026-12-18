# 2026-12-18 14:20 CET, hacc-gpu-u55c-01: cause of RCCL's both-way send/receive hang (Coyote examples/loom_switch/gpu/README.md 3.8)
Image loom-u55c-w38hdr1g2, add-on of Coyote e88f3512. Card 81 first held another user's Coyote image (reverted, run_refused.log).
1. small_1..6 (a_small, a2_small): "send both ways" at 4 B / 1 KiB, CSRs 122-135 (shell write path, MMU) before/after each run. A side with more than 4 of
   RCCL's six 2 MiB exports in one half of the card's 4 KiB TLB (VA bit 21; 1024 sets x 4 ways) has 15 page faults (CSR 126) a run, a 4+2 side 7, in all
   12 sides; landing data waits for the MMU (125) +100-270 k cycles there, +1 k on 4+2 sides. Faults resolved in ~0.1 ms (no 5 ms ops this time).
2. hang_1 (b_hang): up to 256 KiB with the drain threshold at 100 ms (25,000,000 cycles): hung on a1 (exports 000000). The MMU stayed in a miss for
   25,011,339 cycles (CSR 166, longest run of 134), landing data waited 25,011,346 (157), the ingress waited 25,000,001 (70) and drained: the miss was
   resolved 45 us after the drain freed the PCIe link -> the driver's fix (MMIO to the card) waited behind the GPU's writes into the window. Cards restored.
