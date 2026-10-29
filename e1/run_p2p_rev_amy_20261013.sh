#!/usr/bin/env bash
# 2026-10-13 owner's isolation test: is the U280's INCOMING the 10.66 GB/s limit? The reverse direction on amy:
# the U280 (example 07, perf_fpga: host-memory writes ~14 GB/s, MPS 512) writes peer-to-peer into the V80's window
# (loom_ce image, HBM behind it) - p2p_bw_u280, timed by the U280's cycle counter, + the V80 window's counters.
# V80 > 10.66 through the same root complex => the root complex is not the cap; the U280's receive path is.
# (V80 image = $V80_IMG, default the standard; its SmartConnect caps ~11 until the W_LAG image.) amy's U280 is
# restored to the standard Loom image at the end.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; PF=/home/harshanavkis/coyote-bitstreams/perf_fpga/hw/bitstreams/cyt_top.bit
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80_IMG=${V80_IMG:--}
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_p2p_rev_amy; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }
setup() {   # setup <name> <u280.bit> [env]
    for try in 1 2; do
        env $3 $C/scripts/fpga/setup_loom_hosts.sh $2 $V80_IMG amy > $OUT/setup_$1.log 2>&1
        grep -q '^SETUP OK' $OUT/setup_$1.log && break
    done
    grep -E '^SETUP|FAILED|not starting|did not come back' $OUT/setup_$1.log; grep -q '^SETUP OK' $OUT/setup_$1.log
}
rsync -a $CE/ amy.dos.cit.tum.de:$CE/ || { echo "rsync to amy FAILED"; exit 1; }
echo "== $(date +%T) setup amy U280 = perf_fpga, V80 = $V80_IMG"
if setup pf $PF NO_U280_IDENTITY=1; then
    echo "== $(date +%T) p2p_bw_u280 (U280 -> host, U280 -> V80 window)"
    on "cd $CE && sudo timeout 120 $NUMA ./p2p_bw_u280" > $OUT/p2p_bw_u280.log 2>&1; echo "   rc=$?"
    on "cd $CE && sudo timeout 120 $NUMA ./p2p_bw_u280 4096:4096 1048576:64 16777216:8" > $OUT/p2p_bw_u280_lr.log 2>&1; echo "   rc=$?"
    cat $OUT/p2p_bw_u280.log $OUT/p2p_bw_u280_lr.log | grep -vE "^\s*$" | head -40 | sed 's/^/   /'
else
    echo "SETUP FAILED for perf_fpga - restoring"
fi
echo "== $(date +%T) setup amy U280 = Loom ($U280_LOOM)"
setup back $U280_LOOM "" || { echo "RESTORE FAILED - amy U280 not on the Loom image"; exit 1; }
on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" 2>&1 | grep -E '^discard:|FAIL|rror' | sed 's/^/   sanity /'
echo "p2p_rev_amy: done $(date -Is) $OUT"
