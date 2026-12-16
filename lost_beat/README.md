# The lost beat in long GPU streams (2026-12-16)

Cause: `hw/hdl/network/rdma/read_request_trimmer.sv` (RoCE stack, transmit path of the SENDER) tests every beat, payload too, for
the header of an RDMA read request: bytes 0-1 = `45 02`, byte 28 = `0c`. On a match it ends the packet early and swallows the rest of it.
The receiver checks no ICRC (`DISABLE_CRC_CHECK`) and trusts the length in the header, so it acks the short packet; its data is out of
step with its headers from then on, until it is reprogrammed. If the match is in a packet's last beat, the next packet is swallowed
instead and comes back as a retransmission. Payload follows 56 B of headers: the beat holds bytes 8-63 of line L and 0-7 of L+1.

- `predict.py`     which rounds / lines match for the pattern of loom_scatter and gpu_net; compares with every failure
- `run.sh`, `sweep.sh`, `setup.sh`, `one_side.sh`   how it was run; program: Coyote examples/loom_switch/sw/src/loom_scatter.cpp
- `20261216_1`     amy -> rose, U280 loom-switch-w38arb1g (10e22e59): the bug (table below)
- `20261216_2_hdrfix`  the fixed image loom-switch-w38hdr1g (a0a11524, Coyote 821c5010): loom_scatter 1,000 rounds pass, 400 with matching data; test_image; the patched guest
                  driver (vm_patched); old against new image, 4 KiB ping-pong (ab_pingpong)

| run | result |
|---|---|
| D8 (PTDMA, scattered 256 B, as the GPU) | fails in round 2 of 64 MiB = the first with a matching beat (15702), as both MI210 runs |
| A, A2, A3, S1-S5 (CPU, in order) | 8 of 8 break at a predicted line |
| B1, C4, C16 (CPU, scattered, 1/4/16 threads) | fail in a round with a matching beat; the ones survived before show retransmissions |
| E, F, H (`--magic never`: only rounds without a matching beat) | pass: DMA 500, CPU scattered 100, CPU in order 100 rounds, no retransmission |
| G (`--magic only`) | fails in round 1; exactly one line lost, 495919, as predicted |
| after_only_rose | after a failure, reprogramming the receiver alone clears it (the sender keeps no bad state) |

`20261216_1/aborted_overlap`: a sweep started by mistake before the previous one had ended; it stopped by itself.
