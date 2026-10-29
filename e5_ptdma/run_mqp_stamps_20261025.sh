#!/usr/bin/env bash
# N RDMA WRITE QPs between amy and rose from one process (rdma_mqp, build_lock), to find where Coyote RoCE starts to lose
# packets (2026-10-24: 4 ranks, 2 per card, fail wherever both ranks of a card send; 3 ranks pass). perf_rdma-stamp-noila,
# V80 none, no hosthog while ~/loom-experiments/NO_HOG exists, bench_env on, cores 32-35 node 1, one-way warm-up after every
# setup; per point: N in 1 2 3 4 8, S in 64 KiB / 1 MiB, one-way (rose -> amy) then both ways, 20 reps, sq 32; nstats after
# every point; a failure or loss -> fresh setup + warm-up before the next point.
# 2026-10-25 copy (run_mqp_stamps_20261025.sh, from run_mqp_cap_20261025.sh): WHERE the receive side stalls. The stamp image's
# per-point counts (examples/loom_switch/sw stamps: 4 rq_wr, 5 first beat from the stack, 6 landing write posted, 7 first landing
# beat, 8 landing write completed) are armed on both cards before every point and read (counts + dump of the last 4096 events)
# after it. Points STPTS = dir:size:qps:extra args (uncapped unless --cap given). Waits for CAP2 DONE/FAILED first.
#   tmux new-session -d -s mqpst "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_mqp_stamps_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_mqp_stamps.log"
set -u
X=/home/harshanavkis/loom-experiments
while ! grep -qE 'CAP2 (DONE|FAILED)' $X/e5_ptdma/run_cap2.log 2>/dev/null; do sleep 30; done
while tmux has-session -t cap2 2>/dev/null; do sleep 10; done
SW=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build

C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=$X/perf_rdma_landing/build_hp; TL=$X/perf_rdma_landing/build_lock
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
IMG=${IMG:-/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
SRV=${SRV:-amy}; SRV_IP=${SRV_IP:-131.159.102.20}; CLI=${CLI:-rose}   # 2026-10-24: hosts selectable (amy taken by another user)
ALL="$SRV $CLI"
STPTS=${STPTS:-"both:1048576:1: both:1048576:2: both:1048576:4: both:1048576:4:--cap_65536 oneway:1048576:3:"}
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_mqpst; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
if [ -f $X/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"; else hog_claim 120 amy rose || { echo "MQP FAILED: hosthog"; exit 1; }; fi
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_mqp|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "MQP FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $TL/rdma_mqp $T/bidir_rdma $SW/stamps $IMG $BENV | tee $OUT/binaries.md5
setup() {   # <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $IMG none $SRV $CLI > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && return 0
    done
    return 1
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
PORT=37000
stc() {   # <log>: stamp counts + dump of both cards
    local h
    for h in $ALL; do
        on $h "cd $SW && sudo ./stamps counts" > $1.counts_$h.txt 2>&1
        on $h "cd $SW && sudo ./stamps dump /tmp/mqpst_$h.tsv > /dev/null && cat /tmp/mqpst_$h.tsv" > $1.stamps_$h.tsv 2>&1
        echo "    stamps $h: $(grep -vE '^#' $1.counts_$h.txt | tr -s ' \n' ' ' | cut -c1-300)"
    done
}
pt() {   # <log> <server args> <client args>
    PORT=$((PORT + 20))
    local h; for h in $ALL; do on $h "cd $SW && sudo ./stamps arm" > /dev/null 2>&1 || echo "stamps arm failed on $h"; done
    on $SRV "$BENV show; cd $TL && sudo stdbuf -oL timeout 120 $N ./rdma_mqp --server --port $PORT $2" > $1.server.log 2>&1 & local sp=$!
    sleep 3
    on $CLI "$BENV show; cd $TL && sudo stdbuf -oL timeout 115 $N ./rdma_mqp --client $SRV_IP --port $PORT $3" > $1.client.log 2>&1
    wait $sp
    grep -q 'RDMA MQP PASS' $1.server.log && grep -q 'RDMA MQP PASS' $1.client.log
}
warm() {
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 20))
        on $SRV "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
        sleep 4
        timeout 130 ssh -o ConnectTimeout=15 -n $CLI.dos.cit.tum.de "cd $T && sudo timeout 110 $N ./bidir_rdma --client $SRV_IP $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
}
fresh() { setup $1 || { echo "MQP FAILED: setup $1"; exit 1; }; warm; nst warm_$1 > /dev/null || echo "  (warm-up after $1 saw a loss)"; }
fresh start
for p in $STPTS; do
    IFS=: read dir S q ex <<< "$p"; ex=${ex//_/ }
    {
            [ $dir = oneway ] && { sa="--send 0 --peer-sends 1"; ca="--send 1 --peer-sends 0"; } || { sa="--send 1 --peer-sends 1"; ca="$sa"; }
            L=$OUT/${dir}_${S}_q$q$([ -n "$ex" ] && echo _cap)
            pt $L "--qps $q --size $S --reps 20 $sa $ex" "--qps $q --size $S --reps 20 $ca $ex"; ok=$?
            stc $L
            nst ${dir}_${S}_q$q || ok=1
            echo "$dir $S B, $q QPs $ex: $([ $ok = 0 ] && echo PASS || echo FAIL) | $(grep -hE 'words wrong|FAIL|TIMED|cap:' $L.server.log $L.client.log | cut -c1-90 | tr '\n' '|')"
            grep -hE ': QP [0-9]+ ctid' $L.server.log $L.client.log | sed 's/^/    /'
            [ $ok = 0 ] || fresh after_${dir}_${S}_q$q
    }
done
echo "== $(date -u +%T) back to the Loom image"; C2=$C; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $SRV $CLI > $OUT/setup_back.log 2>&1; grep -E '^SETUP' $OUT/setup_back.log
echo "MQP DONE $(date -Is) $OUT"
