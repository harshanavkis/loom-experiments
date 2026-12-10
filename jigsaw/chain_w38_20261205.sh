#!/usr/bin/env bash
# After the w38 build (BPSS_BAR_BITS 38: BAR4 256 GiB, uwin 128 GiB; Coyote cd2b883f + driver 9eea0e10..):
#   1. wait for the stager (tmux waitw38), stage the static checkpoint for later shell builds
#   2. set amy and rose up with w38; BAR4 must be assigned at 256G on both
#   3. a host whose BAR4 is not assigned: ONE warm reboot (owner OK 2026-12-05: "warm-reboot if needed"; never
#      BMC/power), the image stays on the card and the BIOS sizes the root port's window; then set up again.
#      Still not assigned: stop and report (fallback image loom-switch-w33 is the owner's / next session's call)
#   4. test_image.sh w38 against today's c3 run (step W must report a 131072 MiB uwin)
# Never changes the standard image. Log: chain_w38_20261205.log next to this script.
set -u
REPO=/scratch/harshanavkis/loom-proj/Coyote
B=$REPO/examples/loom_switch/hw/build_dec05_w38
ST=/home/harshanavkis/coyote-bitstreams/loom-switch-w38
IMG=$ST/hw/bitstreams/cyt_top.bit
BASE=/home/harshanavkis/loom-experiments/test_image/20261205_0858_loom-switch-c3/regress/metrics.tsv
D=/home/harshanavkis/loom-experiments/jigsaw/chain_w38_20261205; mkdir -p $D
exec > >(tee -a $D.log) 2>&1
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
say() { echo "$(date -u +%H:%M:%S) $*"; }

say "chain w38: waiting for the stager (waitw38)"
while tmux has-session -t waitw38 2>/dev/null; do sleep 60; done
cat /home/harshanavkis/loom-experiments/wait_switch_w38.log
[ -f $IMG ] || { say "CHAIN STOP: no image $IMG"; exit 1; }
mkdir -p $ST/static
if [ -f $B/checkpoints/static_routed_locked.dcp ]; then
    cp -n $B/checkpoints/static_routed_locked.dcp $ST/static/static_routed_locked_u280.dcp && say "static staged: $ST/static"
else
    say "WARNING: no $B/checkpoints/static_routed_locked.dcp"
fi
grep -m1 'AXI_BPSS_BAR_BITS =' $(find $B -name lynx_pkg.sv | head -1)

bar4() { timeout 60 ssh -n -o ConnectTimeout=15 $1.dos.cit.tum.de "sudo -n lspci -vv -s e1:00.0 2>/dev/null | grep 'Region 4'"; }
ok4()  { local r; r=$(bar4 $1); echo "   $1 BAR4: ${r:-none}"; [[ "$r" == *"size=256G"* && "$r" != *disabled* && "$r" != *unassigned* && "$r" == *"Memory at "* ]]; }
setup() {   # setup <tag>: setup_loom_hosts.sh on both; the hosts whose BAR4 is not right in $BAD
    $REPO/scripts/fpga/setup_loom_hosts.sh $IMG none amy rose > $D/setup_$1.log 2>&1
    grep -E '^SETUP|FAIL|warm-reboot' $D/setup_$1.log | sed 's/^/   /' | head -6
    BAD=""
    for h in amy rose; do ok4 $h && grep -q "^SETUP OK $h" $D/setup_$1.log || BAD="$BAD $h"; done
}

source $REPO/scripts/fpga/hosthog_loom.sh
hog_claim 90 amy rose || { say "CHAIN STOP: no hosthog claim"; exit 1; }
say "setup 1 with w38"
setup 1
if [ -n "$BAD" ]; then
    say "BAR4 not right on:$BAD -> one warm reboot each (the image stays on the card)"
    for h in $BAD; do timeout 30 ssh -n $h.dos.cit.tum.de "sudo -n systemctl reboot" ; done
    sleep 120
    for h in $BAD; do
        for i in $(seq 1 60); do timeout 20 ssh -n -o ConnectTimeout=10 $h.dos.cit.tum.de true 2>/dev/null && break; sleep 20; done
        say "$h back: $(timeout 20 ssh -n $h.dos.cit.tum.de uptime)"
        ok4 $h
    done
    sleep 600   # setup_loom_hosts / regress warn: CPU-side numbers are off in the first ~15 min after a boot
    hog_release; hog_claim 90 amy rose || { say "CHAIN STOP: no hosthog claim after the reboot"; exit 1; }
    say "setup 2 with w38"
    setup 2
    [ -n "$BAD" ] && { say "CHAIN STOP: BAR4 still not 256G on:$BAD (fallback: loom-switch-w33, 8 GiB BAR)"; exit 1; }
fi
say "BAR4 256G on amy and rose; driver: $(timeout 20 ssh -n amy.dos.cit.tum.de "sudo -n dmesg | grep 'user data window' | tail -1")"
hog_release
say "test_image.sh w38"
$REPO/examples/loom_switch/test_image.sh $IMG $BASE > $D/test_image.log 2>&1
S=$(grep -oE 'summary /[^ ]+' $D/test_image.log | tail -1 | cut -d' ' -f2)
say "CHAIN DONE: summary $S"
grep -E 'TEST DONE|bigwin|^regress' ${S:-/dev/null}
