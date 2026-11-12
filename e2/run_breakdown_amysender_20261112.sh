#!/usr/bin/env bash
# 2026-11-12 COPY of run_breakdown_20261028.sh with the roles swapped: client (sender, timed side) = amy, server = rose, for both the Loom and the RDMA block (rose stores take 370 ns since after 10-28, amy 40 ns = paper; e2/20261112_0047_storeswap). Nothing else changed.
# 2026-10-28 copy (Fig 8 rerun on loom-switch-icrc + perf_rdma-w32): identical except PORT=24000 (ports below 32768).
# Where the time of one 8 B message goes on the prototype (owner 2026-10-22: measure it on the hardware, perf_rdma vs Loom,
# for Fig 9). Same harness and environment as E2 (run_e124_session.sh): hosthog amy rose, bench_env on (restored on EXIT),
# every process pinned (numactl -C 32-35 -m 1), `bench_env.sh show` first in every log, client rose -> server amy.
# Loom block (U280_LOOM): uwin_pingpong --size 0 (the 8 B flag, CPU stores): one-way, the CPU's store time (stores +
#   sfence) and the round trip of an MMIO read of a switch CSR; REPS runs of 4100 rounds (100 warm).
# RDMA block (U280_RDMA, perf_rdma, one WRITE per message as E2's "one write"): per rep, rotated:
#   write  rdma_pingpong --size 0 --sq 32           one-way + the CPU's post time
#   cqe    rdma_pingpong --size 0 --sq 32 --cqe     post -> completion count (the peer's ACK in the shell)
#   read   rdma_pingpong --read                     8 B READ round trip
#   nstats of both cards after every point (log), a failed point -> fresh RDMA setup, up to 3 tries.
# Then back to the standard Loom image. Our own simulations on rose (AstraSim) are paused (SIGSTOP) for the session.
# 2026-10-25 copy (owner: everything on the new image pair, one flag protocol): images LOOM_IMG / RDMA_IMG (default
# loom-switch-stamp / perf_rdma-stamp-noila, as the collectives and Fig 9), binaries from the build_fid dirs, --flag-in-data
# on the 8 B write / cqe variants and uwin_pingpong (at 8 B the flag is the message either way), NO_HOG honoured, V80 none.
#   REPS (default 10); bash ~/loom-experiments/e2/run_breakdown_20261025.sh   (on clara, in tmux) -> e2/<time>_breakdown/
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
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_breakdown_amysender; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 120 amy rose || { echo "BREAKDOWN FAILED: hosthog"; exit 1; }; fi
SIMS=$(on rose "pgrep -u $(id -un) -f AstraSim_Analytical_Loom | tr '\n' ' '")
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "sudo pkill -KILL -f '^./(uwin_pingpong|rdma_pingpong) '"; done
    [ -n "$SIMS" ] && on rose "kill -CONT $SIMS" && echo "resumed rose sims: $SIMS"
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f /home/harshanavkis/loom-experiments/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "BREAKDOWN FAILED: interrupted"; exit 1' INT TERM
[ -n "$SIMS" ] && on rose "kill -STOP $SIMS" && echo "paused rose sims: $SIMS"
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "BREAKDOWN FAILED: bench_env on $h"; exit 1; }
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

# ---- Loom block ----
echo "== $(date -u +%T) Loom image"
setup $LOOM_IMG loom || { echo "BREAKDOWN FAILED: Loom setup"; exit 1; }
for r in $(seq 1 $REPS); do
    for att in 1 2; do
        PORT=$((PORT + 10)); L=$OUT/loom_stores_r$r$([ $att = 2 ] && echo _retry)
        pt $L rose $SW "./uwin_pingpong --server --port $PORT --size 0 --rounds 4100 $FID" \
           amy $SW "./uwin_pingpong --client 131.159.102.21 --port $PORT --size 0 --rounds 4100 $FID --out /tmp/bd_stores_$r.txt" 'PINGPONG PASS' 4
        ok=$?; on amy "cat /tmp/bd_stores_$r.txt" > $L.oneway_ns.txt 2>/dev/null
        say $L '^(one-way|post|csr read)' 'PINGPONG PASS'
        [ $ok = 0 ] && break
    done
done

# ---- RDMA block ----
echo "== $(date -u +%T) RDMA image"
setup $RDMA_IMG rdma || { echo "BREAKDOWN FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
bdr() {   # <variant> <rep>
    local v=$1 r=$2 args
    case $v in write) args="--size 0 --sq 32 $FID";; cqe) args="--size 0 --sq 32 --cqe $FID";; read) args="--read --size 0";; esac
    PORT=$((PORT + 10)); local L=$OUT/rdma_${v}_r$r$([ $ATT -gt 1 ] && echo _try$ATT)
    pt $L rose $T "./rdma_pingpong --server --port $PORT $args --rounds 4100" \
       amy $T "./rdma_pingpong --client 131.159.102.21 --port $PORT $args --rounds 4100 --out /tmp/bd_rdma_${v}_$r.txt" 'RDMA PINGPONG PASS' 4
    local ok=$?; on amy "cat /tmp/bd_rdma_${v}_$r.txt" > $L.samples_ns.txt 2>/dev/null
    nstats $L
    say $L '^(one-way|post|cqe|read)' 'RDMA PINGPONG PASS'; return $ok
}
for r in $(seq 1 $REPS); do
    for v in $(rot $r write cqe read); do
        ok=1
        for ATT in 1 2 3; do
            bdr $v $r && { ok=0; break; }
            setup $RDMA_IMG rdma_after_${v}_${r}_$ATT || { echo "BREAKDOWN FAILED: RDMA re-setup"; exit 1; }
        done
        [ $ok = 0 ] || echo "BREAKDOWN WARN: rdma $v r$r failed 3 times"
    done
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "BREAKDOWN WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "BREAKDOWN DONE $(date -Is) $OUT"
