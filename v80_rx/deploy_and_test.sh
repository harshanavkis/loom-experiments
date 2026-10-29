#!/usr/bin/env bash
# One round of the V80 receive-path loop: stage a finished V80 build, program ROSE's
# V80 with it (clara untouched: this session runs there), then measure with the
# uwin_hbm counters: host window check, --self, and G6 (clara V80 -> rose V80).
#   deploy_and_test.sh <build_name> <tag>
set -u
BUILD=$1; TAG=$2
# the editor's forwarded agent dies overnight; this one works (failed logins get clara blocked by rose)
ssh -o BatchMode=yes -o ConnectTimeout=8 rose.dos.cit.tum.de true 2>/dev/null || export SSH_AUTH_SOCK=$HOME/.ssh/agent/s.FBoB1Hseo3.sshd.dEF05uYZLX
ssh -o BatchMode=yes -o ConnectTimeout=8 rose.dos.cit.tum.de true || { echo "SSH TO ROSE FAILED"; exit 1; }
tmux has-session -t bit_$BUILD 2>/dev/null && { echo "build session bit_$BUILD still running"; exit 1; }
C=/scratch/harshanavkis/loom-proj/Coyote
HW=$C/examples/loom_ce/hw/$BUILD
OUT=~/loom-experiments/v80_rx/$TAG; mkdir -p $OUT
BD=$C/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
R=rose.dos.cit.tum.de

# 1. provenance: built from HEAD's RTL?
SRC=$(awk '/^commit:/ {print $2}' $HW/BUILD_INFO.txt)
echo "build $BUILD from $SRC; HEAD $(git -C $C rev-parse HEAD)"
git -C $C diff --stat $SRC HEAD -- hw examples/loom_ce/hw cmake
grep -E "dirty|^  " $HW/BUILD_INFO.txt
grep -E "WNS|Timing constraints are not met|ERROR" $HW/bitgen.log | tail -3
# 2. stage + copy to rose
mkdir -p ~/coyote-bitstreams/loom-ce-$TAG
cp $HW/bitstreams/cyt_top.pdi $HW/BUILD_INFO.txt ~/coyote-bitstreams/loom-ce-$TAG/
md5sum ~/coyote-bitstreams/loom-ce-$TAG/cyt_top.pdi
ssh $R "mkdir -p ~/coyote-bitstreams/loom-ce-$TAG" && scp -q ~/coyote-bitstreams/loom-ce-$TAG/* $R:coyote-bitstreams/loom-ce-$TAG/
rsync -a $BD/ $R:$BD/
# 3. program rose's V80
ssh $R "cd $C && scripts/fpga/program_v80.sh ~/coyote-bitstreams/loom-ce-$TAG/cyt_top.pdi" 2>&1 | tee $OUT/program.log
grep -q "driver up" $OUT/program.log || { echo "PROGRAMMING FAILED"; exit 1; }
# 4. tests on rose (V80 node 0)
ssh $R "cd $BD && sudo timeout 60 $NUMA -N 0 -m 0 ./v80_bisect cpu 1048576" > $OUT/bisect.log 2>&1; tail -3 $OUT/bisect.log
ssh $R "cd $BD && sudo timeout 120 $NUMA -N 0 -m 0 ./ce_local --self 16777216 5" > $OUT/self_16M.log 2>&1
ssh $R "cd $BD && sudo timeout 120 $NUMA -N 0 -m 0 ./ce_local --self 1048576 3" > $OUT/self_1M.log 2>&1
grep -hE "^(ok|FAIL)|V80 window|SELF" $OUT/self_16M.log $OUT/self_1M.log
# 5. G6: clara V80 -> rose V80 (fresh port per run)
P=$((19300 + RANDOM % 300 * 2))
ssh $R "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --land-v80 --port $P" > $OUT/g6_server.log 2>&1 &
spid=$!; sleep 3
(cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps 8 --port $P) > $OUT/g6_client.log 2>&1
wait $spid
grep -hE "^(ok|FAIL)|V80 window|loom_rx over|G4 (PASS|FAIL)" $OUT/g6_server.log
uptime; ssh $R uptime
