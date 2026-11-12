#!/usr/bin/env bash
# run_pairbw_20261031.sh (2026-10-31 night, goal 2 after rose's warm reboot did NOT help: rose still sends 9.2 GB/s both
# ways vs amy 12.1): which side is slow? run_rolesw cannot tell "rose's card reads rose memory while it also lands" from
# "amy's card lands into amy memory while it also reads" (both = rose->amy). With clara's U280 back, every PAIR runs both
# ways in turn (TWO ranks at a time only, window 32 is allowed at 2 ranks):
#   amy<->rose   repeat of rolesw (rose 9.2 / amy 12.1)
#   rose<->clara rose slow here too -> rose's send side (reads while landing)
#   amy<->clara  clara->amy slow -> amy's landing side (writes while reading)
# 1 QP both ways, 512 MiB per direction (rdma_mqp, as run_rolesw), ROUNDS (3) x pairs interleaved, rank roles alternate per
# round; sender rate per host ("start .. every completion"). perf_rdma-f6m on all three; one-way warm-up of every pair and
# direction after a setup; nstats of all three after every point (a loss -> fresh setup, the point counts as FAIL).
# bench_env on all three, cores 32-35 node 1, no hosthog. Loads of amy/rose/clara logged per point.
#   tmux new-session -d -s pairbw "bash /home/harshanavkis/loom-experiments/bidir/run_pairbw_20261031.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_pairbw_20261031.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ROUNDS=${ROUNDS:-3}; REPMUL=${REPMUL:-8}
PAIRS=${PAIRS:-"amy:rose rose:clara amy:clara"}
ALL="amy rose clara"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_pairbw; mkdir -p $OUT
M=$X/perf_rdma_landing/build_red
export LOOM_HOG="off (NO_HOG)"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(bidir_rdma|rdma_mqp) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "PAIRBW FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "PAIRBW FAILED: bench_env on $h"; exit 1; }
done
for h in amy rose; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $M/ $h.dos.cit.tum.de:$M/; done
md5sum $TW/bidir_rdma $M/rdma_mqp $RDMA_IMG $BENV | tee $OUT/binaries.md5
PORT=29000
oneway() {   # <log> <server> <client> <server sends 0|1> <client sends 0|1>: bidir_rdma 16 MiB x3 (warm-up)
    local sp a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29000
    on $2 "cd $TW && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $4 --peer-sends $5 --port $PORT" > $1.$2.log 2>&1 & sp=$!
    sleep 4
    on $3 "cd $TW && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client ${IP[$2]} $a --send $5 --peer-sends $4 --port $PORT" > $1.$3.log 2>&1
    wait $sp
}
setup() {   # <tag>: all three, then the one-way warm-up of every pair, both directions
    local try p
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $RDMA_IMG none $ALL > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 3 ] && break
        [ $try = 2 ] && return 1
    done
    for p in $PAIRS; do oneway $OUT/warm_$1_${p/:/_}_a ${p%:*} ${p#*:} 1 0; oneway $OUT/warm_$1_${p/:/_}_b ${p%:*} ${p#*:} 0 1; done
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
mqp() {   # <log> <server host> <client host>: 1 QP, both ways
    local sp a="--qps 1 --size 1048576 --reps $((REPMUL * 64)) --sq 32 --cmd-guard 16 --flag-in-data"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29000
    on $2 "$BENV show; cd $M && sudo stdbuf -oL timeout 120 $N ./rdma_mqp --server $a --send 1 --peer-sends 1 --port $PORT" > $1.$2.log 2>&1 & sp=$!
    sleep 4
    on $3 "$BENV show; cd $M && sudo stdbuf -oL timeout 110 $N ./rdma_mqp --client ${IP[$2]} $a --send 1 --peer-sends 1 --port $PORT" > $1.$3.log 2>&1
    wait $sp
}
load() { local h; for h in $ALL; do echo -n "$h $(on $h "ps -eo user,pcpu --no-headers | awk '{u[\$1]+=\$2} END {for (k in u) if (u[k] > 50) printf \"%s %.0f%% \", k, u[k]}'; grep -E 'Node 1 (MemFree|FilePages)' /sys/devices/system/node/node1/meminfo | awk '{printf \"%s %.0fG \", \$3, \$4/1048576}'")| "; done; }
# AMD IOMMU PMU counters of amy and rose (clara has no IOMMU) over every point: all 8 units (amd_iommu_N is NOT ivhdN;
# the U280's unit is the one that counts the transfer), translations, IOTLB PTE/PDE hits and misses, page-table reads
PERF=/run/current-system/sw/bin/perf
IEV=$(for i in 0 1 2 3 4 5 6 7; do for e in mem_trans_total mem_iommu_tlb_pte_hit mem_iommu_tlb_pte_mis mem_iommu_tlb_pde_mis page_tbl_read_tot; do echo -n "amd_iommu_$i/$e/,"; done; done | sed 's/,$//')
IOMP=()
iom_start() { local h; IOMP=(); for h in amy rose; do on $h "sudo $PERF stat -a -x, -e $IEV 2>&1" > $1.iommu_$h.csv 2>&1 & IOMP+=($!); done; sleep 1; }
iom_stop() { local h; for h in amy rose; do on $h "sudo pkill -INT -f '^$PERF stat -a -x,'"; done; wait ${IOMP[@]}; }
echo "== $(date -u +%T) RDMA image $RDMA_IMG, pairs $PAIRS"
setup rdma || { echo "PAIRBW FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
for r in $(seq 1 $ROUNDS); do
    for p in $PAIRS; do
        a=${p%:*}; b=${p#*:}
        if [ $((r % 2)) = 1 ]; then S=$a; Cl=$b; else S=$b; Cl=$a; fi
        L=$OUT/${a}_${b}_run$r
        ld=$(load)
        iom_start $L; mqp $L $S $Cl; iom_stop
        nst ${a}_${b}_run$r; ok=$?
        for h in $a $b; do grep -q 'RDMA MQP PASS' $L.$h.log || ok=1; done
        echo "round $r $a<->$b (server $S): $([ $ok = 0 ] && echo PASS || echo FAIL) $a sends $(grep -h 'GB/s (start .. every completion)' $L.$a.log | grep -oE '[0-9.]+ GB/s') $b sends $(grep -h 'GB/s (start .. every completion)' $L.$b.log | grep -oE '[0-9.]+ GB/s') | load: $ld"
        [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup after_${a}_${b}_$r || { echo "PAIRBW FAILED: RDMA setup"; exit 1; }; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1 || echo "PAIRBW WARN: setup back failed"
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "PAIRBW DONE $(date -Is) $OUT"
