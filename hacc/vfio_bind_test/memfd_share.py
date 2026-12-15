# A huge-page memory file without a mount, opened by a second process through /proc (as QEMU's mem-path would be); normal user
import ctypes, mmap, os, subprocess, sys
shift = int(sys.argv[1]); size = 1 << shift
fd = ctypes.CDLL(None, use_errno=True).memfd_create(b"vm_ram", 0x4 | (shift << 26))   # MFD_HUGETLB | page size
if fd < 0: sys.exit("memfd_create failed: " + os.strerror(ctypes.get_errno()))
os.ftruncate(fd, size); m = mmap.mmap(fd, size); m[:5] = b"hello"
child = "import mmap,os,sys; f=os.open(sys.argv[1],os.O_RDWR); m=mmap.mmap(f,int(sys.argv[2])); r=m[:5]; m[8:13]=b'world'; print('second process read', r)"
print(subprocess.run([sys.executable, "-c", child, f"/proc/{os.getpid()}/fd/{fd}", str(size)], capture_output=True, text=True))
print("MEMFD", "PASS" if m[8:13] == b"world" else "FAIL", f"({size >> 20} MiB page, uid {os.getuid()})")
