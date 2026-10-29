#!/usr/bin/env bash
# 2026-10-28 06:30 (night, owner authorized debugging): Loom's both-way rate stays 10.7 GB/s per direction with window 32
# (e5_ptdma/20261028_0550_lstep; 10.8 already on 10-20 at window 16) while one way is 12.4: where is it set? Copy of
# run_bidir_session.sh (Loom part, image loom-switch-w32, 16 MiB, amy_only / both, 3 rounds) with the switch's per-packet
# stamps armed before and dumped after every point on both hosts (points: 0 data in = PTDMA burst over PCIe, 2 to the stack,
# 5 from the stack, 6-8 landing). -> e5_ptdma/<time>_loomdiag/ (stamps_<point>_<host>.txt). Prints LOOMDIAG DONE.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp     # bidir_rdma (as the 10-19 sessions)
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
PARTS=${PARTS:-loom rdma}
SIZES=${SIZES:-1048576 16777216 67108864}
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_loomdiag; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }

LOOM_HOG=${LOOM_HOG:-off (NO_HOG)}; hog_claim 120 amy rose || { echo "LOOMDIAG FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_remote|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "LOOMDIAG FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "LOOMDIAG FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_remote $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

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
PORT=36000
pt() {   # <log prefix> <server cmd> <client cmd> <pass regex>: server amy, client rose
    local L=$1
    on amy "$BENV show; cd $4 && sudo stdbuf -oL timeout 300 $N $2" > $L.server.log 2>&1 & local sp=$!
    sleep 4
    on rose "$BENV show; cd $4 && sudo stdbuf -oL timeout 290 $N $3" > $L.client.log 2>&1
    wait $sp
    grep -qE "$5" $L.server.log && grep -qE "$5" $L.client.log
}
# mode -> which side sends: amy_only (amy sends), rose_only, both
sends() { case $1 in amy_only) echo "1 0";; rose_only) echo "0 1";; both) echo "1 1";; esac; }

SW=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
LI=/home/harshanavkis/coyote-bitstreams/loom-switch-w32/hw/bitstreams/cyt_top.bit
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
echo "== $(date -u +%T) Loom image $LI"
setup $LI loom || { echo "LOOMDIAG FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
U="--engine ptdma --ptq $DEV --ptq-user"; s=16777216
for r in 1 2 3; do
    for m in $(rot $r amy_only both); do
        read -r as rs <<< "$(sends $m)"
        PORT=$((PORT + 10)); L=$OUT/loom_${m}_r$r
        for h in $ALL; do on $h "cd $SW && sudo ./stamps arm" > /dev/null 2>&1; done
        pt $L "./ce_remote --bidir-server $U --size $s --reps 11 --port $PORT $([ $as = 0 ] && echo --no-send)" \
              "./ce_remote --bidir-client 131.159.102.20 $U --size $s --reps 11 --port $PORT $([ $rs = 0 ] && echo --no-send)" \
              $CE 'BIDIR PASS' && ok=PASS || ok=FAIL
        for h in $ALL; do on $h "cd $SW && sudo ./stamps counts" > $L.counts_$h.txt 2>&1; on $h "cd $SW && sudo ./stamps dump /tmp/stamps_diag.txt > /dev/null && cat /tmp/stamps_diag.txt" > $L.stamps_$h.txt 2>&1; done
        echo "$(basename $L) $ok: into amy $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.server.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.client.log | tr '\n' ' ')"
    done
done
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back
echo "LOOMDIAG DONE $(date -u +%T) $OUT"
