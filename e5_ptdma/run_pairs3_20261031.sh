#!/usr/bin/env bash
# run_pairs3_20261031.sh (2026-10-31, owner "yes" to step 1): copy of run_pairs_sw_20261028.sh on perf_rdma-f6m (rx FIFO
# 8192, 6-bit slots, no card cap, HLS retransmitter F1-F6, RDMA_MEM_SHIFT 0): the 3-rank a2a 1 MiB points of
# 20261028_2018_pairssw (point 4 froze on perf_rdma-w32c), same rank orders, with switch counters. A failed setup of clara
# is NOT recovered automatically (recover_u280.sh would warm-reboot clara = the host running this script): report + stop.
# Original header:
# 2026-10-28 ~14:00 (owner: "do it"): where does the receive freeze come from? perf_rdma-w32c at 3 ranks (20261028_1311_coll3):
# ag 1 MiB x2, a2a 1 MiB x2, a2a 4 MiB failed, each time one card's input frozen (STRM down 1; amy 4 of 5, rose once), the
# rest (retransmits, duplicate PSN drops) following. Same RDMA collectives (rdma_colln hoststepf, as Fig 9) on host PAIRS
# and with amy as rank 2: does the freeze follow amy, clara, the pair or the 3-rank pattern?
# run_pairs_sw_20261028.sh (copy, 2026-10-28 ~20:30): + N8550 port counters (ports 1/0/9 rose, 1/0/11 clara, 1/0/12 amy:
# packets, CRC, Discard per direction; + MAC table) read-only over christina's serial console (switch/console.py) after the
# setup, after the warm-up (= just before the point) and after the point -> switch_<when>_<tag>.txt; deltas: sw_parse.py a b.
# Question: did the switch drop any packet in the point that froze a card (incast) or not (deadlock)?
# POINTS = "<hosts in rank order, comma>:<coll>:<size>" ...; per point: fresh setup of its hosts, one-way warm-up (bidir_rdma
# 16 MiB x3) of every pair in both directions, the FULL nstats (stack input RX/TX pkgs, RoCE, IBV, PSN, retrans, STRM down)
# of its hosts after the warm-up and after the point; NO redo (failures are what we count). bench_env on all three.
#   tmux new-session -d -s pairs "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_pairs_sw_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_pairs_sw_20261028.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
T=$X/perf_rdma_landing/build_hp
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
RDMA_IMG=${RDMA_IMG:-/home/harshanavkis/coyote-bitstreams/perf_rdma-f6m/hw/bitstreams/cyt_top.bit}
RA="--host --acked-step --cmd-guard 16 --flag-in-data"   # hoststepf
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
P1="amy,clara rose,clara amy,rose"
POINTS=${POINTS:-"clara,rose,amy:a2a:1048576 amy,rose,clara:a2a:1048576 clara,rose,amy:a2a:1048576 amy,rose,clara:a2a:1048576"}
ALL="amy rose clara"
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_pairs3; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
export LOOM_HOG="off (NO_HOG)"
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_colln|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "PAIRS FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
md5sum $T/rdma_colln $T/bidir_rdma $RDMA_IMG $BENV | tee $OUT/binaries.md5
# STAMPS=1 (2026-10-28 15:55, owner "could the 3-rank freeze be QDMA?"): per-packet stamps armed before the point and read
# after it on its hosts: from the stack (5) / landing posted (6) / landing done (8) on the frozen card -> host-write path
# (QDMA) stuck or the stack frozen by itself
SW=$C/examples/loom_switch/sw/build; STAMPS=${STAMPS:-0}
[ $STAMPS = 1 ] && for h in amy rose; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

setup() {   # <tag> <hosts...>: all SETUP OK (V80s left alone), 3 tries (amy's JTAG hung twice today)
    local tag=$1 try; shift
    for try in 1 2 3; do
        $C/scripts/fpga/setup_loom_hosts.sh $RDMA_IMG none "$@" > $OUT/setup_$tag.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$tag.log | sed "s/^/setup $tag: /"
        ! grep -q FAILED $OUT/setup_$tag.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$tag.log)" = $# ] && return 0
        cp $OUT/setup_$tag.log $OUT/setup_$tag.try$try.log
        # 14:15 (owner: recover the device first): a failed host's U280 is off the bus (setup removed it before the JTAG
        # step): recover_u280.sh (root-port revive, then JTAG + revive, a warm reboot only as the last resort) before the retry
        local f
        for f in $(grep -oE 'SETUP FAILED [a-z]+' $OUT/setup_$tag.log | awk '{print $3}' | sort -u); do
            [ $f = clara ] && { echo "setup $tag: clara FAILED - no automatic recovery (would reboot the session host)"; return 1; }
            bash $X/e1/recover_u280.sh $f > $OUT/recover_${tag}_$f.$try.log 2>&1
            grep -E 'RECOVER' $OUT/recover_${tag}_$f.$try.log | sed "s/^/recover $f: /"
            if grep -q 'reboot sent' $OUT/recover_${tag}_$f.$try.log; then
                sleep 60; local i; for i in $(seq 1 60); do on $f "lspci -d 10ee: | grep -q 913f" 2>/dev/null && break; sleep 10; done
                echo "recover $f: $(on $f 'lspci -d 10ee: | grep 913f' 2>/dev/null || echo 'U280 STILL OFF THE BUS')"
                on $f "$BENV on" > /dev/null 2>&1
            fi
        done
    done
    return 1
}
nsf() {   # <tag> <hosts...>: full nstats -> nstats.log; prints one summary line per host
    local tag=$1 h out; shift
    for h in "$@"; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E 'pkgs|cnt|STRM' | tr '\n' ' ' | tr -s ' ')
        echo "nstats $tag $h: $out" >> $OUT/nstats.log
        echo "  $h: $(echo "$out" | sed -E 's/.*(^| )RX pkgs: ([0-9]+) TX pkgs: ([0-9]+).*ROCE RX pkgs: ([0-9]+) ROCE TX pkgs: ([0-9]+).*PSN drop cnt: ([0-9]+) Retrans cnt: ([0-9]+).*STRM down: ([0-9]+).*/in \2 out \3 | roce rx \4 tx \5 | psn drop \6 retrans \7 strm down \8/')"
    done
}
swsnap() {   # <name>: switch counters of the 3 FPGA ports + MAC table -> $OUT/switch_<name>.txt, one summary line per port
    timeout 90 ssh -o ConnectTimeout=15 -n christina "sudo python3 $X/switch/console.py --wait 4 'show interface 100gigaethernet 1/0/12' 'show interface 100gigaethernet 1/0/11' 'show interface 100gigaethernet 1/0/9' 'show mac-address'" | tr -d '\r' > $OUT/switch_$1.txt 2>&1
    python3 $X/e5_ptdma/sw_parse.py $OUT/switch_$1.txt | sed "s/^/  switch $1: /"
    grep -iE '00:0a:35' $OUT/switch_$1.txt | sed "s/^/  mac $1: /"
}
PORT=30500
warm() {   # <hosts...>: one-way bidir_rdma 16 MiB x3 on every pair, each direction (not measured)
    local -a hs=("$@"); local i j d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for ((i = 0; i < ${#hs[@]}; i++)); do for ((j = i + 1; j < ${#hs[@]}; j++)); do
        for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
            on ${hs[$i]} "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" >> $OUT/warm.log 2>&1 & local sp=$!
            sleep 4
            timeout 130 ssh -o ConnectTimeout=15 -n ${hs[$j]}.dos.cit.tum.de "cd $T && sudo timeout 110 $N ./bidir_rdma --client ${IP[${hs[$i]}]} $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
            wait $sp
        done
    done; done
}
coll() {   # <tag> <c> <s> <hosts in rank order...>: one point
    local tag=$1 c=$2 s=$3 r h ips="" sp=(); shift 3; local -a hs=("$@"); local n=${#hs[@]}; PORT=$((PORT + 10))
    for h in "${hs[@]}"; do ips+="${ips:+,}${IP[$h]}"; done
    local L=$OUT/$tag
    for ((r = 0; r < n; r++)); do h=${hs[$r]}
        on $h "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_colln --rank $r --ranks $n --hosts $ips $RA --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = $((n - 1)) ] || sleep 6
    done
    wait ${sp[@]}
    local ok=1; for ((r = 0; r < n; r++)); do grep -q 'RDMA COLLN PASS' $L.r$r.log || ok=0; done
    echo "$tag: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B' $L.r*.log | sed -E 's/ \(us per collective, [0-9]+ runs, median \[min max\]\)//' | tr '\n' ' ') $(grep -hoE 'FAIL run [0-9]+[^(]*' $L.r*.log | head -1) => $([ $ok = 1 ] && echo PASS || echo FAIL)"
}
k=0; fails=0
for p in $POINTS; do
    k=$((k + 1)); IFS=: read -r hl c s <<< "$p"; IFS=, read -r -a hs <<< "$hl"
    tag=$(printf '%02d' $k)_$(echo $hl | tr , -)_${c}_$s
    echo "== $(date -u +%T) $tag (ranks: ${hs[*]})"
    setup $tag "${hs[@]}" || { echo "PAIRS FAILED: setup $tag"; exit 1; }
    swsnap setup_$tag
    warm "${hs[@]}"; echo " after warm-up:"; nsf warm_$tag "${hs[@]}"; swsnap warm_$tag
    [ $STAMPS = 1 ] && for h in "${hs[@]}"; do on $h "cd $SW && sudo ./stamps arm" > /dev/null 2>&1; done
    coll $tag $c $s "${hs[@]}" | tee -a $OUT/points.txt | sed 's/^/ /'
    echo " after the point:"; nsf $tag "${hs[@]}"; swsnap point_$tag
    echo "  switch delta of the point:"; python3 $X/e5_ptdma/sw_parse.py $OUT/switch_warm_$tag.txt $OUT/switch_point_$tag.txt | sed 's/^/   /'
    if [ $STAMPS = 1 ]; then for h in "${hs[@]}"; do
        on $h "cd $SW && sudo ./stamps counts" > $OUT/${tag}.counts_$h.txt 2>&1
        on $h "cd $SW && sudo ./stamps dump /tmp/stamps_pairs.tsv > /dev/null && cat /tmp/stamps_pairs.tsv" > $OUT/${tag}.stamps_$h.tsv 2>&1
        echo "  stamps $h: $(grep -E '^[0-9] ' $OUT/${tag}.counts_$h.txt | awk '{printf "%s %s  ", $2, $3}')"
    done; fi
    grep -q "^$tag: .*=> PASS" $OUT/points.txt || fails=$((fails + 1))
done
echo "PAIRS DONE $(date -u +%T) $fails of $k points failed $OUT"
