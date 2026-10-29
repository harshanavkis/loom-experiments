#!/usr/bin/env bash
# --stage smoke (2026-10-24, owner: the RDMA baselines must do the staging copy real stacks do): functional check of the
# new RDMA builds before the measured sessions, on ONE fresh setup of RDMA_IMG (default the standard perf_rdma-qdma) on
# amy/rose + one-way warm-up, nstats after every point. Every point checks its data (PASS = right words/results):
#   E2  rdma_pingpong --sq 32: 0 B registered / staged, 4 KiB staged (one WRITE), 4 KiB --chunk 64 staged
#   E5  rdma_coll_e5 --host --acked (the new E5 binary): ag 64 KiB default vs the OLD binary (rdma_coll.pre_window_20261020)
#       vs --stage; --stage ag/a2a/rs/ar_ring 1 MiB, ag/ar_ring 16 MiB (32 pieces + flag > sq 32), bc 1 MiB
#       rdma_coll (current, --chunk) --stage --chunk 65536 ar_ring 1 MiB
#       rdma_colln --ranks 2 --host --acked --stage ag 1 MiB, a2a 1 MiB, ar_ring 4 MiB
#       last: rdma_coll_e5 --host --stage ag 1 MiB WITHOUT --acked (the send-buffer reuse wait)
# Controlled environment as every session script. The U280s end on the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_stage_smoke_20261024.sh   (on clara, in tmux) -> e5_ptdma/<time>_ssmoke/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RDMA_IMG=${RDMA_IMG:-$U280_RDMA}
ALL="amy rose"
HOSTS2=131.159.102.20,131.159.102.21
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_ssmoke; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

hog_claim 60 amy rose || { echo "SSMOKE FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_pingpong|rdma_coll[^ ]*|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "SSMOKE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $T/rdma_pingpong $T/rdma_coll_e5 $T/rdma_coll.pre_window_20261020 $T/rdma_coll $T/rdma_colln $T/bidir_rdma $RDMA_IMG $BENV | tee $OUT/binaries.md5

setup() {   # <u280 image> <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
nst() {   # <tag>: returns 1 on any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" >> $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "LOSS at $1 on $h: $out"; }
    done
    return $bad
}
PORT=39000
pt() {   # <tag> <server cmd> <client cmd> <pass regex> [delay]: two-host point, nstats after it
    local L=$OUT/$1 cs=$2 cc=$3 pass=$4 dl=${5:-4}; PORT=$((PORT + 10))
    on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N $cs --port $PORT" > $L.server.log 2>&1 & local sp=$!
    sleep $dl
    on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N $cc --port $PORT" > $L.client.log 2>&1
    wait $sp
    local ok=0; grep -qE "$pass" $L.server.log && grep -qE "$pass" $L.client.log || ok=1
    nst $1 || ok=1
    echo "$1: $([ $ok = 0 ] && echo PASS || echo FAIL) | $(grep -hE '^(one-way|post) |median|words wrong|STAGED|staged:|FAIL' $L.server.log $L.client.log | cut -c1-140 | tr '\n' '|')"
    return $ok
}
warm() {
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d
        pt warm_$1$2 "./bidir_rdma --server $a --send $1 --peer-sends $2" "./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1" '.' >/dev/null
    done
}
echo "== $(date -u +%T) RDMA image $(md5sum < $RDMA_IMG | cut -c1-8)"
setup $RDMA_IMG rdma || { echo "SSMOKE FAILED: setup"; exit 1; }
warm; nst warm >/dev/null || echo "the warm-up saw a loss"
F=0
pp() { pt $1 "./rdma_pingpong --server $2 --rounds 4100" "./rdma_pingpong --client 131.159.102.20 $2 --rounds 4100" 'RDMA PINGPONG PASS' || F=$((F + 1)); }
pp e2_0_reg "--size 0 --sq 32"
pp e2_0_stage "--size 0 --sq 32 --stage"
pp e2_4096_stage "--size 4096 --sq 32 --stage"
pp e2_4096_chunk64_stage "--size 4096 --chunk 64 --sq 32 --stage"
cl() { pt $1 "./$2 --server $3 --coll $4 --size $5 --runs 5" "./$2 --client 131.159.102.20 $3 --coll $4 --size $5 --runs 5" 'RDMA COLL PASS' 20 || F=$((F + 1)); }
cl e5_old_ag_65536 rdma_coll.pre_window_20261020 "--host --acked" ag 65536
cl e5_new_ag_65536 rdma_coll_e5 "--host --acked" ag 65536
cl e5_stage_ag_65536 rdma_coll_e5 "--host --acked --stage" ag 65536
for c in ag a2a rs ar_ring bc; do cl e5_stage_${c}_1048576 rdma_coll_e5 "--host --acked --stage" $c 1048576; done
for c in ag ar_ring; do cl e5_stage_${c}_16777216 rdma_coll_e5 "--host --acked --stage" $c 16777216; done
cl coll_stage_chunk_ar_ring_1048576 rdma_coll "--host --acked --stage --chunk 65536" ar_ring 1048576
cn() {   # <tag> <coll> <size>: rdma_colln, 2 ranks
    PORT=$((PORT + 10)); local L=$OUT/$1 r h sp=() ok=0
    r=0; for h in $ALL; do
        on $h "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_colln --rank $r --ranks 2 --hosts $HOSTS2 --host --acked --stage --coll $2 --size $3 --runs 5 --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); r=$((r + 1)); sleep 6
    done
    wait ${sp[@]}
    grep -q 'RDMA COLLN PASS' $L.r0.log && grep -q 'RDMA COLLN PASS' $L.r1.log || ok=1
    nst $1 || ok=1
    echo "$1: $([ $ok = 0 ] && echo PASS || echo FAIL) | $(grep -hE 'median|words wrong|FAIL' $L.r0.log $L.r1.log | cut -c1-140 | tr '\n' '|')"
    [ $ok = 0 ] || F=$((F + 1))
}
cn colln_stage_ag_1048576 ag 1048576
cn colln_stage_a2a_1048576 a2a 1048576
cn colln_stage_ar_ring_4194304 ar_ring 4194304
cl e5_stage_noack_ag_1048576 rdma_coll_e5 "--host --stage" ag 1048576
echo "== $(date -u +%T) $F failed point(s); back to the Loom image"; setup $U280_LOOM back || echo "SSMOKE WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-1h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "SSMOKE DONE $(date -Is) $OUT failed=$F"
