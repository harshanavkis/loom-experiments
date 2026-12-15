#!/usr/bin/env bash
# The VM folder in an Ubuntu 22.04 container without /nix, as a normal user with /dev/kvm: the programs start, and QEMU
# boots the guest (1 GiB RAM, no Loom device). No card is used.
OUT=${OUT:-/scratch/harshanavkis/loom-proj/hacc-vm}; DEST=/tmp/hunnibhavi_vm
timeout 150 docker run --rm --network none --user $(id -u):$(stat -c %g /dev/kvm) --device /dev/kvm -v $OUT:$DEST:ro ubuntu:22.04 bash -c '
W='$DEST'; grep PRETTY /etc/os-release; id -u; ls -d /nix 2>&1; cd $W && md5sum -c --quiet MD5 && echo "files ok"
for b in bin/*; do ldd $b 2>&1 | grep -E "not found" && echo "MISSING in $b"; done
$W/bin/loom_vfu 2>&1 | head -2; $W/bin/remote_ptdma 2>&1 | head -2
$W/bin/qemu-system-x86_64 --version | head -1; $W/bin/qemu-system-x86_64 -L $W/share/qemu -device help | grep vfio-user-pci
timeout 90 $W/bin/qemu-system-x86_64 -L $W/share/qemu -name loomvm -nodefaults -display none -no-reboot -machine q35,accel=kvm,memory-backend=mem,max-ram-below-4g=2G -cpu host -smp 2 -m 1024M \
   -object memory-backend-memfd,id=mem,size=1024M,share=on -kernel $W/guest/bzImage -initrd $W/guest/initrd.cpio.gz -serial stdio -append "console=ttyS0 panic=-1 jig=lspci" > /tmp/guest.log 2>&1; echo "qemu rc $?"; grep -E "guest:|Kernel panic|rror" /tmp/guest.log | head -14
grep -q "guest: done" /tmp/guest.log && echo "BUNDLE TEST PASS" || { tail -5 /tmp/guest.log; echo "BUNDLE TEST FAIL"; }'
