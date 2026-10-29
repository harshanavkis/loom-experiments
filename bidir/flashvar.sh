#!/usr/bin/env bash
# Is the both-ways rate (loom_bidir.sh) set per flash, or does it wander?
# The same image 3 times on clara's and rose's U280s, 2 runs per flash. Per
# flash: both U280s' and root ports' PCIe settings (lspci -vvv). Per run:
# loom_csr on both hosts before and after, and loom_bidir.sh's output.
#   flashvar.sh [image.bit]     (run on clara; logs in ~/loom-experiments/bidir/flashvar)
set -u
BIT=${1:-/home/harshanavkis/coyote-bitstreams/loom-switch-read/hw/bitstreams/cyt_top.bit}
D=/home/harshanavkis/loom-experiments/bidir/flashvar
CSR=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build/loom_csr
R=rose.dos.cit.tum.de
mkdir -p $D
echo "image $BIT ($(md5sum < $BIT | cut -c1-32)), start $(date -u +%FT%TZ)" > $D/info
port=19800
for f in 1 2 3; do
    bash /home/harshanavkis/loom-experiments/get/flash_clara_rose.sh $BIT > $D/f$f.flash 2>&1 \
        || { echo "flash $f failed"; cat $D/f$f.flash; exit 1; }
    sudo lspci -vvv -s e1:00.0 > $D/f$f.pcie_clara_u280
    sudo lspci -vvv -s e0:03.1 > $D/f$f.pcie_clara_rp
    ssh -n $R "sudo lspci -vvv -s c1:00.0" > $D/f$f.pcie_rose_u280
    ssh -n $R "sudo lspci -vvv -s c0:01.1" > $D/f$f.pcie_rose_rp
    for r in 1 2; do
        O=$D/f${f}r$r
        mkdir -p $O
        sudo $CSR > $O/csr0_clara 2>&1; ssh -n $R "sudo $CSR" > $O/csr0_rose 2>&1
        OUT=$O PORT=$port SX= CX= bash /home/harshanavkis/loom-experiments/bidir/loom_bidir.sh > $O/summary 2>&1
        port=$((port + 4))
        sudo $CSR > $O/csr1_clara 2>&1; ssh -n $R "sudo $CSR" > $O/csr1_rose 2>&1
        echo "f$f r$r done $(date -u +%T)"
    done
done
echo "FLASHVAR DONE $(date -u +%FT%TZ)"
