#!/usr/bin/env bash
# Software ACK window for the RDMA baseline (owner 2026-10-20: "try the software window first"): rdma_coll --chunk B --sq N
# splits each WRITE into WRs of <= B bytes with at most N unacknowledged (window N x B), like Loom's transmit pacer (W = 16
# packets x 4 KiB = 64 KiB). Hypothesis: RDMA's 16 MiB all-gather runs at 8.5 GB/s because the unpaced sender overruns the
# receiving U280 -> drops -> go-back-N (loss chain of 2026-09-13; late completions + wedge in 20261020_1658_rvb).
#   A0  ag 16 MiB --host --acked                          (control: one WR per step, as Fig 10)
#   W2  ag 16 MiB --host --acked --chunk 65536 --sq 2     (128 KiB in flight)
#   W4  ... --sq 4 (256 KiB)        W8  ... --sq 8 (512 KiB)
# 2 rounds, order rotated, windows first (A0 is the variant that may misbehave). ONE RDMA setup; a failed point stops the
# session. hosthog + bench_env + huge pages 768000; back to the Loom image only if nothing failed.
#   tmux new-session -d -s rwin "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_window_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_window.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rwin; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 45 amy rose || { echo "RWIN FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RWIN FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RWIN FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do   # huge pages: the boot value (owner 2026-10-20 authorised setting it)
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages")
    echo "hugepages $h: $r" | tee -a $OUT/state.log
    [ "$r" = 768000 ] || { echo "RWIN FAILED: huge pages on $h: $r"; exit 1; }
done
for h in $ALL; do on $h "echo \$(hostname): users \$(who | awk '{print \$1}' | sort -u | tr '\n' ' '); top CPU \$(ps -eo user,pcpu,comm --sort=-pcpu | sed -n 2,4p | tr -s ' ' | tr '\n' ';')" | tee -a $OUT/state.log; done
md5sum $T/rdma_coll $T/bidir_rdma $U280_RDMA $BENV | tee $OUT/binaries.md5
setup() {   # ONE attempt
    $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
PORT=39000
pt() {   # <tag> <server args> <client args> <pass regex> <client delay>
    PORT=$((PORT + 10)); local L=$OUT/$1
    on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N $2 --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $5
    on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N $3 --port $PORT" > $L.r1.log 2>&1
    wait $sp
    grep -qE "$4" $L.r0.log && grep -qE "$4" $L.r1.log && ! grep -qE '^FAIL|BIDIR FAIL' $L.r0.log $L.r1.log
}
summ() {   # <tag>
    local L=$OUT/$1
    case $1 in
    B*) echo "$1: into amy $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r0.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r1.log | tr '\n' ' ')";;
    *)  echo "$1: $(grep -hE '(server|client) ag [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ')";;
    esac
}
echo "== $(date -u +%T) RDMA image"
setup $U280_RDMA rdma || { echo "RWIN FAILED: RDMA setup"; exit 1; }
FAILED=0
CL="--coll ag --size $S --host --acked --runs 11"
declare -A W=([A0]="" [W2]="--chunk 65536 --sq 2" [W4]="--chunk 65536 --sq 4" [W8]="--chunk 65536 --sq 8")
for round in 1 2; do
    case $round in 1) ord="W2 W4 W8 A0";; 2) ord="W8 W4 W2 A0";; esac
    for v in $ord; do
        pt ${v}_r$round "./rdma_coll --server $CL ${W[$v]}" "./rdma_coll --client 131.159.102.20 $CL ${W[$v]}" 'RDMA COLL PASS' 20
        rc=$?; summ ${v}_r$round
        [ $rc = 0 ] || { FAILED=1; echo "RWIN FAILED: ${v}_r$round failed (no re-setup: stopping)"; exit 1; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RWIN WARN: setup back failed"
echo "RWIN DONE $(date -Is) $OUT"
