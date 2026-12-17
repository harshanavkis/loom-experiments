#!/usr/bin/env bash
# One HACC booking, hacc-gpu-u55c-01 (G) + a hacc-u55c (P), owner logged in on both. clara, tmux:
#   END=HH:MM bash slot_reads_sdma.sh [hacc-u55c-04]
# 1. GPU-initiated copy engine on G: queue alone + window to its own host (no network), then over the network to P; gpu_net (the GPU's own stores) beside it.
#    Images: the default one (hacc-stage = w38hdr1g2 since 2026-12-17: lost-beat fix, reads right) on G, which sends, w38arb1g on P, which receives
# 2. reads answered by P with the image in $NEW (default: the default one). G asks
# Always: an image only after a link check with stores both ways (gpu_net_run.sh); loom_bytes checks its stores before its first load. Down at the end.
set -uo pipefail
P=${1:-hacc-u55c-04}; G=hacc-gpu-u55c-01; export END=${END:?END=HH:MM}; NEW=${NEW:-/scratch/harshanavkis/loom-proj/hacc-stage}; H=$(cd "$(dirname "$0")" && pwd)
HDR=/scratch/harshanavkis/loom-proj/hacc-stage; OLD=/scratch/harshanavkis/loom-proj/hacc-stage-old; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; W=/tmp/hunnibhavi_loom; export CARDS=${CARDS:-hacc-gpu-u55c-01=2}
O=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_reads_sdma}; mkdir -p $O; exec > >(tee -a $O/slot.log) 2>&1
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | grep -vE '^\||^\+-|Ubuntu|^$'; }
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
left() { [ -f $O/end ] && export END=$(cat $O/end); echo $(( ($(TZ=Europe/Zurich date -d "$END" +%s) - $(date +%s)) / 60 )); }
# the booking's end can be changed while this runs: echo HH:MM > $O/end
need() { [ -f $O/end ] && export END=$(cat $O/end);  [ "$(left)" -gt "$1" ] || { say "SLOT: $(left) min left, $2 not started"; exit 0; }; }
L=$O
trap 'say "down"; OUT=$L bash $H/loom_pair.sh down $P $G | tail -n 8; say "SLOT END ($O)"' EXIT
image() {       # image <name> <stage on P> <stage on G>: link checked with stores; our driver and pages of the image before are taken out first
    L=$O/$1; mkdir -p $L; say "images $1: $P $(md5sum < $2/cyt_top.bit | cut -c1-8), $G $(md5sum < $3/cyt_top.bit | cut -c1-8)"
    for h in $P $G; do timeout 60 ssh -tt -o BatchMode=yes $h 'lsmod | grep -q "^loom_coyote " && { sudo -n /sbin/rmmod loom_coyote; echo 0 | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages; } > /dev/null' > /dev/null 2>&1 < /dev/null; done
    STAGE=$2 STAGE2=$G=$3 OUT=$L ONLYWARM=1 NODOWN=1 bash $H/gpu/gpu_net_run.sh $P > $L/run.log 2>&1; grep -q 'LINK READY' $L/run.log || { grep -E 'FAILED|rc [1-9]' $L/run.log | head -5; say "SLOT FAILED: no link with $1"; exit 1; }
    for h in $P $G; do scp -q -o BatchMode=yes $GST/{loom_bytes_v,gpu_sdma,gpu_net,gpu_net_peer,libcoyote.so} $h:$W/ 2> /dev/null || { say "SLOT FAILED: copy to $h"; exit 1; }; done
    IP=$(sed -nE 's/^host ip: ([0-9.]+).*/\1/p' $L/check_$P.log); echo "   link ready"
}
PORT=21000
reads() {       # reads <name> <runs>
    local r; for r in $(seq $2); do PORT=$((PORT + 10))
        T=150 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 140 ./loom_bytes_v --mem --port $PORT" > $L/reads_$r.mem.log & local m=$!; sleep 4
        T=140 on $G "cd $W && LD_LIBRARY_PATH=$W timeout 130 ./loom_bytes_v --probe $IP --port $PORT --rounds 1000" > $L/reads_$r.probe.log; wait $m
        echo "   $1 run $r: $(grep -oE 'U1 STORES [A-Z]+' $L/reads_$r.probe.log); $(grep -E '^random loads' $L/reads_$r.probe.log); $(grep -oE 'LOOM BYTES (PASS|FAIL)' $L/reads_$r.probe.log)"; grep -E '^long reads|^  line bit' $L/reads_$r.probe.log | cut -c1-230 | sed 's/^/      /' | head -14
        grep -q 'U1 STORES PASS' $L/reads_$r.probe.log && ! grep -q 'ALL ONES: stopped' $L/reads_$r.probe.log || { say "SLOT STOPPED: $1: stores not exact, or a load came back all ones"; exit 1; }
    done
}
gpu() {         # gpu <name> <command on G>, with gpu_net_peer on P if the command names the peer
    need 12 "$1"; PORT=$((PORT + 10)); local c=${2//@/$IP $PORT} pp=""
    [ "$c" != "$2" ] && { T=200 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 190 ./gpu_net_peer $PORT" > $L/$1.peer.log & pp=$!; sleep 4; }
    say "$1"; T=190 on $G "cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 180 $c; echo rc \$?" > $L/$1.log; [ -n "$pp" ] && wait $pp
    grep -E '^(ok|FAIL|GPU|submitting|     the CPU|     queue|rc [1-9])' $L/$1.log | cut -c1-230
    timeout 60 ssh -tt -o BatchMode=yes $G 'sudo -n /usr/bin/dmesg | tail -n 40' 2>/dev/null < /dev/null | grep -iE 'amdgpu.*(fault|reset|hang|timeout|error)|kernel BUG|Oops' | tail -n 4 | tee $L/$1.kernel.log
    ! grep -qiE 'kernel BUG|Oops|GPU reset' $L/$1.kernel.log || { say "SLOT STOPPED: kernel trouble after $1"; exit 1; }
}
say "SLOT START: $P answers, $G asks; $(left) min to $END; $O"
# ONLY=new: just the new image, on both cards: its reads (P answers), then the GPU's copy engine and stores through it
if [ "${ONLY:-}" = new ]; then need 20 "the new image"; image new $NEW $NEW; reads new 10; for k in 1 2; do gpu sdma_net_$k "./gpu_sdma net @"; done; gpu stores_net "env TXWIN=32 ./gpu_net @"; say "SLOT TESTS DONE, $(left) min left"; exit 0; fi
# ONLY=hold: the default image on both cards, loom_pair.sh's test steps, then the cards stay up for slot_more.sh until HOLD min before the end
if [ "${ONLY:-}" = hold ]; then need 20 "the hold"; image gpu $NEW $NEW; OUT=$L bash $H/loom_pair.sh test $P $G; say "SLOT TESTS DONE, $(left) min left, cards held"; while [ "$(left)" -gt "${HOLD:=12}" ]; do [ -f $O/release ] && break; sleep 10; done; exit 0; fi
# ONLY=newlim: the new image on both cards: do its reads come back right (loom_bytes, then the GPU)? and where a read's time goes, and what sets its rate
if [ "${ONLY:-}" = newlim ]; then need 20 "the new image"; image new $NEW $NEW; reads new 10; for k in 1 2; do gpu readlim_$k "./gpu_sdma readlim @"; gpu sdma_read_$k "./gpu_sdma read @"; done; gpu sdma_net "./gpu_sdma net @"; gpu stores_net "env TXWIN=32 ./gpu_net @"; say "SLOT TESTS DONE, $(left) min left"; [ "${HOLD:=0}" = 0 ] || while [ "$(left)" -gt "$HOLD" ]; do [ -f $O/release ] && break; sleep 10; done; exit 0; fi
# ONLY=read: the GPU reads P's memory through the window. P answers with w38arb1g, G asks with the default image
if [ "${ONLY:-}" = read ]; then need 20 "the GPU's reads"; image gpuread $OLD $HDR; for k in 1 2 3; do gpu sdma_read_$k "./gpu_sdma read @"; done; say "SLOT TESTS DONE, $(left) min left"; [ "${HOLD:=0}" = 0 ] || while [ "$(left)" -gt "$HOLD" ]; do [ -f $O/release ] && break; sleep 10; done; exit 0; fi
need 40 "the GPU part"; image gpu $OLD $HDR
gpu sdma_local_1 "./gpu_sdma local"; gpu sdma_local_2 "./gpu_sdma local"
for k in 1 2 3; do gpu sdma_net_$k "./gpu_sdma net @"; gpu stores_net_$k "env TXWIN=32 ./gpu_net @"; done
if [ -f $NEW/cyt_top.bit ]; then need 30 "the new image"; image new $NEW $OLD; reads new 10; else say "no new image staged ($NEW): its reads are left out"; fi
say "SLOT TESTS DONE, $(left) min left"; [ "${HOLD:=0}" = 0 ] || { say "cards kept up until $HOLD min before the end"; while [ "$(left)" -gt "$HOLD" ]; do [ -f $O/release ] && break; sleep 20; done; }
