exec timeout 900 qemu-system-x86_64 -name loomvm -nodefaults -display none -no-reboot \
  -machine q35,accel=kvm,memory-backend=mem,max-ram-below-4g=2G -cpu host -smp 2 -m 49152M \
  -object memory-backend-file,id=mem,size=49152M,mem-path=/dev/hugepages1G/loom_vm_ram,share=on \
  -device '{"driver":"vfio-user-pci","rombar":0,"socket":{"type":"unix","path":"/tmp/loom_vfu.sock"}}' \
  -kernel /nix/store/9a4c50ars2xirjdncnk198za96zf0wbh-linux-6.18.63/bzImage -initrd /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/vm/out/initrd.cpio.gz  -serial stdio \
  -append "console=ttyS0 panic=-1 jig=dmatest dt_iters=1000 dt_size=1048576 dt_threads=1"
