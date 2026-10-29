#!/usr/bin/env bash
# E1 / E2 / E4 with HOST MEMORY on both systems, in the controlled environment (2026-10-19, owner: V80 replaced by
# PTDMA everywhere; CPU stores, PTDMA and RDMA on one latency plot). amy and rose only. Same structure as run_coll2_session.sh:
#   hosthog amy rose; bench_env.sh on (restored on EXIT with ptq release + hosthog release, also on failure / Ctrl-C);
#   every process pinned (numactl -C 32-35 -m 1); `bench_env.sh show` first in every log; the card counters are NOT read.
# Loom block (U280_LOOM, V80 untouched):
#   E2  per size 0 64 256 1024 4096 16384 65536, interleaved (order rotated per size):
#         stores  uwin_pingpong (CPU stores, host -> host), 4100 rounds (100 warm)
#         ptdma   ce_pingpong --engine ptdma --ptq-user, --runs 11 x 400 rounds (the first run warm)
#   E1  ce_remote: server amy (host landing, --ack), client rose --engine ptdma --ptq-user --ack, --reps 11,
#       burst = min(64 MiB / size, 1024) copies of size, sizes 4K 8K 16K 64K 256K 1M 4M 16M 64M
#   E4  ce_dispatch --engine ptdma: client amy (sender, --ptq-user), server rose (host landing, ack = CPU store), --runs 22,
#       dispatch 0/1/16/128 tokens (H 7168), combine 1/16/128 (H 14336)
#   a failed Loom point is retried once
# RDMA block (U280_RDMA, V80 untouched): a failed point -> fresh RDMA setup, up to 3 tries
#   E2  rdma_pingpong --chunk 64 --sq 32 (host), same sizes, 4100 rounds (RE2ARGS="--sq 32" RE2TAG=bulk: one WRITE per message)
#   E1  land_server amy --ack / landing_client rose (host source) --plain 1 --contig 0 --wait 1 --ack 1, same data as Loom
#       (sz = min(64 MiB, 1024 x msg)), --reps 11
#   E4  rdma_dispatch: server rose, client amy --src-host, per point ordered and flush interleaved, --runs 22
# Then back to the standard Loom image.
#   PARTS (default "loom rdma"), E2SIZES, E1SIZES, E4POINTS override the lists
#   bash ~/loom-experiments/e5_ptdma/run_e124_session.sh      (on clara, in tmux)  -> e5_ptdma/<time>_e124/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; SW=$C/examples/loom_switch/sw/build
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp     # rdma_pingpong, rdma_dispatch, landing_client
TL=/home/harshanavkis/loom-experiments/perf_rdma_landing/build       # land_server (as the E1 script)
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
PARTS=${PARTS:-loom rdma}
E2SIZES=${E2SIZES:-0 64 256 1024 4096 16384 65536}
E1SIZES=${E1SIZES:-4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864}
RE2ARGS=${RE2ARGS:---chunk 64 --sq 32}; RE2TAG=${RE2TAG:-}   # RDMA E2: --chunk 64 = the counterpart of CPU stores; no --chunk (RE2TAG=bulk) = one WRITE per message, the counterpart of PTDMA
E4POINTS=${E4POINTS:-dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336}
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_e124; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }

# ---- exclusive hosts, stable environment, restored on any exit ----
hog_claim 240 amy rose || { echo "E124 FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "sudo pkill -KILL -f '^./(uwin_pingpong|ce_pingpong|ce_remote|ce_dispatch|land_server|landing_client|rdma_pingpong|rdma_dispatch) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "E124 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "E124 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_pingpong $CE/ce_remote $CE/ce_dispatch $SW/uwin_pingpong $T/rdma_pingpong $T/rdma_dispatch $T/landing_client \
       $TL/land_server $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80s untouched)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=35000
# one point: <log prefix> <server host> <dir> <server cmd> <client host> <dir> <client cmd> <pass regex> <client delay>
pt() {
    local L=$1 hs=$2 ds=$3 cs=$4 hc=$5 dc=$6 cc=$7 pass=$8 dl=$9
    on $hs "$BENV show; cd $ds && sudo stdbuf -oL timeout 600 $N $cs" > $L.server.log 2>&1 & local sp=$!
    sleep $dl
    on $hc "$BENV show; cd $dc && sudo stdbuf -oL timeout 590 $N $cc" > $L.client.log 2>&1
    wait $sp
    grep -qE "$pass" $L.server.log && grep -qE "$pass" $L.client.log
}
say() { echo "$(basename $1): $(grep -hE "$2" $1.client.log | cut -c1-170 | tr '\n' '|') $(grep -hoE "$3|FAIL[^\n]*" $1.server.log $1.client.log | cut -c1-80 | tr '\n' ' ')"; }

# ---- Loom block ----
U="--engine ptdma --ptq $DEV --ptq-user"
if has loom; then
    echo "== $(date -u +%T) Loom image"
    setup $U280_LOOM loom || { echo "E124 FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    echo "== $(date -u +%T) E2 Loom: CPU stores and PTDMA, interleaved"
    n=0
    for s in $E2SIZES; do
        for v in $(rot $n stores ptdma); do
            for att in 1 2; do
                PORT=$((PORT + 10)); L=$OUT/e2_${v}_$s$([ $att = 2 ] && echo _retry)
                if [ $v = stores ]; then
                    pt $L amy $SW "./uwin_pingpong --server --port $PORT --size $s --rounds 4100" \
                       rose $SW "./uwin_pingpong --client 131.159.102.20 --port $PORT --size $s --rounds 4100 --out /tmp/e2_stores_$s.txt" 'PINGPONG PASS' 4
                else
                    pt $L amy $CE "./ce_pingpong --server $U --port $PORT --size $s --runs 11" \
                       rose $CE "./ce_pingpong --client 131.159.102.20 $U --port $PORT --size $s --runs 11 --out /tmp/e2_ptdma_$s.txt" 'PINGPONG PASS' 4
                fi
                ok=$?; on rose "cat /tmp/e2_${v}_$s.txt" > $L.oneway_ns.txt 2>/dev/null
                say $L '^one-way' 'PINGPONG PASS'
                [ $ok = 0 ] && break
            done
        done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) E1 Loom: PTDMA same data, acked"
    for s in $E1SIZES; do
        burst=$((67108864 / s)); [ $burst -gt 1024 ] && burst=1024
        for att in 1 2; do
            PORT=$((PORT + 10)); L=$OUT/e1_loom_$s$([ $att = 2 ] && echo _retry)
            pt $L amy $CE "./ce_remote --server --size $s --port $PORT --ack" \
               rose $CE "./ce_remote --client 131.159.102.20 --reps 11 --burst $burst --ack $U --port $PORT" 'G4 PASS' 4 && ok=0 || ok=1
            echo "$(basename $L) x $burst: landed $(grep -E '^(ok|FAIL) +copy' $L.server.log | sed -nE 's/.*after the first data \(([0-9.]+) GB\/s\).*/\1/p' | tr '\n' ' ')| acked $(sed -nE 's/^ +ack back [0-9.]+ us after the first start \(([0-9.]+) GB\/s sender-seen\).*/\1/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'G4 (PASS|FAIL)' $L.server.log $L.client.log | tr '\n' ' ')"
            [ $ok = 0 ] && break
        done
    done
    echo "== $(date -u +%T) E4 Loom: PTDMA dispatch / combine"
    for p in $E4POINTS; do
        IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"
        for att in 1 2; do
            PORT=$((PORT + 10)); L=$OUT/e4_loom_${op}_t$tok$([ $att = 2 ] && echo _retry)
            pt $L rose $CE "./ce_dispatch --server $U --tokens $tok --H $H $cb --runs 22 --port $PORT" \
               amy $CE "./ce_dispatch --client 131.159.102.21 $U --tokens $tok --H $H $cb --runs 22 --port $PORT" 'DISPATCH PASS' 4 && ok=0 || ok=1
            say $L '^(dispatch|combine) [0-9]+ tokens' 'DISPATCH PASS'
            [ $ok = 0 ] && break
        done
    done
    ptq release; PTQ=0
fi

# ---- RDMA block ----
if has rdma; then
    echo "== $(date -u +%T) RDMA image"
    setup $U280_RDMA rdma || { echo "E124 FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
    retry3() {   # <tag> <command producing pt ...>: up to 3 tries, a fresh RDMA setup after a failure
        local tag=$1; shift; local att
        for att in 1 2 3; do
            ATT=$att; "$@" && return 0
            setup $U280_RDMA rdma_after_${tag}_$att || { echo "E124 FAILED: RDMA re-setup"; return 1; }
        done
        return 0
    }
    e2r() {
        local s=$1; PORT=$((PORT + 10)); local L=$OUT/e2_rdma${RE2TAG:+_$RE2TAG}_$s$([ $ATT -gt 1 ] && echo _try$ATT)
        pt $L amy $T "./rdma_pingpong --server --port $PORT --size $s $RE2ARGS --rounds 4100" \
           rose $T "./rdma_pingpong --client 131.159.102.20 --port $PORT --size $s $RE2ARGS --rounds 4100 --out /tmp/e2_rdma_$s.txt" 'RDMA PINGPONG PASS' 4
        local ok=$?; on rose "cat /tmp/e2_rdma_$s.txt" > $L.oneway_ns.txt 2>/dev/null
        say $L '^one-way' 'RDMA PINGPONG PASS'; return $ok
    }
    e1r() {
        local msg=$1 l=$1; while (( l % 4096 )); do l=$((l + msg)); done
        local sz=$((67108864 / l * l)); (( sz > 1024 * l )) && sz=$((1024 * l))
        PORT=$((PORT + 10)); local L=$OUT/e1_rdma_$msg$([ $ATT -gt 1 ] && echo _try$ATT)
        pt $L amy $TL "./land_server --size $sz --msg $msg --reps 11 --port $PORT --ack" \
           rose $T "./landing_client 131.159.102.20 --size $sz --msg $msg --reps 11 --gap-ms 50 --port $PORT --plain 1 --contig 0 --wait 1 --ack 1" 'LAND SERVER PASS|LANDING CLIENT DONE' 4
        local ok=$?; echo "$(basename $L) ($sz B): $(grep -hiE 'GB/s' $L.client.log | tail -3 | cut -c1-140 | tr '\n' '|') $(grep -hoE 'LAND SERVER (PASS|FAIL)|LANDING CLIENT DONE|FAIL[^\n]*' $L.server.log $L.client.log | cut -c1-80 | tr '\n' ' ')"
        return $ok
    }
    e4r() {
        local op=$1 tok=$2 H=$3 mode=$4 cb="" mf=""; [ $op = combine ] && cb="--combine"; [ $mode = flush ] && mf="--flush"
        PORT=$((PORT + 10)); local L=$OUT/e4_rdma_${op}_t${tok}_$mode$([ $ATT -gt 1 ] && echo _try$ATT)
        pt $L rose $T "./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT --src-host" \
           amy $T "./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT --src-host $mf" 'RDMA DISPATCH PASS' 3
        local ok=$?; say $L '^(dispatch|combine) [0-9]+ tokens' 'RDMA DISPATCH PASS'; return $ok
    }
    echo "== $(date -u +%T) E2 RDMA"
    for s in $E2SIZES; do retry3 e2_$s e2r $s || exit 1; done
    echo "== $(date -u +%T) E1 RDMA (same data, acked)"
    for s in $E1SIZES; do retry3 e1_$s e1r $s || exit 1; done
    echo "== $(date -u +%T) E4 RDMA (ordered / flush interleaved)"
    n=0
    for p in $E4POINTS; do
        IFS=: read -r op tok H <<< "$p"
        for mode in $(rot $n ordered flush); do retry3 e4_${op}_${tok}_$mode e4r $op $tok $H $mode || exit 1; done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "E124 WARN: setup back failed"
fi
for h in $ALL; do on $h "sudo journalctl -k --since '-4h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "E124 DONE $(date -Is) $OUT"
