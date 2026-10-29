#!/usr/bin/env bash
# 2026-10-28 copy (Fig 8 rerun on loom-switch-icrc + perf_rdma-w32): identical except PORT=21000 (ports below 32768).
# Fig 9 with the RDMA staging copy (2026-10-25, owner task 2 of 10-24/25): E2 latency, E1 throughput, E4 dispatch/combine,
# amy + rose. FLAG IN DATA everywhere (owner 10-25: "all experiments use the same flag in last data", as the collectives):
# every message's last 8 B carry its flag, no separate flag write (--flag-in-data in uwin_pingpong, ce_pingpong, ce_remote,
# ce_dispatch, rdma_pingpong, rdma_dispatch; land_server already polls the run's last data word); acks without data stay
# 8 B writes. Images (default) = the collectives' pair: loom-switch-stamp, perf_rdma-stamp-noila (LOOM_IMG / RDMA_IMG).
# Copy of run_e124_session.sh (10-19) with the current rules: NO_HOG, V80 'none', one-way warm-up after every RDMA setup
# (pitfall 2), nstats after every RDMA point (any PSN drop / retransmission = failed -> fresh setup + redo, up to 3 tries).
# Loom block (as 10-19, current binaries; ~5 min) so that Fig 9 stays one session:
#   E2 stores (uwin_pingpong) / ptdma (ce_pingpong), E1 ce_remote PTDMA --ack, E4 ce_dispatch PTDMA
# RDMA block, every point registered (reg) and staged (stg) interleaved, order rotated per point:
#   E2 rdma_pingpong --sq 32 (one WRITE per message, 'bulk') and --chunk 64 --sq 32 ('chunk64'), [--stage]
#   E1 land_server --ack / landing_client --plain 1 --contig 0 --wait 1 --ack 1 [--stage 1]
#   E4 rdma_dispatch --src-host [--stage], ordered (flush signals after the completions: no flag in data)
# Binaries: the build_fid dirs (2026-10-25, the --flag-in-data sources; same g++ 14.3 -O3 as the production builds):
# perf_rdma_landing/build_fid (rdma_pingpong, rdma_dispatch, landing_client, land_server, bidir_rdma), Coyote
# examples/loom_ce/sw/build_fid (ce_pingpong, ce_remote, ce_dispatch), examples/loom_switch/sw/build_fid (uwin_pingpong).
#   PARTS (default "loom rdma"), E2SIZES, E1SIZES, E4POINTS override the lists
#   bash ~/loom-experiments/e5_ptdma/run_fig9stage_20261025.sh      (on clara, in tmux)  -> e5_ptdma/<time>_fig9s/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build_fid; SW=$C/examples/loom_switch/sw/build_fid
TP=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_fid     # every RDMA tool (--flag-in-data, --stage)
TS=$TP; TL=$TP
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
FID="--flag-in-data"
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
PARTS=${PARTS:-loom rdma}
E2SIZES=${E2SIZES:-0 64 256 1024 4096 16384 65536}
E1SIZES=${E1SIZES:-4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864}
E4POINTS=${E4POINTS:-dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336}
ALL="amy rose"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_fig9s${TAG:+_$TAG}; mkdir -p $OUT   # TAG: e.g. smoke
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }

# ---- hosts, stable environment, restored on any exit ----
if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 120 amy rose || { echo "FIG9S FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "sudo pkill -KILL -f '^./(uwin_pingpong|ce_pingpong|ce_remote|ce_dispatch|land_server|landing_client|rdma_pingpong|rdma_dispatch|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f /home/harshanavkis/loom-experiments/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "FIG9S FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "FIG9S FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_pingpong $CE/ce_remote $CE/ce_dispatch $SW/uwin_pingpong $TP/rdma_pingpong $TP/bidir_rdma $TS/rdma_dispatch \
       $TS/landing_client $TL/land_server $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80s left alone)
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
PORT=21000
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

# ---- Loom block (as 10-19) ----
U="--engine ptdma --ptq $DEV --ptq-user"
if has loom; then
    echo "== $(date -u +%T) Loom image"
    setup $LOOM_IMG loom || { echo "FIG9S FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    echo "== $(date -u +%T) E2 Loom: CPU stores and PTDMA, interleaved"
    n=0
    for s in $E2SIZES; do
        for v in $(rot $n stores ptdma); do
            for att in 1 2; do
                PORT=$((PORT + 10)); L=$OUT/e2_${v}_$s$([ $att = 2 ] && echo _retry)
                on rose "rm -f /tmp/e2_${v}_$s.txt"
                if [ $v = stores ]; then
                    pt $L amy $SW "./uwin_pingpong --server --port $PORT --size $s --rounds 4100 $FID" \
                       rose $SW "./uwin_pingpong --client 131.159.102.20 --port $PORT --size $s --rounds 4100 $FID --out /tmp/e2_stores_$s.txt" 'PINGPONG PASS' 4
                else
                    pt $L amy $CE "./ce_pingpong --server $U --port $PORT --size $s --runs 11 $FID" \
                       rose $CE "./ce_pingpong --client 131.159.102.20 $U --port $PORT --size $s --runs 11 $FID --out /tmp/e2_ptdma_$s.txt" 'PINGPONG PASS' 4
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
            pt $L amy $CE "./ce_remote --server --size $s --port $PORT --ack $FID" \
               rose $CE "./ce_remote --client 131.159.102.20 --reps 11 --burst $burst --ack $U --port $PORT $FID" 'G4 PASS' 4 && ok=0 || ok=1
            echo "$(basename $L) x $burst: landed $(grep -E '^(ok|FAIL) +copy' $L.server.log | sed -nE 's/.*after the first data \(([0-9.]+) GB\/s\).*/\1/p' | tr '\n' ' ')| acked $(sed -nE 's/^ +ack back [0-9.]+ us after the first start \(([0-9.]+) GB\/s sender-seen\).*/\1/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'G4 (PASS|FAIL)' $L.server.log $L.client.log | tr '\n' ' ')"
            [ $ok = 0 ] && break
        done
    done
    echo "== $(date -u +%T) E4 Loom: PTDMA dispatch / combine"
    for p in $E4POINTS; do
        IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"
        for att in 1 2; do
            PORT=$((PORT + 10)); L=$OUT/e4_loom_${op}_t$tok$([ $att = 2 ] && echo _retry)
            pt $L rose $CE "./ce_dispatch --server $U --tokens $tok --H $H $cb --runs 22 --port $PORT $FID" \
               amy $CE "./ce_dispatch --client 131.159.102.21 $U --tokens $tok --H $H $cb --runs 22 --port $PORT $FID" 'DISPATCH PASS' 4 && ok=0 || ok=1
            say $L '^(dispatch|combine) [0-9]+ tokens' 'DISPATCH PASS'
            [ $ok = 0 ] && break
        done
    done
    ptq release; PTQ=0
fi

# ---- RDMA block: registered and staged interleaved ----
if has rdma; then
    nst() {   # <tag>: nstats of both; returns 1 on any Retrans or PSN drop (counters count from the last setup)
        local h out bad=0
        for h in $ALL; do
            out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
            echo "nstats $1 $h: $out" >> $OUT/nstats.log
            echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "LOSS at $1 on $h: $out"; }
        done
        return $bad
    }
    warm() {   # one-way bidir_rdma 16 MiB x3 each direction (not measured), then nstats
        local tag=$1 d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
        for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
            on amy "cd $TP && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
            sleep 4
            timeout 130 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cd $TP && sudo timeout 110 $N ./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
            wait $sp
        done
        nst warm_$tag > /dev/null || echo "warm-up after setup $tag saw a loss"
    }
    rsetup() { setup $RDMA_IMG $1 && warm $1; }
    echo "== $(date -u +%T) RDMA image"
    rsetup rdma || { echo "FIG9S FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
    retry3() {   # <tag> <function> <args>: up to 3 tries; a failure or a loss -> fresh RDMA setup + warm-up
        local tag=$1; shift; local att
        for att in 1 2 3; do
            ATT=$att; "$@" && nst ${tag}_$att && return 0
            echo "redo $tag (try $att failed)"
            rsetup rdma_after_${tag}_$att || { echo "FIG9S FAILED: RDMA re-setup"; return 1; }
        done
        echo "FIG9S WARN: $tag failed 3 times"; return 0
    }
    e2r() {   # <series bulk|chunk64> <reg|stg> <size>
        local ser=$1 v=$2 s=$3 a="--sq 32" st=""; [ $ser = chunk64 ] && a="--chunk 64 --sq 32"; [ $v = stg ] && st="--stage"
        PORT=$((PORT + 10)); local L=$OUT/e2_rdma_${ser}_${v}_$s$([ $ATT -gt 1 ] && echo _try$ATT)
        on rose "rm -f /tmp/e2_rdma_${ser}_${v}_$s.txt"
        pt $L amy $TP "./rdma_pingpong --server --port $PORT --size $s $a $st $FID --rounds 4100" \
           rose $TP "./rdma_pingpong --client 131.159.102.20 --port $PORT --size $s $a $st $FID --rounds 4100 --out /tmp/e2_rdma_${ser}_${v}_$s.txt" 'RDMA PINGPONG PASS' 4
        local ok=$?; on rose "cat /tmp/e2_rdma_${ser}_${v}_$s.txt" > $L.oneway_ns.txt 2>/dev/null
        say $L '^one-way' 'RDMA PINGPONG PASS'; return $ok
    }
    e1r() {   # <reg|stg> <msg>
        local v=$1 msg=$2 l=$2 st=""; [ $v = stg ] && st="--stage 1"
        while (( l % 4096 )); do l=$((l + msg)); done
        local sz=$((67108864 / l * l)); (( sz > 1024 * l )) && sz=$((1024 * l))
        PORT=$((PORT + 10)); local L=$OUT/e1_rdma_${v}_$msg$([ $ATT -gt 1 ] && echo _try$ATT)
        pt $L amy $TL "./land_server --size $sz --msg $msg --reps 11 --port $PORT --ack" \
           rose $TS "./landing_client 131.159.102.20 --size $sz --msg $msg --reps 11 --gap-ms 50 --port $PORT --plain 1 --contig 0 --wait 1 --ack 1 $st" 'LAND SERVER PASS|LANDING CLIENT DONE' 4
        local ok=$?; echo "$(basename $L) ($sz B): $(grep -hiE 'GB/s' $L.client.log | tail -3 | cut -c1-140 | tr '\n' '|') $(grep -hoE 'LAND SERVER (PASS|FAIL)|LANDING CLIENT DONE|FAIL[^\n]*' $L.server.log $L.client.log | cut -c1-80 | tr '\n' ' ')"
        return $ok
    }
    e4r() {   # <reg|stg> <op> <tokens> <H> <ordered|flush>
        local v=$1 op=$2 tok=$3 H=$4 mode=$5 cb="" mf="" st=""; [ $op = combine ] && cb="--combine"; [ $mode = flush ] && mf="--flush"
        [ $v = stg ] && st="--stage"
        PORT=$((PORT + 10)); local L=$OUT/e4_rdma_${v}_${op}_t${tok}_$mode$([ $ATT -gt 1 ] && echo _try$ATT)
        pt $L rose $TS "./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT --src-host $st $FID" \
           amy $TS "./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT --src-host $st $FID $mf" 'RDMA DISPATCH PASS' 3
        local ok=$?; say $L '^(dispatch|combine) [0-9]+ tokens' 'RDMA DISPATCH PASS'; return $ok
    }
    echo "== $(date -u +%T) E2 RDMA (one WRITE / WRITE per 64 B, registered / staged, interleaved)"
    n=0
    for s in $E2SIZES; do
        for sv in $(rot $n bulk:reg chunk64:stg bulk:stg chunk64:reg); do
            IFS=: read -r ser v <<< "$sv"; retry3 e2_${ser}_${v}_$s e2r $ser $v $s || exit 1
        done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) E1 RDMA (same data, acked, registered / staged)"
    n=0
    for s in $E1SIZES; do
        for v in $(rot $n reg stg); do retry3 e1_${v}_$s e1r $v $s || exit 1; done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) E4 RDMA (ordered, registered / staged)"
    n=0
    for p in $E4POINTS; do
        IFS=: read -r op tok H <<< "$p"
        for mv in $(rot $n ordered:reg ordered:stg); do
            IFS=: read -r mode v <<< "$mv"; retry3 e4_${v}_${op}_${tok}_$mode e4r $v $op $tok $H $mode || exit 1
        done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "FIG9S WARN: setup back failed"
fi
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "FIG9S DONE $(date -Is) $OUT"
