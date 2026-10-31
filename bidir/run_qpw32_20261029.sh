#!/usr/bin/env bash
# run_qpw32_20261029.sh (copy, 2026-10-29, owner: "the cheap discriminator of 2 hosts with multiple QPs"): the night run
# 20261028_0259_qpcurve froze once (2 QPs both ways, amy STRM down) on perf_rdma-w32 = the 3-rank freeze signature with two
# hosts. Here: perf_rdma-w32 only, BOTH directions only, N = 1 (control) .. 4 QPs rotated per round, ROUNDS (8), REPMUL x the
# night's data per point (8: 512 MiB per direction; startup dominates the point time), stamps armed before every point
# and, on a failure, the stamp counts + dump and the FULL nstats of both cards before the fresh setup. RDMA only, two ranks.
#   tmux new-session -d -s qpw32 "bash /home/harshanavkis/loom-experiments/bidir/run_qpw32_20261029.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_qpw32_20261029.log"
# 2026-10-27 evening (sender's rate to its last completion, 4ce0a9f0 -> 77ed15cc after the receiver-side rate proved wrong; owner: "maybe the problem is the loom/rdma rtl ... the bidirectional bandwidth reduces from 1 -> 2 -> 3
# QPs"): the rate vs the number of QPs between amy and rose only, RDMA (perf_rdma-stamp-noila), rdma_mqp build_red (4ce0a9f0:
# + the receiver's incoming rate, start .. every QP's last flag) --qps N --size 1 MiB --reps 64/N --sq 32 --cmd-guard 16
# --flag-in-data, N = 1..4, both directions at once (send 1 peer-sends 1) and one way (amy -> rose); 5 rounds, the points
# rotated per round; nstats after every point, a fresh setup + redo on loss. Copy of run_bidir2way_20261027.sh's setup:
# (its header follows) RDMA WRITEs between amy and
# rose, image perf_rdma-stamp-noila (the Fig 9 RDMA image), bidir_rdma (build_fid) --size 16777216 --msg 16777216 (one
# 16 MiB WRITE per run), 11 runs per point (run 0 = warm-up, the tool's mean of runs 1-10 + per-run lines). Points per round,
# interleaved: one-way amy -> rose, one-way rose -> amy, both directions at once. The rate = the receiver's data landing
# (first chunk seen .. all present), not completions (testbed pitfall 4). nstats after every point, a fresh setup after any
# loss; one-way warm-up both directions after every setup (pitfall 2). bench_env on, cores 32-35 node 1, V80 none, no hosthog.
# Copy of e2/run_rdchunk4k_20261027.sh's setup / nstats.
#   tmux new-session -d -s bidir2 "bash /home/harshanavkis/loom-experiments/bidir/run_bidir2way_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_bidir2way.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-w32/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ROUNDS=${ROUNDS:-8}; REPMUL=${REPMUL:-8}
ALL="amy rose"
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_qpw32; mkdir -p $OUT
M=$X/perf_rdma_landing/build_red
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
[ -f $X/NO_HOG ] && echo "hosthog: OFF (NO_HOG)"
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(bidir_rdma|rdma_mqp) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "QPW32 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "QPW32 FAILED: bench_env on $h"; exit 1; }
done
SW=$C/examples/loom_switch/sw/build
for h in $ALL; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $M/ $h.dos.cit.tum.de:$M/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
md5sum $TW/bidir_rdma $M/rdma_mqp $SW/stamps $RDMA_IMG $BENV | tee $OUT/binaries.md5
pair() {   # <log> <rose sends 0|1> <amy sends 0|1> <reps>: rose = server, amy = client
    local sp a="--size 16777216 --msg 16777216 --reps $4 --gap-ms 50 --wait 1 --ack 1"
    PORT=$((PORT + 10))
    on rose "$BENV show; cd $TW && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $2 --peer-sends $3 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $TW && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client 131.159.102.21 $a --send $3 --peer-sends $2 --port $PORT" > $1.amy.log 2>&1
    wait $sp
}
setup() {   # <tag>, then the one-way warm-up both directions
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $RDMA_IMG none $ALL > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && break
        [ $try = 2 ] && return 1
    done
    pair $OUT/warm_$1_a2r 0 1 3; pair $OUT/warm_$1_r2a 1 0 3
    return 0
}
nst() {   # <tag>: returns 1 on any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" >> $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "  LOSS $1 $h: $out"; }
    done
    return $bad
}
PORT=29000
mqp() {   # <log> <N> <both 0|1>: rose = server (sends if both), amy = client (always sends)
    local sp a="--qps $2 --size 1048576 --reps $((REPMUL * 64 / $2)) --sq 32 --cmd-guard 16 --flag-in-data"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29000   # QP q listens on PORT + q: the step must exceed the QPs (16)
    on rose "$BENV show; cd $M && sudo stdbuf -oL timeout 120 $N ./rdma_mqp --server $a --send $3 --peer-sends 1 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $M && sudo stdbuf -oL timeout 110 $N ./rdma_mqp --client 131.159.102.21 $a --send 1 --peer-sends $3 --port $PORT" > $1.amy.log 2>&1
    wait $sp
}
echo "== $(date -u +%T) RDMA image $RDMA_IMG"
setup rdma || { echo "QPW32 FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
P=(${PTS:-1b 2b 3b 4b})   # 17:15 (owner: "why not just put more QPs"): PTS="8b 16b" (rdma_mqp takes up to 16)
for r in $(seq 1 ${ROUNDS:-5}); do
    for ((i = 0; i < ${#P[@]}; i++)); do
        p=${P[$(( (i + r) % ${#P[@]} ))]}; n=${p%?}; b=$([ ${p: -1} = b ] && echo 1 || echo 0); L=$OUT/q${n}_$([ $b = 1 ] && echo both || echo oneway)_run$r
        for h in $ALL; do on $h "cd $SW && sudo ./stamps arm" > /dev/null 2>&1; done
        mqp $L $n $b
        nst ${p}_run$r; ok=$?
        for h in amy rose; do grep -q 'RDMA MQP PASS' $L.$h.log || ok=1; done
        echo "round $r N=$n $([ $b = 1 ] && echo both || echo one-way): $([ $ok = 0 ] && echo PASS || echo FAIL) $(grep -h 'GB/s (start .. every completion)' $L.rose.log $L.amy.log | sed 's/^/[/; s/$/]/' | tr '\n' ' ')"
        if [ $ok != 0 ]; then for h in $ALL; do
            on $h "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' > $L.nstats_$h.txt 2>&1
            on $h "cd $SW && sudo ./stamps counts" > $L.counts_$h.txt 2>&1
            on $h "cd $SW && sudo ./stamps dump /tmp/stamps_qpw32.tsv > /dev/null && cat /tmp/stamps_qpw32.tsv" > $L.stamps_$h.tsv 2>&1
            echo "  stamps $h: $(grep -E '^[0-9] ' $L.counts_$h.txt | awk '{printf "%s %s  ", $2, $3}')"
        done; fi
        [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup after_${p}_$r || { echo "QPW32 FAILED: RDMA setup"; exit 1; }; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1 || echo "QPW32 WARN: setup back failed"
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "QPW32 DONE $(date -Is) $OUT"
