#!/usr/bin/env bash
# 2026-10-25 night (owner: "loom has to be at least equal"): why Loom's 3-rank broadcast (bc 1 KiB 12.29 vs RDMA 10.98 us)
# and its 3-rank lead trail the 2-rank numbers. Candidates: clara (no IOMMU) submits every PTDMA copy by ioctl, its bc ack
# included; and ce_colln --acked waits for the engine after EVERY push, while RDMA (--acked-step) waits once per step.
# Loom image loom-switch-stamp, flag in the data's last 8 B, ce_colln from build_ackstep (c9c0adfd, adds --acked-step;
# the paper's runs used build/ce_colln 9edf8836, same code otherwise). Controlled env as run_coll3.sh (bench_env on all
# three, numactl -C 32-35 -m 1, --runs 11 = 1 warm-up + 10 timed), Loom as one block on one setup and one ptq claim.
#   A  ptq_bench host -> host: amy ioctl / user mode alternating (3 rounds each), clara ioctl (2 rounds)
#   B  3 ranks, COLLS x SIZES, ROUNDS rounds, variants interleaved per point (order rotated per point):
#      cur        amy, rose user mode, clara ioctl, --acked (the paper's runs, 20261025_1451_coll3)
#      ioctl      all three by ioctl, --acked
#      step       as cur with --acked-step (engine waited once per step, as rdma_colln --acked-step)
#      bc only:   ackst (cur + --ack-store: a leaf's ack = 8 B CPU store), stepackst (step + --ack-store),
#                 rootclara (cur with clara as rank 0: rank order clara, amy, rose)
# Cards end on the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_bc3_20261025.sh   (on clara, in tmux) -> e5_ptdma/<time>_bc3/, prints BC3 DONE
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build_ackstep
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
COLLS=${COLLS:-bc ag a2a}; SIZES=${SIZES:-1024 4096 16384 65536}; ROUNDS=${ROUNDS:-2}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_bc3; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
ALL="amy rose clara"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-90} amy rose || { echo "BC3 FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln) '; pkill -KILL -x ptq_bench" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "BC3 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "BC3 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $PQ/ptdma_q.ko.k7.2.6 $PQ/ptdma_q.ko.k7.2.2 $PQ/ptq_bench $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: all three SETUP OK (V80 none)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 3 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=33000
trio() {   # <tag> <c> <s> <rank order "h0 h1 h2"> <args rank 0> <args rank 1> <args rank 2>
    local tag=$1 c=$2 s=$3 r h hosts="" sp=(); local -a ord=($4) a=("$5" "$6" "$7"); PORT=$((PORT + 10))
    for h in ${ord[@]}; do hosts+="${hosts:+,}${IP[$h]}"; done
    local L=$OUT/${tag}_${c}_$s
    for r in 0 1 2; do h=${ord[$r]}
        on $h "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_colln --rank $r --ranks 3 --hosts $hosts ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = 2 ] || sleep 4
    done
    wait ${sp[@]}
    echo "$tag $c $s [${ord[*]}]: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log $L.r2.log | sed 's/ (us per collective, 10 runs, median \[min max\])//' | tr '\n' ' ') $(grep -hoE 'COLLN PASS|FAIL[^\n]*|TIMEOUT[^\n]*' $L.r0.log $L.r1.log $L.r2.log | tr '\n' ' ')"
    grep -q 'COLLN PASS' $L.r0.log && grep -q 'COLLN PASS' $L.r1.log && grep -q 'COLLN PASS' $L.r2.log
}

echo "== $(date -u +%T) Loom image on amy, rose, clara ($LOOM_IMG)"
setup $LOOM_IMG loom || { echo "BC3 FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1

echo "== $(date -u +%T) A: ptq_bench host -> host (submit and one copy, p50/p99)"
PB="$PQ/ptq_bench --dev $DEV --sizes 64,1024,4096,16384,65536 --iters 2000"
for i in 1 2 3; do
    for m in ioctl user; do
        on amy "timeout 300 $N $PB $([ $m = user ] && echo --user)" > $OUT/ptq_bench_amy_${m}_$i.log 2>&1
        echo "amy $m round $i:"; grep -E '^size' $OUT/ptq_bench_amy_${m}_$i.log | awk '{print "   ", $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13}'
    done
done
for i in 1 2; do
    on clara "timeout 300 $N $PB" > $OUT/ptq_bench_clara_ioctl_$i.log 2>&1
    echo "clara ioctl round $i:"; grep -E '^size' $OUT/ptq_bench_clara_ioctl_$i.log | awk '{print "   ", $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13}'
done
grep -L "PTQ PASS" $OUT/ptq_bench_*.log | sed 's/^/WARN no PTQ PASS: /'

echo "== $(date -u +%T) B: 3 ranks, $COLLS x $SIZES, $ROUNDS rounds"
UU="--engine ptdma --ptq $DEV --ptq-user"; UI="--engine ptdma --ptq $DEV"; F="--flag-in-data"
declare -A VO=([cur]="amy rose clara" [ioctl]="amy rose clara" [step]="amy rose clara" [ackst]="amy rose clara" [stepackst]="amy rose clara" [rootclara]="clara amy rose")
declare -A V0=([cur]="$UU --acked" [ioctl]="$UI --acked" [step]="$UU --acked-step" [ackst]="$UU --acked --ack-store" [stepackst]="$UU --acked-step --ack-store" [rootclara]="$UI --acked")
declare -A V1=([cur]="$UU --acked" [ioctl]="$UI --acked" [step]="$UU --acked-step" [ackst]="$UU --acked --ack-store" [stepackst]="$UU --acked-step --ack-store" [rootclara]="$UU --acked")
declare -A V2=([cur]="$UI --acked" [ioctl]="$UI --acked" [step]="$UI --acked-step" [ackst]="$UI --acked --ack-store" [stepackst]="$UI --acked-step --ack-store" [rootclara]="$UU --acked")
n=0; fails=0
for rd in $(seq 1 $ROUNDS); do
    for c in $COLLS; do for s in $SIZES; do
        vs="cur ioctl step"; [ $c = bc ] && vs="$vs ackst stepackst rootclara"
        for v in $(rot $n $vs); do
            trio ${v}_rd$rd $c $s "${VO[$v]}" "${V0[$v]} $F" "${V1[$v]} $F" "${V2[$v]} $F" \
              || trio ${v}_rd${rd}_retry $c $s "${VO[$v]}" "${V0[$v]} $F" "${V1[$v]} $F" "${V2[$v]} $F" || fails=$((fails + 1))
        done
        n=$((n + 1))
    done; done
done
echo "== $(date -u +%T) B done, $fails points failed twice"
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "BC3 WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | tail -4" | sed "s/^/kernel $h: /"; done
echo "BC3 DONE $(date -Is) $OUT"
