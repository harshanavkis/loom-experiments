#!/usr/bin/env bash
# The driver of Coyote's HEAD for the kernel the server runs, one module per card (INST), compiled on the server itself (~10 s) -> loom-proj/hacc-area-k<kernel> (LBL= another name); prints the folder's name in the last line
C=/scratch/harshanavkis/loom-proj/Coyote; S=${S:-hacc-gpu-u55c-01}; O="-o BatchMode=yes -o ConnectTimeout=20"; D=/tmp/hunnibhavi_drv
[ -z "$(git -C $C status --short driver | grep -v '^??')" ] || echo "WARNING: uncommitted driver changes"
K=$(ssh -n $O $S 'uname -r' 2> /dev/null | tail -1); [ -n "$K" ] || { echo "DRIVER BUILD FAILED: no login on $S"; exit 1; }
git -C $C archive HEAD driver | ssh $O $S "rm -rf $D; mkdir -m 700 $D; tar -C $D -xf -" 2> /dev/null
ssh -n $O $S "cd $D/driver && for i in '' b; do make TARGET_PLATFORM=ultrascale_plus DMA=qdma INST=\$i KERNELDIR=/lib/modules/$K/build > make\$i.log 2>&1; echo \"make INST=\$i rc \$?\"; grep -E 'error|\*\*\*' make\$i.log | head -5; done" 2> /dev/null
L=/scratch/harshanavkis/loom-proj/${LBL:-hacc-area}-k${K%-generic}; mkdir -p $L.new && scp -q $O $S:$D/driver/build_qdma/*.ko $L.new/ 2> /dev/null; ssh -n $O $S "rm -rf $D" 2> /dev/null
[ -s $L.new/loom_coyote.ko ] && [ -s $L.new/loom_coyoteb.ko ] || { echo "DRIVER BUILD FAILED"; exit 1; }
rm -rf $L && mv $L.new $L; git -C $C log -1 --format='%h %s' -- driver > $L/COMMIT; echo "DRIVER OK $L"
