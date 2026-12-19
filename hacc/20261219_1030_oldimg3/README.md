# 2026-12-19 10:27-10:44 CET, hacc-gpu-u55c-01: old-image confirmation of the two-way hang fix (takeover of the hang work), then gpu_moe freeze rate
Old image loom-u55c-w38hdr1g2 (md5 4680ce59, Coyote 785583aa, word 76 = 1: no landing limit) + add-on with card-side export addresses (be2a9361, rebuilt
from master, md5 277fef7d; a_old.cmds pointed at hacc-gpu-stage-cslot, which never existed: changed to $GST before it ran).
- both ways: 16 of 16 (send both ways 8, all-to-all 8, up to 64 MiB); GPU addresses often all in one TLB half (000000/111111), card-side 010101; page faults +7 a run,
  drain +0.
- full RCCL check 4 of 4; PyTorch over Loom 2 of 2 and DDP hook 2 of 2 identical to "both" (as_is references fail as always: hipIpcGetMemHandle);
  step times: network card 38-39 ms, RCCL over Loom 70-71, hook 40.
- gpu_moe 10 runs in a row after all that (176 page faults so far): 10 of 10, +2 page faults each, drain 0. Today 1 freeze in 16 gpu_moe runs (20261219_1000_loom).
- Cards restored at the end.
