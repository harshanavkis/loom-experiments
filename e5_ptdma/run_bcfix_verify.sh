#!/usr/bin/env bash
# bc ack fix (2026-10-19), checked with --verify before anything is timed: ce_coll and ce_colln --ranks 2, PTDMA user mode,
# amy = rank 0, rose = rank 1. Variants: base (flag + ack as PTDMA copies), (a) --ack-store (rank 1's ack = 8 B CPU store into
# the uwin), (b) --stamp (no flag: rank 1 polls the payload's iteration-stamped last 8 B; ack as (a)). Also one run per variant
# WITHOUT --verify (the result check, incl. the stamp word); its times are not for use (no bench_env, --runs 3).
#   bash ~/loom-experiments/e5_ptdma/run_bcfix_verify.sh      (on clara, in tmux)  -> e5_ptdma/<time>_bcverify/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
HOSTS=131.159.102.20,131.159.102.21
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_bcverify; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 45 amy rose || { echo "BCVERIFY FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() { [ $PTQ = 1 ] && ptq release; hog_release; }
trap cleanup EXIT
md5sum $CE/ce_coll $CE/ce_colln $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
echo "== $(date -u +%T) Loom image (V80s untouched)"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - amy rose > $OUT/setup_loom.log 2>&1
grep -E '^SETUP|FAILED' $OUT/setup_loom.log
{ ! grep -q FAILED $OUT/setup_loom.log && [ $(grep -c '^SETUP OK' $OUT/setup_loom.log) = 2 ]; } || { echo "BCVERIFY FAILED: setup"; exit 1; }
ptq claim; PTQ=1
PORT=28000; ok=1
pair() {   # <tag> <c> <s> <bin> <args0> <args1> <pass regex>
    local tag=$1 c=$2 s=$3 bin=$4 a0=$5 a1=$6 pass=$7; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE 'verify:|result words wrong' $L.r0.log $L.r1.log | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log || ok=0
}
U="--engine ptdma --ptq $DEV --ptq-user"
echo "== $(date -u +%T) ce_coll bc --verify"
for s in 1024 65536 1048576 16777216; do
    for v in base ackst stamp; do
        x=""; [ $v = ackst ] && x="--ack-store"; [ $v = stamp ] && x="--stamp"
        pair verify_$v bc $s ce_coll "--server $U $x --verify --runs 3" "--client 131.159.102.20 $U $x --verify --runs 3" 'COLL PASS'
    done
done
pair verify_stamp_acked bc 65536 ce_coll "--server $U --stamp --acked --verify --runs 3" "--client 131.159.102.20 $U --stamp --acked --verify --runs 3" 'COLL PASS'
echo "== $(date -u +%T) ce_coll bc, result check (no verify; times not for use)"
for s in 4096 1048576; do
    pair check_ackst bc $s ce_coll "--server $U --ack-store --runs 3" "--client 131.159.102.20 $U --ack-store --runs 3" 'COLL PASS'
    pair check_stamp bc $s ce_coll "--server $U --stamp --runs 3" "--client 131.159.102.20 $U --stamp --runs 3" 'COLL PASS'
done
echo "== $(date -u +%T) ce_colln --ranks 2 bc --verify"
for s in 4096 1048576; do
    for v in base ackst stamp; do
        x=""; [ $v = ackst ] && x="--ack-store"; [ $v = stamp ] && x="--stamp"
        pair colln_verify_$v bc $s ce_colln "--rank 0 --ranks 2 --hosts $HOSTS $U $x --verify --runs 3" \
             "--rank 1 --ranks 2 --hosts $HOSTS $U $x --verify --runs 3" 'COLLN PASS'
    done
done
pair colln_check_stamp bc 4096 ce_colln "--rank 0 --ranks 2 --hosts $HOSTS $U --stamp --runs 3" "--rank 1 --ranks 2 --hosts $HOSTS $U --stamp --runs 3" 'COLLN PASS'
for h in amy rose; do on $h "sudo journalctl -k --since '-1h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
[ $ok = 1 ] && echo "BCVERIFY PASS $(date -Is) $OUT" || echo "BCVERIFY FAILED: a point failed $(date -Is) $OUT"
