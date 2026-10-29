#!/usr/bin/env bash
# 2026-10-19: retry the failed / bogus E5 RDMA points of a session dir (arg 1): up to 3 attempts each, a fresh RDMA setup
# before every attempt (a failure wedges the RoCE stack). A failed attempt's logs are kept as *.fail<k>.log; the passing
# attempt's logs take the point's normal name.
D=$1; C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
pick() { local s; for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 180 amy rose || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { local try; for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA - amy rose > $D/setup_retry_$1.log 2>&1
    [ "$(grep -c '^SETUP OK' $D/setup_retry_$1.log)" = 2 ] && return 0; done; return 1; }
ok() { grep -q 'RDMA COLL PASS' $1.r0.log 2>/dev/null && grep -q 'RDMA COLL PASS' $1.r1.log 2>/dev/null; }
PORT=25100; need_setup=${FIRST_SETUP:-1}
for c in ag a2a rs ar_ring ar_direct bc; do for s in ${SIZES:-4096 65536 1048576 16777216}; do for ra in 0 6; do
    L=$D/e5_rdma_${c}_${s}_ra$ra; ok $L && continue
    for k in 1 2 3; do
        [ -f $L.r0.log ] && for r in r0 r1; do mv $L.$r.log $L.$r.fail$(ls $L.$r.fail*.log 2>/dev/null | wc -l | awk '{print $1+1}').log 2>/dev/null; done
        if [ $need_setup = 1 ]; then setup ${c}_${s}_ra${ra}_$k || { echo "RETRY: setup failed"; exit 1; }; fi
        PORT=$((PORT + 2))
        on amy "cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_coll --server --coll $c --size $s --runs 6 --read-ahead $ra --port $PORT" > $L.r0.log 2>&1 & sp=$!
        sleep 4
        on rose "cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_coll --client 131.159.102.20 --coll $c --size $s --runs 6 --read-ahead $ra --port $PORT" > $L.r1.log 2>&1
        wait $sp
        if ok $L; then need_setup=0; echo "retry $c $s ra$ra attempt $k: PASS $(grep -hE '^server [a-z_0-9]+ [0-9]+ B' $L.r0.log | sed 's/(us per collective, //')"; break; fi
        need_setup=1; echo "retry $c $s ra$ra attempt $k: FAIL $(grep -hE 'FAIL run' $L.r0.log $L.r1.log | cut -c1-110 | tr '\n' ' ')"
    done
done; done; done
[ $need_setup = 1 ] && setup end
echo "RETRY E5: done $(date -Is)"
