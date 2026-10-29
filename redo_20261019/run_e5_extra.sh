#!/usr/bin/env bash
# 2026-10-19 (owner go): E5 at the extra sizes 1 KiB, 16 KiB, 256 KiB, 4 MiB per rank (ACCL+-style curves, 8 sizes 1K..16M).
#   1. Loom (standard images, now): ce_coll, all 6 collectives, into 20261019_0914_loom_session (e5_loom_*)
#   2. RDMA image: rdma_coll ra 0 and 6, via retry_e5_rdma.sh (3 attempts, fresh setup after a failure), into
#      20261019_0839_rdma_session (e5_rdma_*)
#   3. the standard images back
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; LD=$R/20261019_0914_loom_session; RD=$R/20261019_0839_rdma_session; SIZES="1024 16384 262144 4194304"
pick() { local s; for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"; PORT=28100
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { local try; for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $R/setup_extra_$2.log 2>&1
    [ "$(grep -c '^SETUP OK' $R/setup_extra_$2.log)" = 2 ] && { grep '^SETUP' $R/setup_extra_$2.log; return 0; }; done; return 1; }
( source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 amy rose || exit 1
  echo "=== Loom extra sizes $(date +%T)"
  for c in ag a2a rs ar_ring ar_direct bc; do for s in $SIZES; do
    PORT=$((PORT + 2)); L=$LD/e5_loom_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_coll --server --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_coll --client 131.159.102.20 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "e5 loom $c $s: $(grep -hE '^server [a-z_0-9]+ [0-9]+ B' $L.r0.log | sed -E 's/.*\): //') $(grep -hoE 'COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
  done; done )
echo "=== RDMA extra sizes $(date +%T)"
SIZES="$SIZES" FIRST_SETUP=1 bash $R/retry_e5_rdma.sh $RD
echo "=== standard images back $(date +%T)"
( source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 amy rose || exit 1; setup $U280_LOOM std || echo "EXTRA: standard setup failed"
  for h in amy rose; do echo "$h: $(on $h "sudo dmesg | grep -ciE 'pfault_handler|Oops|BUG:|NULL pointer'") fault lines"; done )
echo "E5 EXTRA: done $(date -Is)"
