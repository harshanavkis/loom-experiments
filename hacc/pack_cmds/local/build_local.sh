#!/usr/bin/env bash
# gpu_moe and gpu_rdma (and gpu_p2p_local) of Coyote's working tree, compiled on the booked server (~40 s) -> loom-proj/hacc-gpu-stage-local (all other programs: those of 12-25). Last line: PROGRAMS OK <folder> or PROGRAMS FAILED
C=${C:-/scratch/harshanavkis/loom-proj/Coyote}; LP=/scratch/harshanavkis/loom-proj; NS=$LP/hacc-gpu-stage-local; G=${S:-hacc-gpu-u55c-01}; O="-o BatchMode=yes -o ConnectTimeout=20"; X=/tmp/hunnibhavi_local; P="gpu_moe gpu_rdma gpu_p2p_local"
bash $C/examples/loom_switch/gpu/check_settings.sh | grep -v '^ok' && { echo "PROGRAMS FAILED: a setting is not printed"; exit 1; }
[ -d $NS ] || cp -r $LP/hacc-gpu-stage-rd16 $NS; tar -C $C --exclude='build*' --exclude='*.pre_*' -cf - sw examples/loom_switch/gpu examples/loom_switch/sw/src/loom_switch.hpp | ssh $O $G "rm -rf $X; mkdir -m 700 $X; tar -C $X -xf -" 2> /dev/null
r=$(timeout 300 ssh -n $O $G "cd $X/examples/loom_switch/gpu && make -j4 ROCM=/opt/rocm-6.3.3 MARCH=znver2 OUT=out $(for p in $P; do printf 'out/%s ' $p; done) > m.log 2>&1; echo make rc \$?; grep -E ' error|\*\*\*' m.log | head" 2> /dev/null); echo "$r"
echo "$r" | grep -q 'make rc 0' || { echo "PROGRAMS FAILED"; exit 1; }; for p in $P; do scp -q $O $G:$X/examples/loom_switch/gpu/out/$p $NS/$p.new && mv -f $NS/$p.new $NS/$p || { echo "PROGRAMS FAILED: copy $p"; exit 1; }; done; ssh -n $O $G "rm -rf $X" 2> /dev/null
{ git -C $C log -1 --format='%h %s'; git -C $C status --short examples/loom_switch/gpu; } > $NS/COMMIT; (cd $NS && md5sum $P); echo "PROGRAMS OK $NS"
