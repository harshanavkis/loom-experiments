#!/usr/bin/env bash
# 2026-10-13 owner's isolation test, literally: example 07 (perf_fpga) on BOTH of amy's cards, no Loom anywhere.
# p2p_pf: each card writes into its own host memory and peer-to-peer into the other's window range (ends at that
# card's shell interconnect, decode error: the receiver's PCIe path only). V80 -> U280 ~10.6 => the U280's receive
# path caps it with no Loom logic at all. Both cards restored to the standard Loom images at the end.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build
PFU=/home/harshanavkis/coyote-bitstreams/perf_fpga/hw/bitstreams/cyt_top.bit
PFV=/home/harshanavkis/coyote-bitstreams/perf_fpga_v80/cyt_top.pdi
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_p2p_pf_amy; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }
setup() {   # setup <name> <u280.bit> <v80.pdi> [env]
    for try in 1 2; do
        env $4 $C/scripts/fpga/setup_loom_hosts.sh $2 $3 amy > $OUT/setup_$1.log 2>&1
        grep -q '^SETUP OK' $OUT/setup_$1.log && break
    done
    grep -E '^SETUP|FAILED|not starting|did not come back' $OUT/setup_$1.log; grep -q '^SETUP OK' $OUT/setup_$1.log
}
rsync -a $CE/ amy.dos.cit.tum.de:$CE/ || { echo "rsync to amy FAILED"; exit 1; }
echo "== $(date +%T) setup amy: U280 = perf_fpga, V80 = perf_fpga"
if setup pf $PFU $PFV NO_U280_IDENTITY=1; then
    echo "== $(date +%T) p2p_pf"
    on "cd $CE && sudo timeout 300 $NUMA ./p2p_pf 4096:16 65536:16 1048576:16 4194304:16 4096:4096 1048576:64" > $OUT/p2p_pf.log 2>&1
    echo "   rc=$?"; sed 's/^/   /' $OUT/p2p_pf.log | head -20
else
    echo "SETUP FAILED for perf_fpga on both - restoring"
fi
echo "== $(date +%T) setup amy: U280 = Loom ($U280_LOOM), V80 = Loom ($V80_LOOM)"
setup back $U280_LOOM $V80_LOOM "" || { echo "RESTORE FAILED - amy not on the standard images"; exit 1; }
on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" 2>&1 | grep -E '^discard:|FAIL|rror' | sed 's/^/   sanity /'
echo "p2p_pf_amy: done $(date -Is) $OUT"
