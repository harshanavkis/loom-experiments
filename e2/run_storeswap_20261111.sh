#!/usr/bin/env bash
# 2026-11-11 (owner: "do option 2 when everything is free"): the rerun's Fig 8d breakdown (e2/20261111_2002_breakdown)
# measured Loom's store time (uwin_pingpong "post 0 B" = CPU stores + sfence, client side) 370 ns on rose vs 40 ns on 10-28.
# A/B: the breakdown script's Loom block (copy of run_breakdown_20261028.sh lines 17-95, same binary, image, env, pinning),
# but each rep runs BOTH directions on the same setup: rose client -> amy server (as the breakdown), then amy client ->
# rose server. Loom block only, no RDMA. -> e2/<time>_storeswap/loom_stores_{rose,amy}_r<r>.*
#   tmux new-session -d -s storeswap "LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-f6m/hw/bitstreams/cyt_top.bit bash /home/harshanavkis/loom-experiments/e2/run_storeswap_20261111.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_storeswap_20261111.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
SW=$C/examples/loom_switch/sw/build_fid
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
FID="--flag-in-data"
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
REPS=${REPS:-10}
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_storeswap; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 120 amy rose || { echo "STORESWAP FAILED: hosthog"; exit 1; }; fi
SIMS=$(on rose "pgrep -u $(id -un) -f AstraSim_Analytical_Loom | tr '\n' ' '")
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "sudo pkill -KILL -f '^./(uwin_pingpong|rdma_pingpong) '"; done
    [ -n "$SIMS" ] && on rose "kill -CONT $SIMS" && echo "resumed rose sims: $SIMS"
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f /home/harshanavkis/loom-experiments/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "STORESWAP FAILED: interrupted"; exit 1' INT TERM
[ -n "$SIMS" ] && on rose "kill -STOP $SIMS" && echo "paused rose sims: $SIMS"
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "STORESWAP FAILED: bench_env on $h"; exit 1; }
    on $h "ps -eo user,pid,pcpu,psr,comm --sort=-pcpu | head -8" | sed "s/^/top $h: /" >> $OUT/hosts_top.log
done
md5sum $SW/uwin_pingpong $T/rdma_pingpong $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80s untouched)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=24000
pt() {   # <log prefix> <server host> <dir> <server cmd> <client host> <dir> <client cmd> <pass regex> <client delay>
    local L=$1 hs=$2 ds=$3 cs=$4 hc=$5 dc=$6 cc=$7 pass=$8 dl=$9
    on $hs "$BENV show; cd $ds && sudo stdbuf -oL timeout 600 $N $cs" > $L.server.log 2>&1 & local sp=$!
    sleep $dl
    on $hc "$BENV show; cd $dc && sudo stdbuf -oL timeout 590 $N $cc" > $L.client.log 2>&1
    wait $sp
    grep -qE "$pass" $L.server.log && grep -qE "$pass" $L.client.log
}
say() { echo "$(basename $1): $(grep -hE "$2" $1.client.log | cut -c1-150 | tr '\n' '|') $(grep -hoE "$3|FAIL[^\n]*" $1.server.log $1.client.log | cut -c1-80 | tr '\n' ' ')"; }
nstats() { for h in $ALL; do echo "== $h"; on $h "sudo cat /sys/kernel/loom_sysfs_*/cyt_attr_nstats 2>/dev/null | grep -iE 'drop|retrans|rx pkgs|tx pkgs'"; done > $1.nstats.log 2>&1; }

# ---- Loom block, both directions per rep ----
echo "== $(date -u +%T) Loom image"
setup $LOOM_IMG loom || { echo "STORESWAP FAILED: Loom setup"; exit 1; }
declare -A IPOF=([amy]=131.159.102.20 [rose]=131.159.102.21)
for r in $(seq 1 $REPS); do
    for pair in "amy rose" "rose amy"; do set -- $pair; hs=$1; hc=$2
        for att in 1 2; do
            PORT=$((PORT + 10)); L=$OUT/loom_stores_${hc}_r$r$([ $att = 2 ] && echo _retry)
            pt $L $hs $SW "./uwin_pingpong --server --port $PORT --size 0 --rounds 4100 $FID" \
               $hc $SW "./uwin_pingpong --client ${IPOF[$hs]} --port $PORT --size 0 --rounds 4100 $FID --out /tmp/bd_stores_$r.txt" 'PINGPONG PASS' 4
            ok=$?; on $hc "cat /tmp/bd_stores_$r.txt" > $L.oneway_ns.txt 2>/dev/null
            say $L '^(one-way|post|csr read)' 'PINGPONG PASS'
            [ $ok = 0 ] && break
        done
    done
done
nstats $OUT/loom_end
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "STORESWAP WARN: setup back failed"
echo "STORESWAP DONE $(date -Is) $OUT"
