# 2026-12-17 16:09-16:30 CET: the new default U55C image (w38hdr1g2, 4680ce59) on hacc-gpu-u55c-01 (second U55C) and hacc-u55c-04
- `gpu/`: the normal Loom test set (loom_pair.sh test): all pass, 0 retransmissions.
- `many1`: first version of `gpu_sdma many`, hung in the test program (lanes of one wave waiting for each other). `many2`: a NOP behind every copy. `many3`: without it.
- `rep/`: 5 repeats of sdma_net, sdma_read, many, gpu_net; medians and ranges in `rep_stats.txt` (hacc/gpu/stats.py).
- `numa.log`: the GPU server's CPU stores 1 MiB through the card into its own host memory at 0.4-0.9 GB/s, whatever the socket; hacc-u55c-04 5.07 GB/s. Same number of
  bursts; the card waits for that host's memory writes (wr_wait_local 229,000 against 3,600 cycles). Cause not known.
Then `../20261217_163000_pair_repeats` (GPU to GPU, 3 repeats, stats.txt) and `../20261217_154216_both_ways` (both directions at once).
Both servers restored, xbutil validate passed on all three cards 16:51.
