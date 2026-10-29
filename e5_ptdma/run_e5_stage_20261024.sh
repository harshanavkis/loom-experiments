#!/usr/bin/env bash
# E5 WITH THE STAGING COPY, 2 RANKS (2026-10-24, owner: the RDMA baselines never did the staging copy real stacks do, the
# model does). As run_e5_final_20261020.sh (the paper's E5 procedure), with two RDMA variants:
#   hostacked   rdma_coll_e5 --host --acked           registered buffer (the paper's E5 RDMA; rdma_coll_e5 = the E5 binary's
#                                                     source + --stage, default path unchanged)
#   hoststaged  rdma_coll_e5 --host --acked --stage   every payload WRITE copied (512 KiB pieces) from the data region into a
#                                                     registered send buffer, sfence, post
#   Loom  : ONE Loom setup, one ptq claim, all points in order (pitfall 7), ce_coll --engine ptdma --ptq-user --acked.
#   RDMA  : every (point, variant) on its OWN fresh setup + one-way warm-up (slow state, pitfall 1), variant order alternating
#           per point; nstats after every point, a failure or loss -> one fresh setup + redo; a second failure is logged
#           (SESSION WARN) and the session goes on. Images LOOM_IMG / RDMA_IMG (default the standard ones, as the paper's E5).
#   ~64 RDMA setups x ~1.5 min + points => ~2 h 15 min.
#   tmux new-session -d -s e5stage "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_e5_stage_20261024.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_e5_stage.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
PARTS=${PARTS:-loom rdma}
LOOM_IMG=${LOOM_IMG:-$U280_LOOM}; RDMA_IMG=${RDMA_IMG:-$U280_RDMA}
RVARS=${RVARS:-hostacked hoststaged}
ALL="amy rose"
COLLS=${COLLS:-ag a2a rs ar_ring}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_e5stage; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
FAILED=0

# ---- testbed state (read only): what differed between the 10-19 and 10-20 RDMA results is not in the old logs ----
HP='for n in /sys/devices/system/node/node[0-9]*; do printf "%s %s/%s " ${n##*/} $(cat $n/hugepages/hugepages-2048kB/nr_hugepages) $(cat $n/hugepages/hugepages-2048kB/free_hugepages); done'
hoststate() {   # <tag>
    local h
    for h in $ALL; do
        timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "echo \"\$(hostname) \$(uname -r) up \$(cut -d' ' -f1 /proc/uptime) s; hugepages 2M (nr/free) \$($HP)\";
            echo \"  modules: \$(lsmod | awk '/^(coyote|ptdma)/ {printf \"%s \", \$1}')\";
            echo \"  Xilinx PCI functions besides the U280 (V80): \$(grep -l 0x10ee /sys/bus/pci/devices/*/vendor | grep -vc ':e1:00\\.'); users: \$(who | awk '{print \$1}' | sort -u | tr '\n' ' ')\";
            echo \"  other users' top CPU: \$(ps -eo user:16,pcpu,comm --sort=-pcpu --no-headers | awk -v me=\$USER '\$1 != me && \$1 != \"root\"' | head -3 | tr -s ' ' | tr '\n' ';')\"" 2>&1 \
            | sed "s/^/state $1: /"
    done | tee -a $OUT/hoststate.log
}

# ---- 1. exclusive hosts, stable environment, restored on any exit ----
if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 300 amy rose || { echo "SESSION FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    # ranks still running on the hosts (an interrupted pair: only the local ssh dies) hold the card and block setups
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|rdma_coll[^ ]*|bidir_rdma) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "SESSION FAILED: interrupted"; exit 1' INT TERM
for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in amy rose; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "SESSION FAILED: bench_env on $h"; exit 1; }
done
# owner 2026-10-20: restore the hosts' boot huge-page pool (768000 x 2 MiB, /etc/nixos/hosts/*.nix); something shrinks it
# to 1024 at run time, and every slow / wedged RDMA session so far had a host at 1024 (correlation, step-1 analysis).
# Left at 768000 afterwards (the boot default). A host that does not reach 768000 stops the session.
for h in amy rose; do
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages; \
        for n in /sys/devices/system/node/node*/hugepages/hugepages-2048kB; do echo \$(basename \$(dirname \$(dirname \$n))) \$(cat \$n/nr_hugepages); done | tr '\n' ' '")
    echo "hugepages $h: $r" | tee -a $OUT/hoststate.log
    [ "$(echo $r | awk '{print $1}')" = 768000 ] || { echo "SESSION FAILED: huge pages on $h: $r"; exit 1; }
done
md5sum $CE/ce_coll $T/rdma_coll_e5 $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
hoststate start

# ---- setup: ONE attempt, V80 "none", success = both hosts print SETUP OK ----
setup() {   # <u280 image> <tag>
    $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    hoststate "after setup $2"
    ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}

# ---- one point of one variant: both ranks, env + huge-page line first in each log ----
PORT=29000
pair() {   # <tag> <c> <s> <bin dir> <bin> <args0> <args1> <pass regex> <client delay>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 a0=$6 a1=$7 pass=$8 dl=$9; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "$BENV show; echo \"hugepages 2M (nr/free) \$($HP)\"; cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --runs $RUNS --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $dl
    on rose "$BENV show; echo \"hugepages 2M (nr/free) \$($HP)\"; cd $dir && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --runs $RUNS --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }

nst() {   # <tag>: nstats both hosts; returns 1 if any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" | tee -a $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || bad=1
    done
    return $bad
}
U="--engine ptdma --ptq $DEV --ptq-user --acked"
RC=rdma_coll_e5
declare -A RX=([hostacked]="--host --acked" [hoststaged]="--host --acked --stage")
loom_pt() {   # <c> <s> <try>
    setup $LOOM_IMG loom_${1}_${2}_$3 || return 2
    ptq claim; PTQ=1
    pair useracked$([ $3 = 2 ] && echo _retry) $1 $2 $CE ce_coll "--server $U" "--client 131.159.102.20 $U" 'COLL PASS' 4; local rc=$?
    nst loom_${1}_${2}_$3 || rc=1
    ptq release; PTQ=0
    return $rc
}
warm() {   # one-way bidir_rdma 16 MiB x3, each direction (not measured)
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
        on amy "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
        sleep 4
        on rose "cd $T && sudo timeout 110 $N ./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
}
rdma_pt() {   # <c> <s> <try> <variant>
    setup $RDMA_IMG rdma_${4}_${1}_${2}_$3 || return 2
    warm
    nst rdma_warm_${4}_${1}_${2}_$3 >/dev/null || echo "warm-up of $4 $1 $2 saw a loss (point still measured on this setup)"
    pair $4$([ $3 = 2 ] && echo _retry) $1 $2 $T $RC "--server ${RX[$4]}" "--client 131.159.102.20 ${RX[$4]}" 'RDMA COLL PASS' 20; local rc=$?
    nst rdma_${4}_${1}_${2}_$3 || rc=1
    return $rc
}
one() {   # <system> <c> <s> <variant>: a point, ONE fresh setup + redo on failure or loss
    ${1}_pt $2 $3 1 $4; local rc=$?
    [ $rc = 2 ] && { echo "SESSION FAILED: $1 setup for $4 $2 $3"; exit 1; }
    [ $rc = 0 ] && return 0
    echo "== $1 $4 $2 $3 failed or lost packets -> one fresh setup + redo"
    ${1}_pt $2 $3 2 $4; rc=$?
    [ $rc = 2 ] && { echo "SESSION FAILED: $1 setup for $4 $2 $3"; exit 1; }
    [ $rc = 0 ] || { hoststate "failed $1 $4 $2 $3"; echo "SESSION WARN: $1 $4 $2 $3 failed again (rc $rc), going on"; }
}
# ---- Loom block (as run_e5_rerun_20261020.sh) ----
if has loom; then
echo "== $(date -u +%T) Loom block: one setup"
setup $LOOM_IMG loom || { echo "SESSION FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
for c in $COLLS; do for s in $SIZES; do
    pair useracked $c $s $CE ce_coll "--server $U" "--client 131.159.102.20 $U" 'COLL PASS' 4 \
      || pair useracked_retry $c $s $CE ce_coll "--server $U" "--client 131.159.102.20 $U" 'COLL PASS' 4 \
      || { hoststate "failed loom $c $s"; echo "SESSION FAILED: Loom $c $s failed twice"; exit 1; }
done; done
nst loom_block || echo "Loom block: counters show a loss (see nstats.log)"
ptq release; PTQ=0
fi
# ---- RDMA per (point, variant) ----
n=0; GO=$([ -z "${START:-}" ] && echo 1 || echo 0)   # START="<coll> <size>" resumes at that point
for c in $COLLS; do for s in $SIZES; do
    has rdma || break 2
    [ "$GO" = 0 ] && [ "$c $s" = "$START" ] && GO=1
    [ "$GO" = 0 ] && { n=$((n + 1)); continue; }
    for v in $(rot $n $RVARS); do
        echo "== $(date -u +%T) RDMA point $v $c $s"
        one rdma $c $s $v
    done
    n=$((n + 1))
done; done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "SESSION WARN: setup back failed"
for h in amy rose; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "SESSION DONE $(date -Is) $OUT"
