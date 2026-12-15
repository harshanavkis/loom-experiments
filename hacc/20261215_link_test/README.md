# First run of loom-u55c-w38arb1g on HACC (hacc-gpu-u55c-01, 2026-12-15 11:37-11:49 CET)
Image bit md5 d563187b, Coyote 2de68a20, driver unchanged (DMA=qdma, kernel 6.8.0-149). One card at a time.
- Both U55Cs: programmed with `hdev program bitstream`, back as 10ee:913f at Gen3 x16, BAR4 256 GiB assigned, no reboot.
- Link up through HACC's switch without RS-FEC; ping from the host's 100G port data1, ~0.06 ms RTT.
- Ping payload <= 480 B answered; 500 B (528 B IP packet) is not, and the card's receive path then stops (STRM down 1) until
  reprogrammed. Card 2 stopped at 500 B; card 1 at 1400 B
  (first image load) and at 800 B (second load, 400 B fine). Likely cause (from the source, not proven in simulation):
  icmp_server.cpp holds a whole packet in packageBuffer1 (depth 64 x 8 B = 512 B) until its checksum is checked.
- Both cards reverted to the default shell (hdev revert, ~40 s), XRT drivers bound, files in /tmp removed.
- Not tested: RDMA/Loom traffic, the 256 GiB window itself, 1 GiB pages.
Scripts: 1 program, 2 link, 3 sizes while stuck, 4 repeat on a fresh image, 5 restore, 6 card 2 + restore.
