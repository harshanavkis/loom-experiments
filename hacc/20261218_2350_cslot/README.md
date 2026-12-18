# 2026-12-18/19 night booking (23:15-01:30), hacc-gpu-u55c-01: the two-way hang, fixed in software
- 20261218_2315_rxlim: new image with the loom_rx landing limit (dec18_u55c_rxlim_q, md5 72cfae44, since reverted: Coyote 9987762a). Reads right (10/10 x 245,000
  random loads, 0 wrong); copy engine with RX_CTL 4 vs 0: no cost (64 MiB both ways 11.2 vs 10.4 GB/s). Hang test: all-to-all run 1 HUNG, both drained: card 81
  (6 exports in one TLB half) 356 page faults, landing data waited for the MMU until the drain (157 = 2,535,299), sq_wr free (70 +101, 72 0) but the ack window
  blocked (69 +2.9 M): the circle closes through the stalled receive path too.
- 20261218_2345_regress: same image, RCCL without the both-way operations: run 3 hung in ring all-reduce 4 MiB (same circle: 81 130 page faults, 157 = 2,513,369).
- 20261218_2350_cslot: THE FIX, libloom_rccl with card-side addresses (Coyote be2a9361, md5 bf61c4b3; rebuilt from HEAD bit-identical): with RX_CTL 0 (loom_rx as on
  the old image) 16 of 16 "send both ways"/all-to-all up to 64 MiB passed, every run 7 page faults (the baseline), no drain; full RCCL check (12 operations)
  4/4 with RX_CTL 4 and 4/4 with RX_CTL 0; PyTorch over Loom 4/4 bit-identical; DDP hook 4/4 (40-41 ms a step); MoE 2/2.
- 20261219_0010_oldimg / 0025_oldimg2: old image (md5 4680ce59) programmed and its byte test passed at 00:10, then the SERVER WENT DOWN at ~00:11 (no syslog,
  AER or MCE entry; rebooted 00:14). After it card a1's root port a0:03.1 is gone from the PCIe tree (a1:00.0 = an AMD dummy function); hdev revert -d 1 ran
  but could not rescan; hdev reboot did not reboot. The old-image test did not run; needs a power cycle by HACC's maintainers.
