#!/usr/bin/env bash
# One folder with everything the Jigsaw-on-Loom VM needs on a HACC server (Ubuntu 22.04, no /nix, no root): the testbed's
# QEMU 10.2.4, loom_vfu, remote_ptdma, every library and the dynamic loaders they use, QEMU's firmware, the guest kernel
# and initramfs. Run on clara. The programs' loader path is absolute, so the folder only works at $DEST.
#   make_vm_bundle.sh      -> $OUT (default /scratch/harshanavkis/loom-proj/hacc-vm), copy it to $DEST on the server
set -euo pipefail
C=${C:-/scratch/harshanavkis/loom-proj/Coyote}; OUT=${OUT:-/scratch/harshanavkis/loom-proj/hacc-vm}
DEST=${DEST:-/tmp/hunnibhavi_vm}; MARCH=${MARCH:-znver2}        # hacc-u55c: EPYC 7302P (Zen 2); Zen 3 runs it too
KERNEL=${KERNEL:-/nix/store/9a4c50ars2xirjdncnk198za96zf0wbh-linux-6.18.63/bzImage}
QEMU=$(dirname "$(dirname "$(readlink -f "$(command -v qemu-system-x86_64)")")")
B=$(mktemp -d /scratch/harshanavkis/loom-proj/hacc-vm-build.XXXX); trap 'rm -rf "$B"' EXIT

echo "== our programs, -march=$MARCH"
mkdir -p $B/src/examples/loom_switch; cd $C
tar -cf - --exclude='build*' --exclude='*.pre_*' sw examples/loom_switch/sw examples/loom_switch/jigsaw/sw examples/loom_switch/ptdma | tar -C $B/src -xf -
grep -q 'add_compile_options("-march=native")' $B/src/sw/CMakeLists.txt
sed -i "s/-march=native/-march=$MARCH/" $B/src/sw/CMakeLists.txt
mkdir $B/build; cd $B/build
nix-shell $C/shell.nix --run "cmake $B/src/examples/loom_switch/jigsaw/sw > cmake.log 2>&1 && make -j16 remote_ptdma loom_vfu > make.log 2>&1" || { tail -20 make.log cmake.log; exit 1; }

rm -rf $OUT; mkdir -p $OUT/bin $OUT/guest $OUT/share
PATCHELF=$(nix-build '<nixpkgs>' -A patchelf --no-out-link)/bin/patchelf
real() { local f=$1 d; d=$(dirname $f)/.$(basename $f)-wrapped; [ -e $d ] && echo $d || echo $f; }   # past nix's wrapper
add() {   # add <program> <name>: the program, with its own lib folder (the programs use different glibcs)
    local p=$1 n=$2 l=$OUT/lib/$2 i; mkdir -p $l
    install -m 755 $p $OUT/bin/$n
    i=$($PATCHELF --print-interpreter $p); cp -L $i $l/ld.so
    LD_LIBRARY_PATH=$B/build/coyote ldd $p | awk '$2 == "=>" && $3 ~ /^\// && $1 !~ /ld-linux/ {print $1, $3}' | while read -r so f; do cp -L $f $l/$so; done
    ! LD_LIBRARY_PATH=$B/build/coyote ldd $p | grep 'not found'
    chmod -R u+w $l
    # libraries named by their full /nix path (no "=>" in ldd): copied, and the references to them made plain names
    LD_LIBRARY_PATH=$B/build/coyote ldd $p | awk '$1 ~ /^\/nix/ && $2 != "=>" && $1 !~ /ld-linux/ {print $1}' | while read -r f; do
        cp -L $f $l/$(basename $f); chmod u+w $l/$(basename $f)
        for so in $OUT/bin/$n $l/*.so*; do
            case $so in */ld.so|*/libc.so*) continue ;; esac
            if $PATCHELF --print-needed $so | grep -qxF $f; then $PATCHELF --replace-needed $f $(basename $f) $so; fi; done
    done
    $PATCHELF --set-interpreter $DEST/lib/$n/ld.so --force-rpath --set-rpath $DEST/lib/$n $OUT/bin/$n
    for so in $l/*.so*; do case $so in */ld.so|*/libc.so*) ;; *) $PATCHELF --force-rpath --set-rpath $DEST/lib/$n $so ;; esac; done
}
echo "== folder $OUT (for $DEST)"
add $B/build/loom_vfu loom_vfu; add $B/build/remote_ptdma remote_ptdma; add "$(real $QEMU/bin/qemu-system-x86_64)" qemu-system-x86_64
# QEMU's SDL2 loads SDL3 by name at run time, so ldd does not list it (without it QEMU aborts, even with -display none)
SDL3=$(nix-store -qR $QEMU | while read -r d; do ls $d/lib/libSDL3.so.0 2>/dev/null || true; done | head -1); [ -n "$SDL3" ]
L=$OUT/lib/qemu-system-x86_64
{ echo "libSDL3.so.0 $SDL3"; ldd $SDL3 | awk '$2 == "=>" && $3 ~ /^\// && $1 !~ /ld-linux/ {print $1, $3}'; } | while read -r so f; do
    [ -e $L/$so ] && continue; cp -L $f $L/$so; chmod u+w $L/$so; $PATCHELF --force-rpath --set-rpath $DEST/lib/qemu-system-x86_64 $L/$so; done
mkdir $OUT/share/qemu; cp -L $QEMU/share/qemu/{bios-256k.bin,kvmvapic.bin,linuxboot_dma.bin,pvh.bin,efi-virtio.rom,vgabios-stdvga.bin} $OUT/share/qemu/
cp -L $KERNEL $OUT/guest/bzImage; cp -L $C/examples/loom_switch/jigsaw/vm/out/initrd.cpio.gz $OUT/guest/
chmod -R u+w $OUT
{ git -C $C log -1 --format='Coyote %h %s'; echo "QEMU $QEMU"; echo "kernel $KERNEL"; echo "march $MARCH"; echo "dest $DEST"; } > $OUT/VERSION
(cd $OUT && find . -type f ! -name MD5 -exec md5sum {} + | sort -k2 > MD5); cat $OUT/VERSION; du -sh $OUT; echo "BUNDLE DONE"
