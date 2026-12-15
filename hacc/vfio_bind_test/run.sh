#!/usr/bin/env bash
# vfio-bind on rose's PTDMA e9:00.2: dmatest before, bind, copies as a normal user, restore, dmatest after.
H=rose.dos.cit.tum.de; cd "$(dirname "$0")"; timeout 200 nix-shell -p gcc glibc.static --run 'g++ -O2 -static -o vfio_copy vfio_copy.cpp' 2>&1 | grep -E 'error|cannot find' | head; [ -x vfio_copy ] || { echo "BUILD FAILED"; exit 1; }
timeout 200 ssh -o BatchMode=yes $H "bash -s" <<EOS
cd $PWD; B=0000:e9:00.2; D=/sys/bus/pci/devices/\$B; M=\$(sudo dmesg | tail -1 | cut -d']' -f1 | tr -d '[ ')
st() { echo "\$1: driver \$(basename \$(readlink \$D/driver)) reset [\$(cat \$D/reset_method)] override [\$(cat \$D/driver_override)] DevCtl2 \$(sudo setpci -s \$B CAP_EXP+28.w) channel \$(ls \$D/dma 2>/dev/null)"; }
dt() { sudo modprobe dmatest; for kv in channel=\$(ls \$D/dma | head -1) iterations=200 timeout=2000; do echo \${kv#*=} | sudo tee /sys/module/dmatest/parameters/\${kv%%=*} > /dev/null; done; echo 1 | sudo tee /sys/module/dmatest/parameters/run > /dev/null; timeout 30 cat /sys/module/dmatest/parameters/wait > /dev/null; sleep 3; echo "dmatest \$1: \$(sudo dmesg | grep 'dmatest.*summary' | tail -1 | cut -d: -f2-)"; sudo modprobe -r dmatest; }
st before; dt before
sudo install -o root -g root -m 755 ../vfio-bind /tmp/vfio-bind
sudo bash /tmp/vfio-bind \$B vfio; echo "bind rc \$?"; st bound
echo "config copy as a user: \$(cat /run/vfio-config.\$B | wc -c) bytes"
G=/dev/vfio/\$(basename \$(readlink \$D/iommu_group)); ls -l \$G; sudo chown root:\$(id -g) \$G; sudo chmod 660 \$G   # what the udev rule does
echo "copy test as uid \$(id -u), memlock \$(ulimit -l) KiB"; timeout 60 ./vfio_copy \$B
sudo bash /tmp/vfio-bind \$B vfio; echo "bind again rc \$?"
sudo bash /tmp/vfio-bind \$B restore; echo "restore rc \$?"; st restored; dt after
ls /run/vfio-config.* /run/vfio-bind.* 2>/dev/null; sudo rm -f /tmp/vfio-bind
echo "memfd: 1 GiB pages free \$(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/free_hugepages), 2 MiB free \$(cat /sys/kernel/mm/hugepages/hugepages-2048kB/free_hugepages)"
NR=/sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages; N0=\$(cat \$NR); echo \$((N0 + 1)) | sudo tee \$NR > /dev/null   # one 1 GiB page for the memfd test, given back below
for s in 21 30; do python3 memfd_share.py \$s 2>&1 | tail -2; done
echo \$N0 | sudo tee \$NR > /dev/null; echo "1 GiB pages reserved again: \$(cat \$NR) (before: \$N0)"
echo "kernel errors:"; sudo dmesg | awk -v m=\$M '{t=\$0; sub(/^\[ */,"",t); sub(/\].*/,"",t); if (t+0 > m+0) print}' | grep -iE 'AMD-Vi|IO_PAGE|AER|e9:00.2|error|BUG|Oops' | tail
EOS
echo "RUN DONE"
