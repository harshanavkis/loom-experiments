# 2026-12-19 09:54-10:14 CET: Loom image (loom-u55c-w38hdr1g2) for the same measurements
- gpu_sdma pair (copy engine started by the GPU, into the other GPU, CPU echo): one way 0 B 6.5 us, 4 KiB 7.4, 64 KiB 10.7, 1 MiB 53; 64 MiB streams 4 KiB 7.1 GB/s,
  64 KiB 11.6, 1 MiB 12.1 (3 runs each direction).
- gpu_pp (the GPUs' own stores, GPU<->GPU, ack window 32): one way 0 B 5.84 us, 64 B-4 KiB 7.9-8.2, 16 KiB 19.5, 64 KiB 64.
- gpu_moe copy-per-token (3 runs): 32/128/512 tokens 71-80 / 202-226 / 640-651 us, 0 wrong.
- FREEZE at pack_1 (new gpu_moe, first run in the hold): card a1 drained (CSR 207 = 23.8 G cycles) after an MMU miss of ~64 ms (166 = 16.1 M cycles), 37 page
  faults (126); 192 retransmissions, 5 PSN drops; uwin_pingpong (stores) failed afterwards = link frozen. Same mechanism as the RCCL two-way hang (loom-twoway-hang).
