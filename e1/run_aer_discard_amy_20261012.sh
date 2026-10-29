#!/usr/bin/env bash
# 2026-10-12 push ceiling Phase 0a: PCIe link health on amy while the V80 writes into the U280 window for 10 s
# (nothing programmed, loom_ingress drops every write). Does the ~10.6 GB/s cap come with link errors / replays?
# amy's firmware owns AER (_OSC: "platform does not support [AER]"), so the sysfs aer_* counters may stay 0;
# the sticky config-space status registers (CESta/UESta/DevSta/LaneErrStat, RW1C) latch any error regardless.
# Devices: U280 e1:00.0 + its root port e0:03.1 (receive side), V80 81:00.0 + its root port 80:01.1 (send side).
set -u
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_aer_discard_amy; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
snap() {   # snap <name>: AER counters + latched status of the four devices
    ssh -o ConnectTimeout=15 amy.dos.cit.tum.de bash -s > $OUT/$1.txt 2>&1 <<'EOF'
for d in 0000:e1:00.0 0000:e0:03.1 0000:81:00.0 0000:80:01.1; do
    echo "== $d"
    for f in /sys/bus/pci/devices/$d/aer_*; do sed "s/^/$(basename $f) /" $f; done
    sudo lspci -s $d -vvv | grep -E 'DevSta|LnkSta:|UESta|CESta|LaneErrStat' | sed 's/^[[:space:]]*//'
done
EOF
}
echo "== $(date +%T) before"; snap before
echo "== $(date +%T) V80 -> U280 discard, 10 s"
ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 10 16777216" 2>&1 \
    | grep -E '^discard:|FAIL|rror' | tee $OUT/discard.log
echo "== $(date +%T) after"; snap after
grep -c . $OUT/before.txt $OUT/after.txt
echo "-- changes (before -> after):"
diff $OUT/before.txt $OUT/after.txt && echo "   none"
echo "-- latched errors after the run (any '+' in CESta/UESta, error bits in DevSta, nonzero counters):"
grep -E 'CESta|UESta|DevSta' $OUT/after.txt | grep -E '(RxErr|BadTLP|BadDLLP|Rollover|Timeout|DLP|TLP|FCP|CmpltTO|MalfTLP|CorrErr|NonFatalErr|FatalErr|UnsupReq)\+' || echo "   none latched"
grep -E '^aer_' $OUT/after.txt | awk '$NF != 0' | head || true
echo "aer_discard_amy: done $(date -Is) $OUT"
