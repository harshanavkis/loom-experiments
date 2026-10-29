#!/usr/bin/env bash
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
OUT=$R/$(date -u +%Y%m%d_%H%M)_test_bidir; mkdir -p $OUT
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || exit 1; source $C/scripts/fpga/hosthog_loom.sh; hog_claim 20 amy rose || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"; PORT=23050
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for mode in both amy_only; do ss=1; cs=1; [ $mode = amy_only ] && cs=0; PORT=$((PORT+2)); L=$OUT/$mode
  a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --src-v80 1 --read-ahead 6 --wait 1 --ack 1"
  on amy "cd $T && sudo stdbuf -oL timeout 60 $N ./bidir_rdma --server $a --send $ss --peer-sends $cs --port $PORT" > $L.server.log 2>&1 & sp=$!; sleep 3
  on rose "cd $T && sudo stdbuf -oL timeout 50 $N ./bidir_rdma --client 131.159.102.20 $a --send $cs --peer-sends $ss --port $PORT" > $L.client.log 2>&1; wait $sp
  echo "== $mode"; grep -hE "^(ok|FAIL)|BIDIR|written" $L.server.log $L.client.log | cut -c1-200
done
echo "TEST_BIDIR: done"
