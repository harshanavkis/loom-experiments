#!/usr/bin/env bash
# 2026-10-12 push ceiling Phase 0b, part 2: is the 64 B result (50.9 M packets/s, 4.9 cycles) loom_ingress's own
# per-burst AW lookup (standard image: a burst's first beat is taken 4 cycles after its AW, so 1-beat bursts with
# AW and W together cost ~5 cycles)? Same test on loom-switch-wbuf (8-beat W buffer: 1-beat bursts one a cycle if
# AW comes <= 3 cycles after W). amy only: U280 = wbuf (V80 untouched, driver reloaded), wc64 sweep + V80 256 B
# discard reference, then the standard U280 image back + the same runs as a sanity check.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
WBUF=/home/harshanavkis/coyote-bitstreams/loom-switch-wbuf/hw/bitstreams/cyt_top.bit
B=$C/examples/loom_switch/sw/build; CE=$C/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_wc64_wbuf_amy; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }
setup() {   # setup <name> <u280.bit>
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $2 - amy > $OUT/setup_$1.log 2>&1
        grep -q '^SETUP OK' $OUT/setup_$1.log && break
    done
    grep -E '^SETUP|FAILED|not starting|did not come back' $OUT/setup_$1.log; grep -q '^SETUP OK' $OUT/setup_$1.log
}
rsync -a $B/ amy.dos.cit.tum.de:$B/ || { echo "rsync to amy FAILED"; exit 1; }
measure() {   # measure <tag>
    for th in 1 4 8; do
        on "cd $B && sudo timeout 60 $NUMA ./uwin_wc64 $th 3 16" > $OUT/$1_wc64_t$th.log 2>&1
        echo "   $1 rc=$? $(grep -E '^wc64:|FAIL|rror' $OUT/$1_wc64_t$th.log)"
    done
    on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" 2>&1 | grep -E '^discard:|FAIL|rror' | sed "s/^/   $1 V80 /" | tee $OUT/$1_discard.log
}
echo "== $(date +%T) setup amy U280 = wbuf"
if setup wbuf $WBUF; then
    echo "== $(date +%T) wbuf"; measure wbuf
else
    echo "SETUP FAILED for wbuf - restoring the standard image"
fi
echo "== $(date +%T) setup amy U280 = standard ($U280_LOOM)"
setup std $U280_LOOM || { echo "RESTORE FAILED - amy U280 not on the standard image"; exit 1; }
echo "== $(date +%T) standard"; measure std
echo "wc64_wbuf_amy: done $(date -Is) $OUT"
