#!/usr/bin/env bash
# run_forceloss2_20261030.sh (2026-10-30 ~18:40): copy of run_forceloss_20261030.sh, whose egress limit on 1/0/12 (90, 80 Gb/s)
# was NOT enforced (amy still landed 11.37 GB/s, 0 drops). Here an INGRESS policer on rose's port 1/0/9 (rate-limit in,
# LIMS none 50 20 Gb/s); drops = input discards of 1/0/9 + output discards of 1/0/12. Original header:
# run_forceloss_20261030.sh (2026-10-30 ~16:55, owner: "Yeah do it"): the f6m images (HLS retransmission fix F1-F6 +
# RDMA_MEM_SHIFT 0) never lost a packet in their tests, so the retransmission path ran only in sim. Here the N8550 drops
# frames on purpose: a temporary egress rate limit on amy's port 1/0/12 (running config only, never written; removed by
# the EXIT trap) while rose -> amy runs at ~91 Gb/s, so frames toward amy are dropped and rose's card must retransmit.
#   Loom (loom-switch-f6m): ce_remote --bidir 16 MiB x 11 (every landed word checked), limits LIMS (none 90 80 Gb/s)
#   RDMA (perf_rdma-f6m):  rdma_mqp 8 QPs both ways, 512 MiB per direction (receiver checks the data), same limits
# After every point: nstats (retransmissions expected under a limit), csrs 207/137 (Loom), switch counters (output
# discards toward amy), boot ids. Two ranks (amy + rose), bench_env on, no hosthog. -> e5_ptdma/<time>_forceloss/.
#   tmux new-session -d -s forceloss "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_forceloss_20261030.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_forceloss_20261030.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit
RDMA_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
CE=$C/examples/loom_ce/sw/build
SW=$C/examples/loom_switch/sw/build
M=$X/perf_rdma_landing/build_red
TW=$X/perf_rdma_landing/build_fid
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
LIMS=${LIMS:-none 50 20}
SWP=${SWP:-1/0/9}; SWD=${SWD:-in}   # the policed port (rose) and direction
ALL="amy rose"
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_forceloss2; mkdir -p $OUT
export LOOM_HOG="off (NO_HOG)"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
swcon() { timeout 90 ssh -o ConnectTimeout=15 -n christina.dos.cit.tum.de "sudo python3 $X/switch/console.py --wait 4 $*" 2>&1 | tr -d '\r'; }
limit() {   # <none|gbps>: set / clear the egress rate limit on amy's port, print the port's running config
    if [ $1 = none ]; then swcon "'configure' 'interface 100gigaethernet $SWP' 'no rate-limit $SWD' 'end'" > $OUT/limit_none.txt
    else swcon "'configure' 'interface 100gigaethernet $SWP' 'rate-limit $SWD gbps $1' 'end'" > $OUT/limit_$1.txt; fi
    grep -E '%' $OUT/limit_$1.txt | grep -v 'Enter configuration' | sed 's/^/   switch: /'
    swcon "'show running-config'" | awk -v P="interface 100gigaethernet $SWP" '$0==P{p=1} p{print} p&&/^!/{exit}' | tr '\n' ' ' | sed "s|^|   port $SWP: |"; echo
}
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    echo "== cleanup: removing the rate limit"; limit none
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_remote|rdma_mqp|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "FORCELOSS2 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $CE/ce_remote $M/rdma_mqp $TW/bidir_rdma $LOOM_IMG $RDMA_IMG | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $M/ $h.dos.cit.tum.de:$M/; rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
declare -A BOOT
for h in $ALL; do BOOT[$h]=$(on $h "cat /proc/sys/kernel/random/boot_id"); done
alive() { local h b bad=0; for h in $ALL; do b=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null); [ -n "$b" ] && [ "$b" = "${BOOT[$h]}" ] || { echo "HOST RESET $h ($(date -u +%T))"; bad=1; }; done; return $bad; }
swc() {   # input discards of rose's port 1/0/9 + output discards of amy's port 1/0/12 (frames dropped on rose -> amy)
    swcon "'show interface 100gigaethernet 1/0/9' 'show interface 100gigaethernet 1/0/12'" | awk '/1\/0\/9/{p=9} /1\/0\/12/{p=12} p==9&&/^ +Discard/{split($3,a,"/"); s+=a[2]} p==12&&/^ +Buffers Purged/{split($NF,a,"/"); s+=a[2]} END{print s+0}'
}
setup() {   # <img> <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
    done
    return 1
}
after() {   # <tag> <loom 0|1>
    local h c out
    for h in $ALL; do
        c=""; [ $2 = 1 ] && c=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo ./csrs 207 137" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')
        timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > $OUT/$1.nstats_$h.txt
        out=$(grep -E '^(ROCE RX|ROCE TX|PSN|Retrans|STRM)' $OUT/$1.nstats_$h.txt | tr '\n' ' ')
        echo "  $h: ${c:+csrs $c| }$out"
    done
}
PORT=31000
loom_pt() {   # <tag>
    local L=$OUT/$1 sp U="--engine ptdma --ptq $DEV --ptq-user" d0 d1
    PORT=$((PORT + 10)); d0=$(swc)
    on amy "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --bidir-server $U --size 16777216 --reps 11 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_remote --bidir-client 131.159.102.20 $U --size 16777216 --reps 11 --port $PORT" > $L.client.log 2>&1
    wait $sp; d1=$(swc)
    local ok=FAIL; grep -q 'BIDIR PASS' $L.server.log && grep -q 'BIDIR PASS' $L.client.log && ok=PASS
    local wa=$(grep -hoE '[0-9]+ words wrong' $L.server.log | awk '{s+=$1} END{print s+0}') wr=$(grep -hoE '[0-9]+ words wrong' $L.client.log | awk '{s+=$1} END{print s+0}')
    echo "$1 $ok: into amy $(sed -nE 's/^(ok|FAIL) +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\2/p' $L.server.log | tr '\n' ' ')(words wrong $wa) | into rose $(sed -nE 's/^(ok|FAIL) +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\2/p' $L.client.log | tail -3 | tr '\n' ' ')(words wrong $wr) | switch drops rose->amy +$((d1 - d0))"
    after $1 1
}
rdma_pt() {   # <tag>
    local L=$OUT/$1 sp a="--qps 8 --size 1048576 --reps 64 --sq 32 --cmd-guard 16 --flag-in-data" d0 d1
    PORT=$((PORT + 20)); d0=$(swc)
    on rose "$BENV show; cd $M && sudo stdbuf -oL timeout 200 $N ./rdma_mqp --server $a --send 1 --peer-sends 1 --port $PORT" > $L.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $M && sudo stdbuf -oL timeout 190 $N ./rdma_mqp --client 131.159.102.21 $a --send 1 --peer-sends 1 --port $PORT" > $L.amy.log 2>&1
    wait $sp; d1=$(swc)
    local ok=FAIL; grep -q 'RDMA MQP PASS' $L.rose.log && grep -q 'RDMA MQP PASS' $L.amy.log && ok=PASS
    echo "$1 $ok: $(grep -h 'GB/s (start .. every completion)' $L.rose.log $L.amy.log | sed -E 's/ sent .* = / /; s/ \(start.*//' | tr '\n' ' ')| $(grep -hiE 'wrong|mismatch|data' $L.amy.log $L.rose.log | grep -v '^env' | head -2 | tr '\n' ' ') | switch drops rose->amy +$((d1 - d0))"
    after $1 0
}
limit none
echo "== $(date -u +%T) LOOM loom-switch-f6m"
setup $LOOM_IMG loom || { echo "FORCELOSS2 FAILED: Loom setup"; exit 1; }
ptq claim > $OUT/ptq.log 2>&1; PTQ=1
for l in $LIMS; do
    limit $l
    loom_pt loom_lim$l
    alive || { echo "FORCELOSS2 STOPPED: host reset"; exit 1; }
done
limit none
ptq release > /dev/null 2>&1; PTQ=0
echo "== $(date -u +%T) RDMA perf_rdma-f6m"
setup $RDMA_IMG rdma || { echo "FORCELOSS2 FAILED: RDMA setup"; exit 1; }
for d in "0 1" "1 0"; do   # one-way warm-up both directions (testbed pitfall 2), not measured
    read -r rs as <<< "$d"; PORT=$((PORT + 20))
    on rose "cd $TW && sudo timeout 60 $N ./bidir_rdma --server --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1 --send $rs --peer-sends $as --port $PORT" > $OUT/warm_$rs$as.rose.log 2>&1 & sp=$!
    sleep 4; on amy "cd $TW && sudo timeout 55 $N ./bidir_rdma --client 131.159.102.21 --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1 --send $as --peer-sends $rs --port $PORT" > $OUT/warm_$rs$as.amy.log 2>&1; wait $sp
done
after warm 0
for l in $LIMS; do
    limit $l
    rdma_pt rdma_lim$l
    alive || { echo "FORCELOSS2 STOPPED: host reset"; exit 1; }
done
limit none
echo "== $(date -u +%T) back to the standard Loom image"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "FORCELOSS2 DONE $(date -u +%T) $OUT"
