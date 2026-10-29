E810 RDMA WRITE bandwidth, clara (client) <-> amy (server), 2026-09-27.
perftest 26.07.7 built here against nix rdma-core 62.0 (install/bin). Run
under sudo (memlock limit is 8 MiB for the user). irdma0, RoCE v2 GID 1,
10.9.9.x, MTU 9000 (RoCE MTU 4096), both sides numactl -N 0 -m 0 (E810 is
on NUMA 0; the FPGAs are on NUMA 1). Rates are from the NICs' own
ip4In/OutOctets counters, sampled 1 s, steady state (run_e810.sh);
run_with_eth.sh adds ethtool drop/pause diffs. perftest -b reports the SUM
of both directions.

  4 MiB msgs          per-direction GB/s        retrans   rx_dropped.nic
  one-way, 1 QP       6.30                      ~4.5k     ~3k   (amy)
  one-way, 4 QP       12.30                     ~44k      ~49k  (amy)
  bidir,   1 QP       6.02 + 6.34               13k       10k   (both)
  bidir,   4 QP       12.30 + 12.37             23k       23k   (both)

=> One RC QP carrying both directions does NOT halve on the E810 (bidir per
   direction == its one-way rate), and NUMA-0 host memory sustains ~12.3 GB/s
   reads + ~12.3 GB/s writes at once.
BENCH CAVEAT: the path is LOSSY. The receiving E810 drops (rx_dropped.nic)
without flow control; 802.3x pause on both NICs did not help - amy sent
~12k XOFF, clara received none, drops continued (the switch does not turn
pause into backpressure). One QP is therefore loss-limited to ~50 Gb/s by
go-back-N; more QPs hide it. A clean E810 baseline needs PFC on the switch
ports (FS N8550-32C, LLDP: clara 1/0/8, amy 1/0/7).

2026-09-28 RERUN AFTER SWITCH FLOW CONTROL (flow-control enable on 1/0/7 and
1/0/8, running config only; NIC pause rx/tx on, negotiated). LOSSLESS: 0
retransmits and 0 rx_dropped in every run; receivers send XOFF instead.
  one-way, 1 QP       6.33
  one-way, 2 QP       11.56
  one-way, 4 QP       12.28
  bidir,   1 QP       5.99 + 6.35
  bidir,   4 QP       12.33 + 12.36
=> ~50 Gb/s per QP is the E810's own per-QP receive limit (same NUMA-0
   pinning reaches line rate with more QPs; the receiver pauses the link).
   1-QP bidir still does not halve.

2026-09-29 LATENCY (run_lat.sh; 1 QP, 10000 iters, NUMA 0, lossless link).
ib_write_lat reports one way = RTT/2 (ping-pong, CPU polls the landed
buffer); ib_read_lat reports the full read round trip. Typical [us]:
  size   write (inline, max 101 B)   write (-I 0)   read
  8 B    5.40                        5.93           10.48
  16 B   5.43                        5.95           10.47
  32 B   5.52                        5.95           10.51
  64 B   5.48                        6.03           10.60
99.9th percentile: writes 8.3-9.7, reads 14.7-17.3. Raw: runs/lat/.

2026-09-29 CONNECTX-7 LATENCY (run_lat_cx7.sh): jamie (client, NUMA 0) ->
ian (server, NUMA 1), mlx5_0, 200 Gb/s DIRECT cable (no switch), RoCE v2
GID 3 on the existing link-local IPv4 (169.254.x), netdev MTU 1500 -> RoCE
MTU 1024; nothing reconfigured. 1 QP, 10000 iters. Typical [us]:
  size   write (inline, max 220 B)   write (-I 0)   read
  8 B    1.06                        1.51           2.19
  16 B   1.07                        1.50           2.13
  32 B   1.08                        1.49           2.21
  64 B   1.13                        1.56           2.19
99.9th percentile: writes 3.0-3.6, reads 5.5-6.5. Raw: runs/lat_cx7/.
=> ~5x lower than the E810 (5.4 / 5.9 / 10.5). The E810 path also crosses
   the FS switch, which cannot account for ~4 us, so most of the gap is the
   E810/irdma itself.
