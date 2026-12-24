#!/usr/bin/env bash
# The GPU programs of Coyote's working tree for the test of 16 open reads, compiled on the server (normal and -DMOE_XL at the same time) -> loom-proj/hacc-gpu-stage-rd16; if that fails the programs of 12-24 stay in it (hacc-gpu-stage-fair: they do not print
# every setting). Prints PROGRAMS NEW or PROGRAMS OLD in the last line
LP=${LP:-/scratch/harshanavkis/loom-proj}; C=$LP/Coyote; G=${S:-hacc-gpu-u55c-01}; NS=$LP/hacc-gpu-stage-rd16; O="-o BatchMode=yes -o ConnectTimeout=20"; X=/tmp/hunnibhavi_xl; D=$(mktemp -d)
bash $C/examples/loom_switch/gpu/check_settings.sh || echo "WARNING: a program does not print all its settings"
rm -rf $NS; cp -r $LP/hacc-gpu-stage-fair $NS; cp $NS/gpu_rdma_new $NS/gpu_rdma
( ST=$NS S=$G bash $HOME/loom-experiments/hacc/gpu/build.sh < /dev/null > $D/n.log 2>&1 ) & n=$!
tar -C $C --exclude='build*' --exclude='*.pre_*' -cf - sw examples/loom_switch/gpu examples/loom_switch/sw/src/loom_switch.hpp | ssh $O $G "rm -rf $X; mkdir -m 700 $X; tar -C $X -xf -" 2> /dev/null
timeout 300 ssh -n $O $G "cd $X/examples/loom_switch/gpu && make -j4 ROCM=/opt/rocm-6.3.3 MARCH='znver2 -DMOE_XL' OUT=outx outx/gpu_moe outx/gpu_rdma > mx.log 2>&1; echo xl rc \$?; grep -E ' error' mx.log | head -3" 2> /dev/null | tee $D/x.log
wait $n; tail -3 $D/n.log; x=0; grep -q 'xl rc 0' $D/x.log && scp -q $O $G:$X/examples/loom_switch/gpu/outx/gpu_moe $NS/gpu_moe_xl && scp -q $O $G:$X/examples/loom_switch/gpu/outx/gpu_rdma $NS/gpu_rdma_xl && x=1; ssh -n $O $G "rm -rf $X" 2> /dev/null
if [ $x = 1 ] && grep -q 'BUILD OK ' $D/n.log; then cp $NS/gpu_rdma $NS/gpu_rdma_new; git -C $C log -1 --format='%h %s' > $NS/COMMIT; (cd $NS && md5sum gpu_rdma gpu_rdma_xl gpu_moe gpu_moe_xl gpu_sdma gpu_pp gpu_flow); echo "PROGRAMS NEW $NS"
else rm -rf $NS; cp -r $LP/hacc-gpu-stage-fair $NS; cp $NS/gpu_rdma_new $NS/gpu_rdma; echo "PROGRAMS OLD $NS"; fi; rm -rf $D
