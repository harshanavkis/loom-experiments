#!/usr/bin/env bash
# The two Loom drivers for HACC (kernel 6.8.0-149), one per card: loom_coyote.ko (/dev/loom_fpga_0_*) and loom_coyoteb.ko (/dev/loom_fpgab_0_*), load each with
# slot=<dddd:bb:dd.f>. Source: Coyote/driver on clara (INST=, slot=); compiled on a HACC server with the headers (S, default hacc-build-01), result on clara in $OUT
C=/scratch/harshanavkis/loom-proj/Coyote/driver; OUT=${OUT:-/scratch/harshanavkis/loom-proj/hacc-two}; S=${S:-hacc-build-01}; B=/tmp/hunnibhavi_drv; O="-o BatchMode=yes -o ConnectTimeout=20"
ssh $O $S "rm -rf $B; mkdir -m 700 $B" 2> /dev/null || { echo "BUILD FAILED: no login on $S"; exit 1; }
tar -C $C -cf - Makefile src include | ssh $O $S "tar -C $B -xf -" 2> /dev/null
ssh -n $O $S "cd $B && for i in '' b; do make DMA=qdma INST=\$i KERNELDIR=/lib/modules/6.8.0-149-generic/build BUILD_DIR=$B/out\$i > make\$i.log 2>&1; echo \"INST='\$i' rc \$?\"; grep -E error make\$i.log | head -5; done" 2> /dev/null
mkdir -p $OUT; scp -q $O $S:$B/out/loom_coyote.ko $S:$B/outb/loom_coyoteb.ko $OUT/ 2> /dev/null && md5sum $OUT/*.ko && echo "BUILD OK $OUT"; ssh -n $O $S "rm -rf $B" 2> /dev/null
git -C $C diff HEAD -- . > "$(dirname "$0")/one_driver_per_card.patch"; [ -s "$(dirname "$0")/one_driver_per_card.patch" ] || git -C $C log -1 --format='in Coyote: %h %s' -- src/coyote_driver.c > "$(dirname "$0")/one_driver_per_card.patch"
