#!/usr/bin/env bash
# 2026-10-15 chain (owner: yes to 1, 2, 3 + comparisons): rose on kernel 7.2.6, amy on 7.2.2 (per-host drivers, c9d1e16f)
#  1. standard images (U280 loom-switch-qdma64, V80 sc32), both drivers rebuilt: full regress + ce_prog
#  2. PTDMA (amy host DRAM) -> amy U280 window -> Loom -> rose host DRAM, chunk sweep (64 MiB, 4 MiB..7 KiB chunks)
#  3. perf_rdma-style RDMA (U280 RDMA image, the U280 pulls from host DRAM / V80 HBM and sends) vs Loom program puts
#  4. XDMA U280 image (loom-switch-coalesce-clean): uwin_probe 1 MiB x5 per host; then the standard images back
set -u
source /home/harshanavkis/loom-experiments/images.sh
C=/scratch/harshanavkis/loom-proj/Coyote; E=/home/harshanavkis/loom-experiments
SW=$C/examples/loom_switch/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 180 amy rose || { echo "CHAIN STOP: no exclusive claim (hosthog)"; exit 1; }
echo "CHAIN 1 regress $(date +%T)"
$E/regress/run_regress_std_v80drv_20261015.sh 2>&1 | tee $E/regress/regress_std_v80drv_20261015.log | grep -E "^SETUP|^RUN:|metric|FAIL|kernel BUG" 
grep -q "RUN: regress.sh exit 0" $E/regress/regress_std_v80drv_20261015.log || { echo "CHAIN STOP: regress failed"; exit 1; }
echo "CHAIN 2 ptdma $(date +%T)"
bash $E/e1/run_uwin_ptdma_chunks_20261012b.sh > $E/e1/run_uwin_ptdma_chunks_20261015.log 2>&1; echo "CHAIN 2 exit $?"
grep -E "SETUP|chunk|SUMMARY|PASS|FAIL|STOP|STAYING" $E/e1/run_uwin_ptdma_chunks_20261015.log | tail -25
grep -qE "STAYING|STOP" $E/e1/run_uwin_ptdma_chunks_20261015.log && { echo "CHAIN STOP: ptdma stuck/stopped"; exit 1; }
echo "CHAIN 3 rdma $(date +%T)"
bash $E/e1/run_e1_rdma_20261015.sh > $E/e1/run_e1_rdma_20261015.log 2>&1; echo "CHAIN 3 exit $?"
cat $E/e1/run_e1_rdma_20261015.log | grep -v "^$" | tail -45
echo "CHAIN 4 xdma uwin_probe $(date +%T)"
O=$E/e1/$(date -u +%Y%m%d_%H%M)_uwin_probe_xdma_vs_qdma; mkdir -p $O
$C/scripts/fpga/setup_loom_hosts.sh $U280_XDMA - amy rose > $O/setup_xdma.log 2>&1
[ "$(grep -c '^SETUP OK' $O/setup_xdma.log)" = 2 ] || { echo "CHAIN STOP: xdma setup failed"; grep -E "^SETUP" $O/setup_xdma.log; exit 1; }
for img in xdma; do for h in amy rose; do for i in 1 2 3 4 5; do
    timeout 150 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo stdbuf -oL timeout 120 $NUMA ./uwin_probe 1048576 256" > $O/${img}_${h}_$i.log 2>&1
    echo "$img $h $i: $(sed -nE 's/.*bulk.*\(([0-9.]+) GB\/s\).*/\1/p' $O/${img}_${h}_$i.log) GB/s, W wait queue $(grep -m1 'W wait: queue' $O/${img}_${h}_$i.log | awk '{print $NF}'), bursts $(grep -m1 'bursts  ' $O/${img}_${h}_$i.log | awk '{print $NF}')"
done; done; done
echo "CHAIN 4 back to standard $(date +%T)"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - amy rose > $O/setup_std.log 2>&1
grep -E "^SETUP" $O/setup_std.log
for h in amy rose; do
    timeout 150 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo stdbuf -oL timeout 120 $NUMA ./uwin_probe 1048576 256" > $O/std_${h}_sanity.log 2>&1
    echo "std $h sanity: $(grep -E 'bulk' $O/std_${h}_sanity.log | cut -c1-90)"
done
echo "CHAIN DONE $(date +%T)"
