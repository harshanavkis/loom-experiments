#!/usr/bin/env bash
# Put steve's H200 back after the passthrough test (idempotent): off vfio-pci, BAR2 back to 256 GiB, on nvidia,
# nvidia-smi checked, the paused queue runner(s) resumed (pids in ~/loom-experiments/gpu-guest-src/paused_pids).
set -u
B=0000:15:00.0; D=/sys/bus/pci/devices/$B; P=$HOME/loom-experiments/gpu-guest-src/paused_pids
drv() { basename "$(readlink $D/driver 2>/dev/null)" 2>/dev/null; }
bar2() { r=$(sed -n 3p $D/resource); echo $(( ($(echo $r | cut -d' ' -f2) - $(echo $r | cut -d' ' -f1) + 1) >> 30 )); }
pgrep -x qemu-system-x86 > /dev/null && pgrep -af qemu | grep -q jiggpu && { echo "restore: the GPU guest is still running"; exit 1; }
[ "$(drv)" = vfio-pci ] && echo $B | sudo tee $D/driver/unbind > /dev/null
echo | sudo tee $D/driver_override > /dev/null
if [ "$(bar2)" != 256 ] && [ -z "$(drv)" ]; then
    echo 18 | sudo tee $D/resource2_resize > /dev/null && echo "restore: BAR2 resized back to $(bar2) GiB" || echo "restore: BAR2 RESIZE BACK FAILED ($(bar2) GiB)"
fi
[ -z "$(drv)" ] && echo $B | sudo tee /sys/bus/pci/drivers_probe > /dev/null
sleep 2
echo "restore: $B on $(drv), BAR2 $(bar2) GiB"
nvidia-smi --query-gpu=name,pci.bus_id,memory.used,memory.total --format=csv,noheader || echo "restore: NVIDIA-SMI FAILED"
if [ -f $P ]; then
    for p in $(cat $P); do sudo kill -CONT $p 2>/dev/null && echo "restore: resumed $p ($(ps -o stat=,args= -p $p | cut -c1-60))"; done
    rm -f $P
fi
