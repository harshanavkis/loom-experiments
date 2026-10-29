#!/usr/bin/env bash
# Bidirectional bandwidth with HOST MEMORY on both systems (2026-10-20, owner: "use host memory and PTDMA for measuring the
# bidirectional bandwidth"), controlled environment, amy and rose only. Structure as run_e124_session.sh:
#   hosthog amy rose; bench_env.sh on (restored on EXIT with ptq release + hosthog release); numactl -C 32-35 -m 1;
#   `bench_env.sh show` first in every log; the card counters are NOT read.
# Per size (1 MiB, 16 MiB, 64 MiB) three modes, order rotated per size: amy -> rose only, rose -> amy only, both at once.
#   Loom: ce_remote --bidir-server (amy) / --bidir-client (rose) --engine ptdma --ptq-user: each sending side pushes SIZE
#         from host memory as one PTDMA copy + the 8 B fence on the same queue and waits until the engine is done; the
#         receiver times first data -> fence landed ("in ... GB/s"). --reps 11 (run 0 = warm-up).
#   RDMA: bidir_rdma (host source) --msg SIZE (one WRITE per message, as Loom's one copy) --wait 1 --ack 1 --reps 11;
#         the receiver times first chunk -> all present ("incoming ... GB/s"). Failed point -> fresh setup, up to 3 tries.
# Then back to the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_bidir_session.sh   (on clara, in tmux)  -> e5_ptdma/<time>_bidir/
#   PARTS (default "loom rdma"), SIZES override
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp     # bidir_rdma (as the 10-19 sessions)
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
PARTS=${PARTS:-loom rdma}
SIZES=${SIZES:-1048576 16777216 67108864}
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_bidir; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }

hog_claim 120 amy rose || { echo "BIDIR FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_remote|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "BIDIR FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "BIDIR FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_remote $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80s untouched)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=36000
pt() {   # <log prefix> <server cmd> <client cmd> <pass regex>: server amy, client rose
    local L=$1
    on amy "$BENV show; cd $4 && sudo stdbuf -oL timeout 300 $N $2" > $L.server.log 2>&1 & local sp=$!
    sleep 4
    on rose "$BENV show; cd $4 && sudo stdbuf -oL timeout 290 $N $3" > $L.client.log 2>&1
    wait $sp
    grep -qE "$5" $L.server.log && grep -qE "$5" $L.client.log
}
# mode -> which side sends: amy_only (amy sends), rose_only, both
sends() { case $1 in amy_only) echo "1 0";; rose_only) echo "0 1";; both) echo "1 1";; esac; }

if has loom; then
    echo "== $(date -u +%T) Loom image"
    setup $U280_LOOM loom || { echo "BIDIR FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    U="--engine ptdma --ptq $DEV --ptq-user"
    n=0
    for s in $SIZES; do
        for m in $(rot $n amy_only rose_only both); do
            read -r as rs <<< "$(sends $m)"
            for att in 1 2; do
                PORT=$((PORT + 10)); L=$OUT/loom_${m}_$s$([ $att = 2 ] && echo _retry)
                pt $L "./ce_remote --bidir-server $U --size $s --reps 11 --port $PORT $([ $as = 0 ] && echo --no-send)" \
                      "./ce_remote --bidir-client 131.159.102.20 $U --size $s --reps 11 --port $PORT $([ $rs = 0 ] && echo --no-send)" \
                      $CE 'BIDIR PASS' && ok=0 || ok=1
                echo "$(basename $L): into amy $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.server.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'BIDIR (PASS|FAIL)|FAIL[^\n]*' $L.server.log $L.client.log | cut -c1-80 | tr '\n' ' ')"
                [ $ok = 0 ] && break
            done
        done
        n=$((n + 1))
    done
    ptq release; PTQ=0
fi

if has rdma; then
    echo "== $(date -u +%T) RDMA image"
    setup $U280_RDMA rdma || { echo "BIDIR FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
    n=0
    for s in $SIZES; do
        for m in $(rot $n amy_only rose_only both); do
            read -r as rs <<< "$(sends $m)"
            for att in 1 2 3; do
                PORT=$((PORT + 10)); L=$OUT/rdma_${m}_$s$([ $att -gt 1 ] && echo _try$att)
                A="--size $s --msg $s --reps 11 --gap-ms 50 --wait 1 --ack 1 --port $PORT"
                pt $L "./bidir_rdma --server $A --send $as --peer-sends $rs" \
                      "./bidir_rdma --client 131.159.102.20 $A --send $rs --peer-sends $as" \
                      $T 'BIDIR DONE' && ok=0 || ok=1
                grep -qE '^FAIL|BIDIR FAIL' $L.server.log $L.client.log && ok=1
                echo "$(basename $L): into amy $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.server.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'FAIL[^\n]*' $L.server.log $L.client.log | cut -c1-80 | tr '\n' ' ')"
                [ $ok = 0 ] && break
                setup $U280_RDMA rdma_after_${m}_${s}_$att || { echo "BIDIR FAILED: RDMA re-setup"; exit 1; }
            done
        done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "BIDIR WARN: setup back failed"
fi
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "BIDIR DONE $(date -Is) $OUT"
