#!/usr/bin/env bash
# 2026-10-19: check the new --engine ptdma modes of ce_pingpong (E2), ce_remote (E1) and ce_dispatch (E4) before any timing:
# amy = server (lands in host memory), rose = client (PTDMA user mode from host memory). Every point must PASS with 0 wrong
# words; the times printed here are NOT for use (no bench_env, few runs). The card counters (cyt_attr_nstats) are NOT read
# (both double host resets of 2026-10-19 followed a counter read).
#   bash ~/loom-experiments/e5_ptdma/run_e124_verify.sh      (on clara, in tmux)  -> e5_ptdma/<time>_e124verify/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_e124verify; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
ALL="amy rose"
hog_claim 45 amy rose || { echo "E124V FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_pingpong|ce_remote|ce_dispatch) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    hog_release
}
trap cleanup EXIT
trap 'echo "E124V FAILED: interrupted"; exit 1' INT TERM
md5sum $CE/ce_pingpong $CE/ce_remote $CE/ce_dispatch $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
echo "== $(date -u +%T) Loom image (V80 untouched)"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - amy rose > $OUT/setup_loom.log 2>&1
grep -E '^SETUP|FAILED' $OUT/setup_loom.log
{ ! grep -q FAILED $OUT/setup_loom.log && [ "$(grep -c '^SETUP OK' $OUT/setup_loom.log)" = 2 ]; } || { echo "E124V FAILED: setup"; exit 1; }
ptq claim; PTQ=1
U="--engine ptdma --ptq $DEV --ptq-user"
PORT=34000; ok=1
pair() {   # <tag> <bin> <server args> <client args> <pass regex> <check regex>
    local tag=$1 bin=$2 as=$3 ac=$4 pass=$5 chk=$6; PORT=$((PORT + 10)); local L=$OUT/$tag
    on amy "cd $CE && sudo stdbuf -oL timeout 200 $N ./$bin --server $as --port $PORT" > $L.server.log 2>&1 & local sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 190 $N ./$bin --client 131.159.102.20 $ac --port $PORT" > $L.client.log 2>&1
    wait $sp
    echo "$tag: $(grep -hE "$chk" $L.server.log $L.client.log | cut -c1-150 | tr '\n' '|') $(grep -hoE "$pass|FAIL[^\n]*" $L.server.log $L.client.log | tr '\n' ' ')"
    grep -qE "$pass" $L.server.log && grep -qE "$pass" $L.client.log || ok=0
}
echo "== $(date -u +%T) E2 ce_pingpong --engine ptdma"
for s in 0 64 4096 65536; do
    pair pingpong_$s ce_pingpong "$U --size $s --runs 3" "$U --size $s --runs 3" 'PINGPONG PASS' 'words wrong|one-way [0-9]+ B'
done
echo "== $(date -u +%T) E1 ce_remote client --engine ptdma (server: host landing, --ack)"
for sb in "4096 1024" "1048576 64" "67108864 1"; do
    set -- $sb
    pair remote_$1 ce_remote "--size $1 --ack" "--reps 3 --burst $2 --ack $U" 'G4 PASS' 'words wrong|ack back'
done
echo "== $(date -u +%T) E4 ce_dispatch --engine ptdma"
for tc in "1 7168 dispatch" "128 7168 dispatch" "1 14336 combine" "128 14336 combine"; do
    set -- $tc; x=""; [ $3 = combine ] && x="--combine"
    pair dispatch_$3_$1 ce_dispatch "--tokens $1 --H $2 $x --runs 4 $U" "--tokens $1 --H $2 $x --runs 4 $U" 'DISPATCH PASS' 'words wrong|median'
done
for h in $ALL; do on $h "sudo journalctl -k --since '-30min' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
[ $ok = 1 ] && echo "E124V PASS $(date -Is) $OUT" || echo "E124V FAILED: a point failed $(date -Is) $OUT"
