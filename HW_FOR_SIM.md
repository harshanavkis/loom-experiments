# Hardware numbers for the simulator (written 2026-10-19 ~22:00 by the hardware session)

All MEASURED on the prototype (amy + rose, U280 loom-switch-qdma64 / perf_rdma-qdma, 100 Gbps), **host memory on both
servers** (owner 2026-10-19: the V80 is replaced by host memory + an AMD PTDMA engine everywhere), every sender waits until it
may reuse its data, controlled CPU environment (bench_env.sh: 2.65 GHz fixed, cores 32-35 on node 1). Tables:
`python3 -I ~/loom-experiments/e5_ptdma/e124_table.py ~/loom-experiments/e5_ptdma/20261019_2103_e124 ~/loom-experiments/e5_ptdma/20261019_2141_e124`
and `~/loom-experiments/e5_ptdma/TABLE_20261019_1722_session.txt` (E5).

## What changed for the validation
- Loom's prototype "copy engine" is now the host's PTDMA engine (one descriptor per message, ~0.65 us per 4 KiB descriptor
  into the U280 window, computed from E1), not the V80. Its small-message stream rate is engine-bound (6.3 GB/s at 4 KiB,
  8.6 at 8 KiB, 12.1-12.2 from 16 KiB) - this is NOT what the model's GPU-store path looks like; a validation against E4/E1
  must model this engine cost, or validate against paths where it does not matter (latency, >= 16 KiB, collectives).
- RDMA reads its payload from host memory (no V80 read cap any more): 11.8-12.2 GB/s at every size.

## E2 one-way latency, us (median of 4,000; 95% CIs within 0.01 us)
| size | Loom CPU stores | Loom PTDMA | RDMA one write | RDMA 64 B writes |
|---|---|---|---|---|
| 8 B flag | 4.07 | 5.24 | 5.11 | 5.05 |
| 64 B | 4.28 | 5.96 | 5.14 | 5.28 |
| 256 B | 4.33 | 6.01 | 5.17 | 6.18 |
| 1 KiB | 6.79 | 5.29 | 5.11 | 10.15 |
| 4 KiB | 18.45 | 6.00 | 5.68 | 25.89 |
| 16 KiB | 69.36 | 7.01 | 6.86 | 89.42 |
| 64 KiB | 279.25 | 10.98 | 10.85 | 348.45 |

## E1 same data, GB/s up to the receiver's ack (median of 10 runs)
| size | Loom PTDMA | RDMA |
|---|---|---|
| 4 KiB | 6.34 | 11.82 |
| 8 KiB | 8.60 | 12.03 |
| 16 KiB | 12.11 | 12.15 |
| 64 KiB - 64 MiB | 12.18-12.19 | 11.87-11.97 |

## E4 dispatch / combine (us, medians of 21 runs): CPU free / buffers free / delivered
Flag one-way (half the 0-token round trip): Loom 4.83, RDMA 5.13.
| point | Loom (PTDMA) | RDMA ordered (issued / completions / delivered) | RDMA flush (issued / delivered) |
|---|---|---|---|
| dispatch 1 | 1.16 / 9.82 / 12.43 | 1.87 / 13.67 / 9.36 | 11.23 / 16.20 |
| dispatch 16 | 2.37 / 79.29 / 82.18 | 42.76 / 61.39 / 59.18 | 61.19 / 65.91 |
| dispatch 128 | 471.95 / 578.72 / 581.46 | 395.95 / 414.72 / 412.29 | 414.44 / 418.93 |
| combine 1 | 1.23 / 11.96 / 15.02 | 1.92 / 14.93 / 12.72 | 14.87 / 19.77 |
| combine 16 | 2.68 / 108.29 / 112.02 | 77.85 / 114.89 / 112.48 | 114.85 / 119.42 |
| combine 128 | 693.65 / 855.11 / 855.59 | 783.78 / 820.93 / 818.50 | 820.86 / 825.25 |
Loom at 128 tokens: the PTDMA ring holds 128 descriptors, so the CPU waits for room (CPU free = 472 us).

## E5 two ranks, both acked (us per collective, slower rank, median of 10 runs) - see TABLE_20261019_1722_session.txt
Loom 1.2-1.4x faster up to 64 KiB (bc 1.04-1.14x), 1.13-1.29x from 256 KiB (bc within 1%).

Paper: ~/loom-paper/evaluation.tex prototype sections and Figs 9-11 were updated by the hardware session with these numbers
(uncommitted). The hardware session's open question for the owner: drop Fig 10 (E4) or keep it.

## 2026-10-19 ~23:00 (hardware session, owner's request): validation moved into the prototype sections
Owner: the model is validated on the prototype's own parameters, inside the hardware subsections, and shown next to the
measurements; at scale the links and endpoints change. Done by the hardware session WITHOUT touching e8-astrasim's model,
configs or runs:
- Tool: ~/loom-experiments/val_model/ (src/proto-replay.cc = a copy of ns-3 scratch/loom-replay.cc for several flows in both
  directions + a send-queue depth, compiled by hand against astra-sim-fresh build/lib64, identical to LoomReplay on
  val_e4 dispatch_t16; run_val.py = configs, fit, all points, compare.tsv / REPORT.txt). Paper run: runs/20261019_2245
  (runs/current -> it).
- Config: e8/cfg/steve_nic/base.txt (the model's host interaction as is) + 100 Gbps links, one switch, host memory everywhere,
  U280 PCIe Gen3 x16 MPS/MRRS 512 = 15.04 GB/s (computed), Loom NIC_PUSH 21/7 cycles at 250 MHz, RDMA NIC_BF 1 (request with
  the doorbell, Coyote's register write), NIC_TX/RX 0 for RDMA. ONE fitted constant: link delay 1,689 ns per link (Loom 8 B
  one-way = 4.07 us measured). No PTDMA or Coyote timing numbers in the model (owner).
- paper: evaluation.tex "Simulator and its validation" (setup; takes the ASTRA-sim/ns-3/NIC-model description and the RDMA-vs-
  H200 sentence from At Scale), model sentences in Microbenchmarks / E4 (now text only, Fig 10 out) / E5; At Scale methodology
  now starts "We scale the validated model ..."; the old Validation paragraph is a % comment; \input{plots/eval-validation}
  is commented out (its green half was the 2026-10-11 V80 prototype). The MoE / collectives / training paragraphs are untouched.
- plot_eval.py (backup .pre_val_20261019): VAL / val_model() / model_style(); model markers in figure_micro and figure_e5 only.

## 2026-10-20 (hardware session, owner's requests)
- Fig 12 (eval-coll) is now one panel per collective (figure*; plot_eval figure_coll; old ratio plot = figure_coll_ratio).
- Fig 10 (eval-e5) = ag / a2a / rs / ar_ring only; broadcast and direct all-reduce out of figure and text.
- NEW link-rate sweep (model, owner-approved): ~/loom-experiments/val_model/run_sweep.py -> val_model/sweep/20261020_main;
  e8/clusters/n16 configs with only the link rate (100-1600 G) and PCIe (Gen5/6/7) changed; written to its own dir, nothing in
  e8-astrasim changed except plot_eval.py (figure_sweep) and ~/loom-paper (plots/eval-sweep.*, "Faster links" paragraph).
