#!/usr/bin/env bash
# E5 RERUN, BOTH SYSTEMS, LIKE FOR LIKE (written 2026-10-20; NOT YET RUN - needs the owner's go).
#
# WHAT  Two-rank collectives (amy = rank 0, rose = rank 1), ag a2a rs ar_ring x 8 sizes (1 KiB .. 16 MiB), host memory:
#         Loom  useracked   ce_coll --engine ptdma --ptq <dev> --ptq-user --acked     (AMD PTDMA, user mode)
#         RDMA  hostacked   rdma_coll --host --acked
#       = the Fig 10 pair of the 2026-10-19 17:22 session (e5_ptdma/20261019_1722_session, run_coll2_session.sh), nothing else.
# WHY   10-19 17:22 RDMA ag 16 MiB = 1,993 us (acked) / 1,925 us (no ack) per collective = 8.4 / 8.7 GB/s each way
#       (computed from the measured times), Loom 1,564 us (10.7); 2026-10-20 08:51 (after amy's reboot, V80 not driven)
#       the same RDMA point = 1,530 / 1,528 us (11.0 GB/s, measured, 20261020_0849_rdiag D1/D2). The paper's "Loom
#       1.15-1.29x beyond 64 KiB" may be a testbed-state artifact -> rerun both systems in ONE session, same state.
#       Testbed state logged at the start, after every setup and on every failure (uptime, kernel, huge pages per node,
#       Coyote modules, V80 on the bus, other users' processes): 10-19's slow/failing RDMA sessions all had a host whose
#       2 MiB huge-page pool had been shrunk from the boot value 768000 to 1024 at run time (correlation only).
# HOW   1. hosthog claim amy rose (60 min); bench_env.sh on (both) + checked; restored on EXIT (bench_env.sh off, ptq release,
#          hosthog release), also on failure or Ctrl-C (after a Ctrl-C on the tmux check bench_env by hand)
#       2. Loom U280 image, V80 image "none" (V80s neither programmed nor driven); success = both hosts print "SETUP OK"
#       3. Loom block (useracked): a failed point is retried ONCE (no setup, as run_coll2_session.sh); fails again -> STOP
#       4. RDMA U280 image (V80 "none"), RDMA block (hostacked): a failed point -> ONE fresh RDMA setup + ONE retry of the
#          point; fails again (or that setup fails) -> SESSION FAILED, stop at once, no further setups (owner: no setup
#          cycling; amy reset after cycling 2026-10-20)
#       5. ONLY if nothing failed: one setup back to the standard Loom image (V80 "none")
#       Every setup is ONE attempt (no setup loop); a failed setup stops the session.
#       Every process pinned: numactl -C 32-35 -m 1 (node 1 on both hosts). Every point's r0/r1 log starts with that host's
#       `bench_env.sh show` and its huge-page line. --runs 11 = 1 warm-up + 10 timed (table.py: median + 95% CI).
#       PARTS (default "loom rdma"), COLLS, SIZES override the lists.
# HOW LONG (computed from the 10-19 17:22 session's log times): a Loom point ~5 s (client starts 4 s after the server),
#       an RDMA point ~20.5 s (client starts 20 s after the server) -> 32 + 32 points = ~2.6 + ~11 min; setups with V80
#       "none" ~1.4 min each (10-20 08:49), 3 of them -> ~4.5 min; claim/env/md5/rsync/state ~2 min => ~20 min if nothing
#       fails, ~25 min with one RDMA re-setup + retry. The 60-min claim (owner 2026-10-20) is a ceiling (hosthog release has panicked on
#       amy/rose: then the claim runs out by itself).
#
#   bash ~/loom-experiments/e5_ptdma/run_e5_rerun_20261020.sh      (on clara, in tmux)  -> e5_ptdma/<time>_e5rerun/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
PARTS=${PARTS:-loom rdma}
ALL="amy rose"
COLLS=${COLLS:-ag a2a rs ar_ring}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_e5rerun; mkdir -p $OUT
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
hog_claim 60 amy rose || { echo "SESSION FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    # ranks still running on the hosts (an interrupted pair: only the local ssh dies) hold the card and block setups
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|rdma_coll) '" ; done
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
md5sum $CE/ce_coll $T/rdma_coll $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA $BENV | tee $OUT/binaries.md5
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

# ---- 3. Loom block ----
U="--engine ptdma --ptq $DEV --ptq-user"
declare -A LARGS=([useracked]="$U --acked")
if has loom; then
    echo "== $(date -u +%T) Loom image (V80 none)"
    setup $U280_LOOM loom || { echo "SESSION FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n useracked); do
            pair $v $c $s $CE ce_coll "--server ${LARGS[$v]}" "--client 131.159.102.20 ${LARGS[$v]}" 'COLL PASS' 4 \
              || pair ${v}_retry $c $s $CE ce_coll "--server ${LARGS[$v]}" "--client 131.159.102.20 ${LARGS[$v]}" 'COLL PASS' 4 \
              || { hoststate "failed ${v}_${c}_$s"; echo "SESSION FAILED: Loom $v $c $s failed twice"; exit 1; }
        done
        n=$((n + 1))
    done; done
    ptq release; PTQ=0
fi

# ---- 4. RDMA block ----
declare -A RARGS=([hostacked]="--host --acked")
if has rdma; then
    echo "== $(date -u +%T) RDMA image (V80 none)"
    setup $U280_RDMA rdma || { echo "SESSION FAILED: RDMA setup"; exit 1; }
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n hostacked); do
            pair $v $c $s $T rdma_coll "--server ${RARGS[$v]}" "--client 131.159.102.20 ${RARGS[$v]}" 'RDMA COLL PASS' 20 && continue
            hoststate "failed ${v}_${c}_$s"
            # owner 2026-10-20: at most ONE fresh setup in the whole session; a second failed point stops it
            [ $FAILED = 1 ] && { echo "SESSION FAILED: RDMA $v $c $s failed and the session's one re-setup is used"; exit 1; }
            FAILED=1   # this point: the session's ONE fresh setup + ONE retry
            setup $U280_RDMA rdma_after_${v}_${c}_$s || { echo "SESSION FAILED: RDMA re-setup after $v $c $s"; exit 1; }
            pair ${v}_retry $c $s $T rdma_coll "--server ${RARGS[$v]}" "--client 131.159.102.20 ${RARGS[$v]}" 'RDMA COLL PASS' 20 \
              || { hoststate "failed ${v}_retry_${c}_$s"; echo "SESSION FAILED: RDMA $v $c $s failed again after a fresh setup"; exit 1; }
        done
        n=$((n + 1))
    done; done
fi

# ---- 5. back to the standard Loom image, only if nothing failed ----
if [ $FAILED = 0 ]; then
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "SESSION WARN: setup back failed"
else
    echo "SESSION WARN: an RDMA point needed a re-setup + retry; no setup back (testbed left on the RDMA image)"
fi
for h in amy rose; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "SESSION DONE $(date -Is) $OUT"
