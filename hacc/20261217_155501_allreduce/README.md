# 2026-12-17 16:55-17:12 CET: all-reduce of two GPUs over Loom (hacc-gpu-u55c-01, both U55Cs with w38hdr1g2; Coyote examples/loom_switch/gpu/gpu_allreduce.cpp, DESIGN.md 36)
- a1 fine_*: first version, right but slow addition. a2 v2_*: wide loads, stores for small pieces; the CPU-run version beats it below 1 MiB. a3 v3_*: few cache write-backs, teams.
- a4 rep*: the repeats show wrong sums in the GPU-run version (4 and 8 MiB): a side went on to the next round while its own last copy was still reading the vector. a5 big1: hung on it.
- a6 v4_*: fixed (a flag to itself behind the last copies). THE NUMBERS: v4_1..3_gpu, v4_1..3_cpu, `stats.txt` (hacc/gpu/stats.py).
- a7 loc_*: alternating without / with the fix: 4 of 8 runs wrong / 0 of 8 (`fix_on_off.txt`).
252 million packets in all, 0 retransmissions.
