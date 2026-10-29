#!/usr/bin/env bash
# 2026-10-19 debug (owner: "stop and debug the wedge"): rdma_colln --host --acked wedges at 3 ranks from 256 KiB (ag), and
# Loom gets ~6 GB/s per sender at 3 ranks in ag/a2a but line rate in bc. Hypothesis: INCAST - in ag/a2a two senders hit one
# receiver's 100G switch port; packets are lost (switch or receiving U280), Coyote's RoCE Go-Back-N never recovers (RDMA wedge,
# 2026-09-16 signature: Retrans in the hundreds, PSN drops) while Loom's sender window limits the damage. Test: each card's
# cyt_attr_nstats (RX/TX, ROCE, PSN drop, Retrans) before and after each case. COUNTERS, NOT TIMING (no bench_env).
#   A1 Loom ce_colln 3 ranks bc 16 MiB (no incast)   A2 Loom ag 1 MiB, ag 16 MiB (incast)
#   B1 RDMA rdma_colln 3 ranks bc 1 MiB --acked (no incast)   B2 ag 1 MiB --acked (incast)   B3 2 ranks ag 1 MiB --acked
#   bash ~/loom-experiments/e5_ptdma/run_wedge_debug.sh      (on clara, in tmux)  -> e5_ptdma/<time>_wedge/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
HOSTS3=131.159.102.20,131.159.102.21,131.159.102.22; HOSTS2=131.159.102.20,131.159.102.21
ALL="amy rose clara"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_wedge; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 90 amy rose || { echo "WEDGE FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln|rdma_coll|rdma_colln) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    hog_release
}
trap cleanup EXIT
trap 'echo "WEDGE FAILED: interrupted"; exit 1' INT TERM
setup() {   # <u280 image> <tag>
    $C/scripts/fpga/setup_loom_hosts.sh $1 - $ALL > $OUT/setup_$2.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 3 ]
}
stats() {   # <tag>: one line per card
    local h
    for h in $ALL; do
        on $h "cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" > $OUT/nstats_$1_$h.txt 2>&1
        echo "  $1 $h: $(sed 's/\x1b\[[0-9;]*m//g' $OUT/nstats_$1_$h.txt | grep -E '^(RX|TX|ROCE RX|ROCE TX|PSN drop|Retrans) ' | sed 's/ pkgs//; s/ cnt//' | tr '\n' ' ')"
    done
}
PORT=33000
run() {   # <tag> <c> <s> <dir> <bin> <n> <args per rank...>: n ranks, rank r on host r of $ALL
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 n=$6; shift 6; local -a a=("$@"); local r=0 h sp=() hosts=$HOSTS3
    [ $n = 2 ] && hosts=$HOSTS2
    PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    for h in $ALL; do
        [ $r -ge $n ] && break
        on $h "cd $dir && sudo stdbuf -oL timeout 120 $N ./$bin --rank $r --ranks $n --hosts $hosts ${a[$r]} --coll $c --size $s --runs 4 --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); r=$((r + 1)); sleep 6
    done
    wait ${sp[@]}
    echo "$tag $c $s: $(grep -hoE 'COLLN PASS|COLLN FAIL|FAIL run [0-9]+' $L.r*.log | sort | uniq -c | tr -s ' ' | tr '\n' ';') $(grep -hE '^ +run 1:' $L.r0.log | head -1)"
}
UU="--engine ptdma --ptq $DEV --ptq-user --acked"; UI="--engine ptdma --ptq $DEV --acked"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
eng() { [ $1 = clara ] && echo "$UI" || echo "$UU"; }
pair() {   # <tag> <server host> <client host> <c> <s>: ce_coll 2 ranks (server = rank 0 = bc's sender)
    local tag=$1 hs=$2 hc=$3 c=$4 s=$5; PORT=$((PORT + 10)); local L=$OUT/${tag}_${hs}_${hc}_${c}_$s
    on $hs "cd $CE && sudo stdbuf -oL timeout 120 $N ./ce_coll --server $(eng $hs) --coll $c --size $s --runs 4 --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on $hc "cd $CE && sudo stdbuf -oL timeout 110 $N ./ce_coll --client ${IP[$hs]} $(eng $hc) --coll $c --size $s --runs 4 --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $hs-$hc $c $s: $(grep -hE '^(server|client) [a-z_]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'COLL PASS|FAIL[^\n]*' $L.r0.log $L.r1.log | tr '\n' ' ')"
}

echo "== $(date -u +%T) A: Loom image"
setup $U280_LOOM loom || { echo "WEDGE FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
stats P0
# P1: both directions at once, per pair (2 ranks; amy-rose ran 10.7 GB/s each way in the 17:22 session)
# 2026-10-19 20:25: amy-rose pair dropped (both hosts reset at 20:01 in it; owner: debug without it)
pair P1 amy clara ag 16777216; pair P1 rose clara ag 16777216; stats P1
# P2: one way into and out of clara
pair P2 amy clara bc 16777216; pair P2 clara amy bc 16777216; stats P2
stats A0
run A1 bc 16777216 $CE ce_colln 3 "$UU" "$UU" "$UI"; stats A1
run A2 ag 1048576 $CE ce_colln 3 "$UU" "$UU" "$UI"; stats A2a
run A2 ag 16777216 $CE ce_colln 3 "$UU" "$UU" "$UI"; stats A2b
ptq release; PTQ=0

echo "== $(date -u +%T) B: RDMA image"
setup $U280_RDMA rdma1 || { echo "WEDGE FAILED: RDMA setup"; exit 1; }
stats B0
run B1 bc 1048576 $T rdma_colln 3 "--host --acked" "--host --acked" "--host --acked"; stats B1
run B2 ag 1048576 $T rdma_colln 3 "--host --acked" "--host --acked" "--host --acked"; stats B2
setup $U280_RDMA rdma2 || { echo "WEDGE FAILED: RDMA setup 2"; exit 1; }
stats B3pre
run B3 ag 1048576 $T rdma_colln 2 "--host --acked" "--host --acked"; stats B3

echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "WEDGE WARN: setup back failed"
echo "WEDGE DONE $(date -Is) $OUT"
