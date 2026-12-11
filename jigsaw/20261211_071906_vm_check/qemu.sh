exec timeout 3600 qemu-system-x86_64 -name loomvm -nodefaults -display none -no-reboot \
  -machine q35,accel=kvm,memory-backend=mem,max-ram-below-4g=2G -cpu host,host-phys-bits=on -smp 16 -m 49152M \
  -object memory-backend-file,id=mem,size=49152M,mem-path=/dev/hugepages1G/loom_vm_ram,share=on \
  -device '{"driver":"vfio-user-pci","rombar":0,"socket":{"type":"unix","path":"/tmp/loom_vfu.sock"}}' \
  -kernel /nix/store/9a4c50ars2xirjdncnk198za96zf0wbh-linux-6.18.63/bzImage -initrd /scratch/harshanavkis/hvub-gpu-guest/initrd.cpio.gz -global q35-pcihost.pci-hole64-size=256G -drive file=/scratch/harshanavkis/hvub-gpu-guest/root.img,if=virtio,format=raw,snapshot=on -serial stdio \
  -append "console=ttyS0 panic=-1 jig=check"
