#!/usr/bin/env bash
# The HACC VM folder and vm_pair.sh end to end on amy (VM) + rose (PTDMA e9:00.2). The cards keep the image they have (no JTAG).
cd ~/loom-experiments/hacc; A=amy.dos.cit.tum.de; R=rose.dos.cit.tum.de; KO=/scratch/harshanavkis/loom-proj/Coyote/driver/k6.18.63/loom_coyote_qdma.ko
export BDF=0000:e9:00.2 DEVIP=131.159.102.21; T=$(date -u +%Y%m%d_%H%M%S); L=~/loom-experiments/hacc/${T}_vm_pair_testbed; mkdir -p $L
load() {   # host ip mac: only if the card is ours and BAR4 has its address
    scp -q -o BatchMode=yes $KO $1:/tmp/hunnibhavi_loom_coyote.ko && timeout 60 ssh -o BatchMode=yes -n $1 "D=/sys/bus/pci/devices/0000:e1:00.0; read -r s e f < <(sed -n 5p \$D/resource)
      [ \$(cat \$D/device) = 0x913f ] && [ \$((e - s + 1)) = 274877906944 ] && [ ! -e \$D/driver ] && ! lsmod | grep -q ^loom_coyote || { echo \"LOAD REFUSED \$(hostname): \$(cat \$D/device) BAR4 \$s \$e\"; exit 1; }
      [ \$(modinfo -F vermagic /tmp/hunnibhavi_loom_coyote.ko | cut -d' ' -f1) = \$(uname -r) ] || { echo LOAD REFUSED kernel; exit 1; }
      sudo timeout 30 insmod /tmp/hunnibhavi_loom_coyote.ko ip_addr=0x$2 mac_addr=$3 && sleep 3; echo 12 | sudo tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null
      echo \"LOADED \$(hostname): \$(head -1 /sys/kernel/loom_sysfs_0/cyt_attr_ip) x\$(cat \$D/current_link_width) pages \$(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/free_hugepages) BUG \$(sudo dmesg | grep -c 'kernel BUG')\""
}
unload() { timeout 60 ssh -o BatchMode=yes -n $1 "lsmod | grep -q ^loom_coyote && sudo timeout 30 rmmod loom_coyote; echo 0 | sudo tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null; rm -f /tmp/hunnibhavi_loom_coyote.ko
      echo \"UNLOADED \$(hostname): modules \$(lsmod | grep -c ^loom_coyote), 1G pages \$(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages), e9 \$(basename \$(readlink /sys/bus/pci/devices/0000:e9:00.2/driver)), ours running \$(pgrep -u \$(id -u) -x 'loom_vfu|remote_ptdma|qemu-system-x86' | wc -l), \$(ls -d /tmp/hunnibhavi* 2>/dev/null | wc -l) files, BUG \$(sudo dmesg | grep -c 'kernel BUG')\""; }
if load $R 0a000003 000A350E24E6 | tee $L/load.log | grep . && load $A 0a000001 000A350E24D6 | tee -a $L/load.log | grep . && [ $(grep -c '^LOADED' $L/load.log) = 2 ]; then
    OUT=$L/copy bash vm_pair.sh copy $A $R && OUT=$L/check bash vm_pair.sh check $A $R && {
        OUT=$L/regs MODE=regs bash vm_pair.sh run $A $R
        OUT=$L/dmatest MODE=dmatest bash vm_pair.sh run $A $R
        OUT=$L/dmatest_1M_6G MODE=dmatest DT_SIZE=1048576 RAM_MB=6144 bash vm_pair.sh run $A $R; }
    OUT=$L/clean bash vm_pair.sh clean $A $R
fi
unload $A; unload $R; echo "FULL TEST END ($L)"
