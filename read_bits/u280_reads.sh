#!/usr/bin/env bash
# Wrong read bits of the U55C image: do the U280s show them? Many CPU loads through a window, each answering card in turn.
#   u280_reads.sh <out dir> <image name>...     (clara, tmux)   env: RUNS=10 (processes a direction), ROUNDS=2000 (245 loads each)
# Per image: both cards set up, the link checked with stores only (uwin_pingpong, both sides), then loom_bytes (stores checked
# before its first load). Stops at the first dead link, failed setup or host that does not answer.
set -u
O=$1; shift; mkdir -p $O; exec > >(tee -a $O/run.log) 2>&1
C=/scratch/harshanavkis/loom-proj/Coyote; SW=$C/examples/loom_switch/sw/build; RUNS=${RUNS:-10}; ROUNDS=${ROUNDS:-2000}
export LOOM_HOG="off (no hosthog for dev runs)"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { timeout ${T:-120} ssh -o ConnectTimeout=15 -o BatchMode=yes -n "$1.dos.cit.tum.de" "$2"; }
stop() { echo "READS STOPPED: $*"; for h in amy rose; do on $h "sudo pkill -x loom_bytes; sudo pkill -x uwin_pingpong" > /dev/null 2>&1; done; exit 1; }
P=23000; nextport() { P=$((P + 10)); }
for h in amy rose; do on $h "mkdir -p $SW/coyote" && rsync -a $SW/loom_bytes $SW/uwin_pingpong $h.dos.cit.tum.de:$SW/ && rsync -a $SW/coyote/libcoyote.so $h.dos.cit.tum.de:$SW/coyote/ || stop "rsync $h"; done
md5sum $SW/loom_bytes $SW/uwin_pingpong | sed 's/^/   /'
for img in "$@"; do
    B=$HOME/coyote-bitstreams/$img/hw/bitstreams/cyt_top.bit; D=$O/$img; mkdir -p $D
    echo "== $(date -u +%T) $img ($(md5sum < $B | cut -c1-8)) on amy + rose"
    $C/scripts/fpga/setup_loom_hosts.sh $B none amy rose > $D/setup.log 2>&1
    [ "$(grep -c '^SETUP OK' $D/setup.log)" = 2 ] || { grep FAILED $D/setup.log; stop "setup $img"; }
    nextport; ok=0
    for try in 1 2 3; do
        T=60 on amy "cd $SW && sudo timeout 50 ./uwin_pingpong --server --port $P --size 64 --rounds 2100" > $D/link_$try.server.log 2>&1 & sp=$!
        sleep 3; T=60 on rose "cd $SW && sudo timeout 45 ./uwin_pingpong --client ${IP[amy]} --port $P --size 64 --rounds 2100" > $D/link_$try.client.log 2>&1; wait $sp; nextport
        grep -q 'UWIN PINGPONG PASS' $D/link_$try.server.log && grep -q 'UWIN PINGPONG PASS' $D/link_$try.client.log && { ok=1; break; }
    done
    [ $ok = 1 ] || stop "$img: the link does not carry stores both ways"
    echo "   link ok (stores both ways, try $try)"
    for ans in rose amy; do
        ask=$([ $ans = rose ] && echo amy || echo rose)
        for r in $(seq $RUNS); do
            nextport; L=$D/ans_${ans}_$r
            T=200 on $ans "cd $SW && sudo stdbuf -oL timeout 180 ./loom_bytes --mem --port $P" > $L.mem.log 2>&1 & sp=$!
            sleep 3; T=190 on $ask "cd $SW && sudo stdbuf -oL timeout 170 ./loom_bytes --probe ${IP[$ans]} --port $P --rounds $ROUNDS" > $L.probe.log 2>&1; wait $sp
            echo "   $ans answers, run $r: $(grep -oE 'U1 STORES [A-Z]+' $L.probe.log); pattern wrong$(grep -E '^  [1248] B: [0-9]+ of' $L.probe.log | sed -E 's/^ +([0-9]) B: ([0-9]+) of.*/ \2/' | tr -d '\n'); $(grep -E '^random loads' $L.probe.log); $(grep -oE 'LOOM BYTES (PASS|FAIL)' $L.probe.log)"
            grep -q 'U1 STORES PASS' $L.probe.log || stop "$img: stores of run $r not exact"
            grep -qE 'ALL ONES: stopped' $L.probe.log && stop "$img: a load returned all ones"
            grep -q '^random loads' $L.probe.log || stop "$img: run $r did not finish"
        done
    done
done
echo "READS DONE"
