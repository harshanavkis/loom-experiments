#!/usr/bin/env bash
# 2026-10-12: do V80 -> U280 peer-to-peer writes get bigger than 256 B (and faster than ~10.6 GB/s) with ACS request /
# completion redirect off on both root ports? rose; IOMMU groups in identity first (P2P addresses then physical, so
# routing past the IOMMU is safe); ce_local --discard 3 s x 2 (loom_ingress drops every write; bytes per burst =
# copied bytes / dropped bursts). ACSCtl 0x001d -> 0x0011 -> restored to the saved value, IOMMU back to DMA-FQ, sanity run.
set -u
STAGE=$(ls -td /home/harshanavkis/.cache/loom-setup/*/ | head -1); STAGE=${STAGE%/}
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
H=/home/harshanavkis/loom-experiments/e1/iommu_mode.sh
RP_U=0000:e0:03.1 RP_V=0000:c0:01.1
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_acs_p2p_rose; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "$1"; }
acs() { on "for p in $RP_U $RP_V; do printf '%s=0x%s ' \$p \$(sudo setpci -s \$p ECAP_ACS+0x6.w); done"; }
SAVED_U=$(on "sudo setpci -s $RP_U ECAP_ACS+0x6.w"); SAVED_V=$(on "sudo setpci -s $RP_V ECAP_ACS+0x6.w")
echo "saved ACSCtl: $RP_U=0x$SAVED_U $RP_V=0x$SAVED_V"
[ "$SAVED_U" = 001d ] && [ "$SAVED_V" = 001d ] || { echo "unexpected ACSCtl, not touching it"; exit 1; }
restore() {
    on "sudo setpci -s $RP_U ECAP_ACS+0x6.w=$SAVED_U; sudo setpci -s $RP_V ECAP_ACS+0x6.w=$SAVED_V"
    echo "== $(date +%T) restored ACSCtl: $(acs)"
    on "bash $H DMA-FQ $STAGE 0a000003 000A350E24E6 0000:c1:00.0" 2>&1 | grep -E 'IOMMU MODE'
}
trap restore EXIT
discard() {   # discard <label>
    for i in 1 2; do
        on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" > $OUT/$1_$i.log 2>&1
        l=$(grep -h '^discard:' $OUT/$1_$i.log)
        n=$(echo "$l" | sed -nE 's/^discard: ([0-9]+) copies of ([0-9]+) bytes.*dropped ([0-9]+) bursts.*/\1 \2 \3/p')
        set -- $1 $n
        echo "-- $1 run $i: $(echo "$l" | sed -nE 's/.*= ([0-9.]+ GB\/s).*/\1/p'), $( [ -n "${4:-}" ] && awk -v c=$2 -v b=$3 -v d=$4 'BEGIN { printf "%.0f B per burst", c * b / d }')"
    done
}
on "bash $H identity $STAGE 0a000003 000A350E24E6 0000:c1:00.0" > $OUT/mode_identity.log 2>&1
grep -q 'IOMMU MODE OK' $OUT/mode_identity.log || { echo "identity switch FAILED"; exit 1; }
echo "== $(date +%T) identity, ACS as booted: $(acs)"
discard acs_on
on "sudo setpci -s $RP_U ECAP_ACS+0x6.w=0011; sudo setpci -s $RP_V ECAP_ACS+0x6.w=0011"
echo "== $(date +%T) identity, redirect off: $(acs)"
discard acs_off
on "sudo dmesg | tail -20 | grep -iE 'AER|error|fault|IO_PAGE' | head -3"
trap - EXIT; restore
echo "== $(date +%T) sanity, back to normal: V80 -> U280 -> host"
on "cd $CE && sudo timeout 60 $NUMA ./ce_local 16777216 3" 2>&1 | sed -nE 's/^(ok|FAIL).*\(([0-9.]+) GB\/s\).*/\1 \2/p' | tr '\n' ' '; echo
echo "acs_p2p_rose: done $(date -Is) $OUT"
