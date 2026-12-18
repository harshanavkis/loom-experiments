#!/usr/bin/env bash
# torch_check.py without a GPU: two CPU processes (gloo) against "both"; tests the program and the idea that the records must be identical, nothing about Loom.
# Then the same pair with TORCH_HOOK=fake: the DDP communication hook of TORCH_HOOK=loom (halve each bucket, sum, hand back a future), the sum by gloo
set -uo pipefail
S=${S:-hacc-build-01}; D=/pub/scratch/hunnibhavi/loom-torch; W=$D/cputest; N=${N:-12}; O="-o BatchMode=yes -o ConnectTimeout=20"
ssh -n $O $S "mkdir -p $W" 2>/dev/null; scp -q $O /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/gpu/rccl/torch_check.py $S:$W/ 2>/dev/null
ssh $O $S "cd $W; export TORCH_DEVICE=cpu OMP_NUM_THREADS=8 MKL_CBWR=COMPATIBLE; P=$D/venv/bin/python
  timeout 500 \$P torch_check.py 0 127.0.0.1 29533 two.rank0 $N > r0.log 2>&1 & timeout 500 \$P torch_check.py 1 127.0.0.1 29533 two.rank1 $N > r1.log 2>&1; wait
  export TORCH_HOOK=fake; timeout 500 \$P torch_check.py 0 127.0.0.1 29543 hook.rank0 $N > h0.log 2>&1 & timeout 500 \$P torch_check.py 1 127.0.0.1 29543 hook.rank1 $N > h1.log 2>&1; wait; unset TORCH_HOOK
  timeout 500 \$P torch_check.py both - - one $N > both.log 2>&1
  for f in r0 r1 h0 h1 both; do echo \"== \$f\"; tail -12 \$f.log; done
  for x in two hook; do for r in 0 1; do cmp \$x.rank\$r one.rank\$r && echo \"\$x rank \$r: identical to both, \$(wc -l < \$x.rank\$r) lines\"; done; done; head -3 two.rank0 two.rank1; cd /; rm -rf $W" 2>/dev/null < /dev/null | grep -vE '^\||^\+-'
