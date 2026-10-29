#!/usr/bin/env bash
# 2026-10-12: is ~10.6 GB/s the U280's own receive limit, or a per-sender limit on the way in? Two senders write
# into amy's U280 window with nothing programmed (loom_ingress drops every write): the V80 (ce_local --discard) and
# the host's PTDMA engine (ptdma_bw.ko, dst = U280 BAR4 + 0x0800_0000). Alone, then together.
set -u
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
K=/home/harshanavkis/loom-experiments/ptdma_bw/ptdma_bw.ko
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_u280_two_senders; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }
BAR4=$(on "sed -n 5p /sys/bus/pci/devices/0000:e1:00.0/resource" | cut -d' ' -f1)
[ -n "$BAR4" ] && (( BAR4 != 0 )) || { echo "no BAR4 for amy's U280"; exit 1; }
DST=$(printf '0x%x' $((BAR4 + 0x8000000))); echo "amy U280 BAR4 $BAR4, window $DST"
on "lsmod | grep -q ^ptdma_bw" && { echo "ptdma_bw still loaded on amy - stop"; exit 1; }
ptdma() {   # ptdma <marker> <iters>
    on "echo $1 | sudo tee /dev/kmsg >/dev/null; sudo timeout 300 insmod $K dst_phys=$DST size=67108864 chunk=4194304 nchan=1 allow_write=1 numa=1 iters=$2 tag=$1; sudo dmesg | sed -n '/$1/,\$p' | grep -E 'iter [0-9]+:|error|timeout|FAIL' | sed 's/.*ptdma_bw: //'" > $OUT/$1.log 2>&1
    on "lsmod | grep -q ^ptdma_bw" && echo "!! ptdma_bw STILL LOADED (DMA timeout) - rmmod needed"
}
echo "== $(date +%T) V80 alone"
on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" 2>&1 | grep -E '^discard:|FAIL' | tee $OUT/v80_alone.log
echo "== $(date +%T) PTDMA alone (100 x 64 MiB)"
ptdma pt_alone_$(date +%s) 100; L=$(ls -t $OUT/pt_alone_*.log | head -1)
grep -oE '= [0-9.]+ GB/s' $L | awk '{print $2}' | sort -n | awk '{a[NR]=$1} END {print "   PTDMA alone: " NR " iters, min " a[1] " median " a[int((NR+1)/2)] " max " a[NR] " GB/s"}'
echo "== $(date +%T) both: PTDMA 1500 x 64 MiB, the V80 for 5 s after 2 s"
M=pt_both_$(date +%s); ( ptdma $M 1500 ) & P=$!
sleep 2
on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 5 16777216" 2>&1 | grep -E '^discard:|FAIL' | tee $OUT/v80_both.log
wait $P
grep -oE '= [0-9.]+ GB/s' $OUT/$M.log | awk '{print $2}' > $OUT/pt_both_rates.txt
echo "   PTDMA iterations in order (GB/s, groups of 50: min/median/max):"
awk '{a[NR]=$1} END {for (s=1; s<=NR; s+=50) {n=0; delete b; for (i=s; i<s+50 && i<=NR; i++) b[++n]=a[i]; asort(b); printf "   iters %4d-%4d: %.2f / %.2f / %.2f\n", s-1, s+n-2, b[1], b[int((n+1)/2)], b[n]}}' $OUT/pt_both_rates.txt
grep -hE 'error|timeout|FAIL' $OUT/*.log | head -3
echo "u280_two_senders: done $(date -Is) $OUT"
