#!/usr/bin/env bash
# 2026-10-13 U280 build_oct12_ot32 (shell: 32 writes in flight to the uwin, Coyote f8853cfe; WNS -0.247), run
# after its full regression (test_build.sh leaves loom-switch-ot32 + V80 uwinra on amy and rose):
#   64 B CPU packets into amy's U280 window (uwin_wc64; standard image 51 M pkts/s; prediction: clearly more)
#   256 B bulk V80 -> U280 window, ingress dropping (ce_local --discard; standard 10.63-10.64 GB/s on amy and rose;
#   prediction: unchanged if XDMA's bypass path is the cap)
# then both hosts back to the standard images (images.sh) and a sanity discard.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_ot32_measure; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
discard() {   # $1 host, $2 tag
    ssh -o ConnectTimeout=15 -n $1.dos.cit.tum.de "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" \
        > $OUT/discard_$1_$2.log 2>&1
    echo "   $1 $2 rc=$? $(grep -E '^discard:|FAIL|rror' $OUT/discard_$1_$2.log)"
}
echo "== $(date +%T) images on the cards: loom-switch-ot32 + loom-ce-uwinra (left by test_build.sh)"
echo "== $(date +%T) 64 B: uwin_wc64 on amy"
/home/harshanavkis/loom-experiments/e1/run_wc64_amy_20261012.sh 2>&1 | tee $OUT/wc64.txt
echo "== $(date +%T) 256 B: ce_local --discard"
for h in amy rose; do for r in 1 2; do discard $h ot32_$r; done; done
echo "== $(date +%T) restore standard images on amy + rose"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80_LOOM amy rose > $OUT/restore.log 2>&1
echo "   setup rc=$? SETUP OK lines: $(grep -c 'SETUP OK' $OUT/restore.log)"
for h in amy rose; do discard $h sanity_std; done
echo "ot32_measure: done $(date -Is) $OUT"
