#!/usr/bin/env bash
# After test_image.sh on the image with everything (fast translation, unpacking): loom_scatter amy -> rose, PACK on, with rose's counters read before and after each case:
# where do the receiver's cycles per host write go? (as hacc/pack_cmds/budget.py). Then 256 B writes with 8 and all 16 PTDMA engines of amy.
#   csr_fastwr1.sh [case ...]      cases: seq scat4 dma8 dma16 (default all)
# 131 a host write waited for a done, 132 for the DMA port, 133 for the TLB lock, 134 page miss / removal, 135 host writes done, 82 + 84 waits on the DMA engine.
set -u
export SSH_AUTH_SOCK=
O=/home/harshanavkis/loom-experiments/pack/$(date -u +%Y%m%d_%H%M)_csr_fastwr1; mkdir -p $O; exec > >(tee $O/run.log) 2>&1
B=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build; cp $B/loom_scatter $B/csrs $B/coyote/libcoyote.so $O/
PQS=/home/harshanavkis/loom-experiments/ptdma_q/ptq_claim.sh
N1="0000:e8:00.2 0000:e9:00.2 0000:c3:00.2 0000:c4:00.2 0000:a1:00.2 0000:a2:00.2 0000:82:00.2 0000:83:00.2"      # NUMA node 1, the card's
N0="0000:01:00.2 0000:02:00.2 0000:25:00.2 0000:26:00.2 0000:41:00.2 0000:42:00.2 0000:65:00.2 0000:66:00.2"
devs() { for b in $*; do echo -n "/dev/ptq_$(echo $b | tr ':.' '__'),"; done | sed 's/,$//'; }
csr() { ssh -n rose "cd $O && sudo env LD_LIBRARY_PATH=$O timeout 20 ./csrs 82 84 113 123 131 132 133 134 135" > $O/$1.csr; }
P=25200
run() {   # run <label> <mode> <client options...>
    local l=$1 m=$2 s rc; shift 2; P=$((P + 8))
    csr $l.0
    ssh -n rose "cd $O && sudo env LD_LIBRARY_PATH=$O stdbuf -oL timeout 200 taskset -c 24-47 ./loom_scatter --server --port $P" > $O/$l.rose.log 2>&1 & s=$!
    sleep 3
    ssh -n amy "cd $O && sudo env LD_LIBRARY_PATH=$O stdbuf -oL timeout 170 taskset -c 24-47 ./loom_scatter --client 131.159.102.21 --port $P --mode $m --rounds 30 --pack on ${EXTRA:-} $*" > $O/$l.amy.log 2>&1; rc=$?
    wait $s; csr $l.1
    echo "CSR $l: $(grep -m1 -oE 'LOOM SCATTER (PASS|FAIL).*|FAIL: .*' $O/$l.amy.log || echo "no verdict (rc $rc)")"
    python3 - $O $l <<'PY'
import sys, re
O, l = sys.argv[1:]
rd = lambda i: {int(a[0]): int(a[-1]) for a in (x.split() for x in open(f'{O}/{l}.{i}.csr')) if a and a[0].isdigit()}
a, b = rd(0), rd(1); d = {k: b[k] - a[k] for k in b}
g = re.search(r'^\d+ rounds:.*?([\d.]+) GB/s', open(f'{O}/{l}.amy.log').read(), re.M)       # the average, not round 1
w = d[135]          # without EXTRA=--no-ping the ~2.9 M lines of the pings before the rounds count too
if not g or not w: print('CSR', l, ': no rate or no writes', d); sys.exit()
g = float(g[1]); B = 30 * 64 * 2**20 / w; c = B * 250e6 / (g * 1e9)
print(f'CSR {l}: {g:.2f} GB/s, {w} host writes of {B:.0f} B, {c:.1f} cycles a write; of them waiting for a done {d[131]/w:.2f}, DMA port {d[132]/w:.2f}, TLB lock {d[133]/w:.3f}, miss {d[134]/w:.3f}, DMA engine {(d[82]+d[84])/w:.2f}')
PY
}
want() { [ ${#C[@]} = 0 ] || [[ " ${C[*]} " == *" $1 "* ]]; }
C=("$@")
want seq && run seq seq
want scat4 && run scat4 scatter --threads 4
if want dma8 || want dma16; then
    busy=$(ssh -n amy "for c in /sys/class/dma/*; do echo \"\$(cat \$c/in_use) \$(basename \$(readlink -f \$c/device)) \$(basename \$(readlink -f \$c/device/driver))\"; done | grep -v '^0 .* ptdma\$'; lsmod | grep '^ptdma_q'")
    if [ -n "$busy" ]; then echo "CSR dma: engines in use by someone, not touched: $busy"
    else
        want dma8 && { ssh -n amy "$PQS claim $N1" > $O/ptq.log 2>&1 && run dma8 dma --ptq $(devs $N1); ssh -n amy "$PQS release $N1" >> $O/ptq.log 2>&1; }
        want dma16 && { ssh -n amy "$PQS claim $N1 $N0" >> $O/ptq.log 2>&1 && run dma16 dma --ptq $(devs $N1 $N0); ssh -n amy "$PQS release $N1 $N0" >> $O/ptq.log 2>&1; }
        grep FAILED $O/ptq.log; echo "CSR engines back: $(ssh -n amy 'ls /sys/bus/pci/drivers/ptdma | grep -c ^0000:') of 16 on the stock driver"
    fi
fi
echo "CSR END $O"
