#!/usr/bin/env bash
# gpu_moe of the current sources (parameters out of scratch memory) -> hacc-gpu-stage-uc/gpu_moe_fix; compiled on hacc-build-01 as gpu/build.sh does, the other staged programs stay as they are
C=/scratch/harshanavkis/loom-proj/Coyote; U=/scratch/harshanavkis/loom-proj/hacc-gpu-stage-uc; S=${S:-hacc-build-01}; O="-o BatchMode=yes -o ConnectTimeout=20"; D=/tmp/hunnibhavi_moe
ssh $O $S "rm -rf $D; mkdir -m 700 $D" 2> /dev/null || { echo "BUILD FAILED: no login on $S"; exit 1; }
tar -C $C --exclude='build*' --exclude='*.pre_*' -cf - sw examples/loom_switch/gpu examples/loom_switch/sw/src/loom_switch.hpp | ssh $O $S "tar -C $D -xf -" 2> /dev/null
timeout 300 ssh $O $S "cd $D/examples/loom_switch/gpu && make ROCM=/opt/rocm-6.3.3 MARCH=znver2 OUT=out out/gpu_moe > make.log 2>&1; echo \"make rc \$?\"; grep -E ' error|\*\*\*' make.log | head" 2> /dev/null
scp -q $O $S:$D/examples/loom_switch/gpu/out/gpu_moe $U/gpu_moe_fix.new && mv -f $U/gpu_moe_fix.new $U/gpu_moe_fix && echo "BUILD OK $U/gpu_moe_fix" || echo "BUILD FAILED"; ssh $O $S "rm -rf $D" 2> /dev/null
