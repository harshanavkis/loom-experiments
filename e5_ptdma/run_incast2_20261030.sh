#!/usr/bin/env bash
# run_incast2_20261030.sh (2026-10-30 ~23:20): copy of run_incast_20261030.sh with TWO open-loop sources: one E810 cannot
# overflow amy's 100G port (every pktgen frame arrived, the window-limited U280 flow backed off; run_incast100*), so rose's
# E810 (1/0/16) AND clara's E810 (1/0/8, this host) each send INC Gb/s (default 60 -> 120 into 100). Original header:
# run_incast_20261030.sh (2026-10-30 ~23:00, owner: "you can do the e810 thing"): force packet loss on the f6m images
# (HLS retransmission fix F1-F6 + RDMA_MEM_SHIFT 0) without new hardware. The N8550 does not enforce 'rate-limit out' and
# rejects 'rate-limit in' (run_forceloss*), so: rose's E810 (port 1/0/16) sends extra UDP (kernel pktgen, 1500 B frames,
# dst = amy's FPGA MAC/IP, UDP port 9, discarded by the card's stack) while rose's U280 sends to amy at ~91 Gb/s ->
# amy's port 1/0/12 is oversubscribed and the switch drops frames toward amy, so rose's card must retransmit.
#   Loom (loom-switch-f6m): ce_remote --bidir 16 MiB x 11 (every landed word checked), incast INC (Gb/s: 0 20 40)
#   RDMA (perf_rdma-f6m):  rdma_mqp 8 QPs both ways, 512 MiB per direction (receiver checks the last rep's data)
# After every point: pktgen's sent count, nstats, csrs 207/137 (Loom), switch output discards toward amy, boot ids.
# Two ranks (amy + rose), bench_env on (cores 32-35 node 1; pktgen on CPUs 4-7, node 0 = the E810's), no hosthog.
#   tmux new-session -d -s incast "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_incast_20261030.sh > /home/harshanavkis/loom-experiments/e5_ptdma/run_incast_20261030.log 2>&1"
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
INC=${INC:-60}   # Gb/s per source (two sources)
PGC=${PGC:-4 5 6 7}   # pktgen CPUs (node 0, the E810's)
ALL="amy rose"
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_incast2; mkdir -p $OUT
export LOOM_HOG="off (NO_HOG)"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
echo "== $(date -u +%T) out $OUT"
NET=""
PGS=$X/e5_ptdma/pg_incast.sh   # pktgen helper, run as root on rose
NET2=""
pg2() { cat $PGS | sudo bash -s -- "$@" 2>&1; }   # clara's E810 (local)
pg_stop()  { [ -n "$NET2" ] && pg2 stop | sed 's/^/clara /'; timeout 30 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cat $PGS | sudo bash -s -- stop" 2>/dev/null; }
pg_conf()  { [ -n "$NET2" ] && pg2 conf $NET2 $1 4 5 6 7 | head -3; timeout 60 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cat $PGS | sudo bash -s -- conf $NET $1 $PGC" 2>&1 | head -5; }
pg_start() { [ -n "$NET2" ] && pg2 start; timeout 30 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cat $PGS | sudo bash -s -- start"; sleep 2; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    echo "== $(date -u +%T) cleanup"
    [ -n "$NET" ] && pg_stop
    timeout 60 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "sudo rmmod pktgen 2>/dev/null; bash $X/e810/e810_link.sh down" 2>&1 | tail -1
    sudo rmmod pktgen 2>/dev/null; bash $X/e810/e810_link.sh down 2>&1 | tail -1 | sed 's/^/clara /'
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_remote|rdma_mqp|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    echo "== cleanup done"
}
trap cleanup EXIT
trap 'echo "INCAST2 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $CE/ce_remote $M/rdma_mqp $TW/bidir_rdma $LOOM_IMG $RDMA_IMG > $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $M/ $h.dos.cit.tum.de:$M/; rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
U=$(on rose "bash $X/e810/e810_link.sh up 10.0.0.250/24" 2>&1 | tee $OUT/e810_up.log | grep -E 'E810 (UP|FAILED)'); echo "$U"
NET=$(echo "$U" | awk '/E810 UP/{print $3}')
[ -n "$NET" ] || { echo "INCAST2 FAILED: E810 not up"; exit 1; }
# clara: Ethernet only (pktgen needs no RDMA; e810_link.sh's RoCE check failed here: irdma came up as iWARP)
lsmod | grep -q '^ice ' || sudo modprobe ice; sleep 5
for f in $(lspci -D -d 8086:1592 | cut -d' ' -f1); do for n in $(ls /sys/bus/pci/devices/$f/net 2>/dev/null); do
    sudo ip link set $n up mtu 9000; sleep 4; [ "$(cat /sys/class/net/$n/carrier 2>/dev/null)" = 1 ] && { NET2=$n; break 2; }; sudo ip link set $n down; done; done
echo "clara E810 netdev ${NET2:-none} $([ -n "$NET2" ] && cat /sys/class/net/$NET2/speed) Mb/s" | tee $OUT/e810_up_clara.log
[ -n "$NET2" ] || { echo "INCAST2 FAILED: clara E810 not up"; exit 1; }
declare -A BOOT
for h in $ALL; do BOOT[$h]=$(on $h "cat /proc/sys/kernel/random/boot_id"); done
alive() { local h b bad=0; for h in $ALL; do b=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null); [ -n "$b" ] && [ "$b" = "${BOOT[$h]}" ] || { echo "HOST RESET $h ($(date -u +%T))"; bad=1; }; done; return $bad; }
swc() { local i v; for i in 1 2 3; do v=$(timeout 90 ssh -o ConnectTimeout=15 -n christina.dos.cit.tum.de "sudo python3 $X/switch/console.py --wait 4 'show interface 100gigaethernet 1/0/12'" 2>&1 | tr -d '\r' | awk '/^ +Buffers Purged/{split($NF,a,"/"); print a[2]+0}'); [ -n "$v" ] && { echo $v; return; }; sleep 3; done; echo 0; }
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
point() {   # <tag> <gbps> <loom|rdma>
    local L=$OUT/$1 sp d0 d1 pg=""
    d0=$(swc)
    [ $2 != 0 ] && { pg_conf $2 > $L.pgconf.txt; pg_start; }
    if [ $3 = loom ]; then
        local Uo="--engine ptdma --ptq $DEV --ptq-user"; PORT=$((PORT + 10))
        on amy "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --bidir-server $Uo --size 16777216 --reps 11 --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 4
        on rose "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_remote --bidir-client 131.159.102.20 $Uo --size 16777216 --reps 11 --port $PORT" > $L.client.log 2>&1
        wait $sp
    else
        local a="--qps 8 --size 1048576 --reps 64 --sq 32 --cmd-guard 16 --flag-in-data"; PORT=$((PORT + 20))
        on rose "$BENV show; cd $M && sudo stdbuf -oL timeout 200 $N ./rdma_mqp --server $a --send 1 --peer-sends 1 --port $PORT" > $L.rose.log 2>&1 & sp=$!
        sleep 4
        on amy "$BENV show; cd $M && sudo stdbuf -oL timeout 190 $N ./rdma_mqp --client 131.159.102.21 $a --send 1 --peer-sends 1 --port $PORT" > $L.amy.log 2>&1
        wait $sp
    fi
    [ $2 != 0 ] && pg=$(pg_stop | tr '\n' ' ')
    d1=$(swc)
    local ok=FAIL res
    if [ $3 = loom ]; then
        grep -q 'BIDIR PASS' $L.server.log && grep -q 'BIDIR PASS' $L.client.log && ok=PASS
        local wa=$(grep -hoE '[0-9]+ words wrong' $L.server.log | awk '{s+=$1} END{print s+0}') wr=$(grep -hoE '[0-9]+ words wrong' $L.client.log | awk '{s+=$1} END{print s+0}')
        res="into amy $(sed -nE 's/^(ok|FAIL) +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\2/p' $L.server.log | tr '\n' ' ')(words wrong $wa) | into rose (words wrong $wr)"
    else
        grep -q 'RDMA MQP PASS' $L.rose.log && grep -q 'RDMA MQP PASS' $L.amy.log && ok=PASS
        res="$(grep -h 'GB/s (start .. every completion)' $L.rose.log $L.amy.log | sed -E 's/ sent .* = / /; s/ \(start.*//' | tr '\n' ' ')$(grep -hiE 'wrong|mismatch|FAIL' $L.amy.log $L.rose.log | head -2 | tr '\n' ' ')"
    fi
    echo "$1 $ok: $res | switch drops toward amy +$((d1 - d0)) | pktgen: ${pg:-off}"
    after $1 $([ $3 = loom ] && echo 1 || echo 0)
}
PORT=31500
echo "== $(date -u +%T) LOOM loom-switch-f6m"
setup $LOOM_IMG loom || { echo "INCAST2 FAILED: Loom setup"; exit 1; }
ptq claim > $OUT/ptq.log 2>&1; PTQ=1
for g in $INC; do point loom_inc$g $g loom; alive || { echo "INCAST2 STOPPED: host reset"; exit 1; }; done
ptq release > /dev/null 2>&1; PTQ=0
echo "== $(date -u +%T) RDMA perf_rdma-f6m"
setup $RDMA_IMG rdma || { echo "INCAST2 FAILED: RDMA setup"; exit 1; }
for d in "0 1" "1 0"; do   # one-way warm-up both directions (testbed pitfall 2), not measured
    read -r rs as <<< "$d"; PORT=$((PORT + 20))
    on rose "cd $TW && sudo timeout 60 $N ./bidir_rdma --server --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1 --send $rs --peer-sends $as --port $PORT" > $OUT/warm_$rs$as.rose.log 2>&1 & sp=$!
    sleep 4; on amy "cd $TW && sudo timeout 55 $N ./bidir_rdma --client 131.159.102.21 --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1 --send $as --peer-sends $rs --port $PORT" > $OUT/warm_$rs$as.amy.log 2>&1; wait $sp
done
after warm 0
for g in $INC; do point rdma_inc$g $g rdma; alive || { echo "INCAST2 STOPPED: host reset"; exit 1; }; done
echo "== $(date -u +%T) back to the standard Loom image"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "INCAST2 DONE $(date -u +%T) $OUT"
