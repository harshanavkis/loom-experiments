#!/usr/bin/env bash
# RDMA image check after a perf_rdma rebuild (2026-10-22 night: perf_rdma-stamp = stamps in the vFPGA + the rdma_flow per-QP
# window fix, Coyote b1ef018d). regress.sh is Loom's; this is the RDMA baseline's: the OLD image (U280_RDMA, perf_rdma-qdma)
# and the NEW one (NEW_IMG), each on one fresh setup + one-way warm-up, the same points, nstats after every point:
#   E2  rdma_pingpong --sq 32, 0 B / 1 KiB / 64 KiB, 4100 rounds (one-way p50)
#   E1  land_server --ack / landing_client --plain 1 --contig 0 --wait 1 --ack 1: 64 MiB in 4 KiB writes, 16 MiB in one
#   E5  rdma_coll (2 ranks, E5's binary) --host --acked: ag 64 KiB, ag 16 MiB
#   NEW only: stamps counts on both cards after a ping-pong (every point counts)
# Controlled environment as every session script (hosthog, bench_env, cores 32-35). The U280s end on the standard Loom image.
#   NEW_IMG=...; bash ~/loom-experiments/e5_ptdma/run_rdma_smoke_20261022.sh   (on clara, in tmux) -> e5_ptdma/<time>_rsmoke/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
SW=$C/examples/loom_switch/sw/build
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
TL=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
NEW_IMG=${NEW_IMG:-/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp/hw/bitstreams/cyt_top.bit}
RC=rdma_coll.pre_window_20261020
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rsmoke; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
[ -f $NEW_IMG ] || { echo "RSMOKE FAILED: no $NEW_IMG"; exit 1; }

hog_claim 90 amy rose || { echo "RSMOKE FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_pingpong|rdma_coll[^ ]*|land_server|landing_client|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RSMOKE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $T/rdma_pingpong $T/$RC $T/landing_client $TL/land_server $T/bidir_rdma $SW/stamps $U280_RDMA $NEW_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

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
PORT=38000
pt() {   # <log prefix> <server dir> <server cmd> <client dir> <client cmd> <pass regex>
    local L=$1 ds=$2 cs=$3 dc=$4 cc=$5 pass=$6; PORT=$((PORT + 10))
    on amy "$BENV show; cd $ds && sudo stdbuf -oL timeout 600 $N $cs --port $PORT" > $L.server.log 2>&1 & local sp=$!
    sleep 4
    on rose "$BENV show; cd $dc && sudo stdbuf -oL timeout 590 $N $cc --port $PORT" > $L.client.log 2>&1
    wait $sp
    grep -qE "$pass" $L.server.log && grep -qE "$pass" $L.client.log
}
warm() {
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d
        pt $OUT/warm_$1$2 $T "./bidir_rdma --server $a --send $1 --peer-sends $2" $T "./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1" '.' >/dev/null
    done
}
block() {   # <tag> <image>
    local tag=$1 L s
    echo "== $(date -u +%T) $tag: $(md5sum < $2 | cut -c1-8)"
    setup $2 $tag || { echo "RSMOKE FAILED: setup $tag"; return 1; }
    warm; nst ${tag}_warm >/dev/null || echo "$tag: the warm-up saw a loss"
    for s in 0 1024 65536; do
        L=$OUT/${tag}_e2_$s
        [ $tag = new ] && [ $s = 65536 ] && for h in $ALL; do on $h "cd $SW && sudo ./stamps arm" >/dev/null; done   # counts below = this point
        pt $L $T "./rdma_pingpong --server --size $s --sq 32 --rounds 4100" $T "./rdma_pingpong --client 131.159.102.20 --size $s --sq 32 --rounds 4100" 'RDMA PINGPONG PASS' \
          || echo "$tag E2 $s FAILED"
        nst ${tag}_e2_$s
        echo "$tag E2 $s: $(grep -hE '^one-way' $L.client.log | cut -c1-120)"
    done
    if [ $tag = new ]; then for h in $ALL; do echo "$tag stamps $h (after E2 64 KiB): $(on $h "cd $SW && sudo ./stamps counts" | tr '\n' ' ')"; done; fi
    for sm in "67108864 4096" "16777216 16777216"; do set -- $sm
        L=$OUT/${tag}_e1_$1_$2
        pt $L $TL "./land_server --size $1 --msg $2 --reps 11 --ack" $T "./landing_client 131.159.102.20 --size $1 --msg $2 --reps 11 --gap-ms 50 --plain 1 --contig 0 --wait 1 --ack 1" 'LAND SERVER PASS|LANDING CLIENT DONE' \
          || echo "$tag E1 $1/$2 FAILED"
        nst ${tag}_e1_$1_$2
        echo "$tag E1 $1/$2: $(grep -hiE 'landed|GB/s' $L.server.log | tail -2 | cut -c1-120 | tr '\n' '|')"
    done
    for s in 65536 16777216; do
        L=$OUT/${tag}_e5_ag_$s
        pt $L $T "./$RC --server --host --acked --coll ag --size $s --runs 11" $T "./$RC --client 131.159.102.20 --host --acked --coll ag --size $s --runs 11" 'RDMA COLL PASS' \
          || echo "$tag E5 ag $s FAILED"
        nst ${tag}_e5_$s
        echo "$tag E5 ag $s: $(grep -hE 'median' $L.client.log | cut -c1-120)"
    done
}
block old $U280_RDMA
block new $NEW_IMG
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RSMOKE WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "RSMOKE DONE $(date -Is) $OUT"
