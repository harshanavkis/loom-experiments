#!/usr/bin/env bash
# RCCL 2.21.5 (rocm-6.3.3) with ONE line changed for Loom: on MI210 (__GFX9__) postPeer fences with __threadfence_system() instead of __threadfence(), so the data is
# written out of the GPU's L2 before RCCL's flag (Loom's window is mapped cached on Linux 6.8; RCCL assumes uncached peer memory). Built for gfx90a only on hacc-build-01.
set -uo pipefail
S=${S:-hacc-build-01}; D=/pub/scratch/hunnibhavi/loom-rccl; O="-n -o BatchMode=yes -o ConnectTimeout=20"
ssh $O $S "set -e; mkdir -p $D && cd $D && rm -rf rccl && git clone -q --depth 1 -b rocm-6.3.3 https://github.com/ROCm/rccl && cd rccl
  python3 - <<'PY'
p = 'src/device/prims_simple.h'; s = open(p).read()
a = '''    if (Send && (flags & RolePostSend) && dataStored)
#ifdef __GFX9__
    __threadfence();
#else'''
assert s.count(a) == 1, 'postPeer not found'
open(p, 'w').write(s.replace(a, a.replace('    __threadfence();', '    __threadfence_system();      // Loom: peer memory may be cached in L2')))
PY
  git diff --stat; git diff | head -20
  mkdir -p build && cd build && CXX=/opt/rocm-6.3.3/bin/hipcc cmake -DCMAKE_PREFIX_PATH=/opt/rocm-6.3.3 -DGPU_TARGETS=gfx90a -DAMDGPU_TARGETS=gfx90a -DBUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=Release .. > cmake.log 2>&1; echo cmake rc \$?
  nice make -j40 > make.log 2>&1; echo make rc \$?; tail -3 make.log; ls -la librccl.so* 2>/dev/null" 2>&1 | grep -vE '^\||^\+-'
echo "RCCL FENCE BUILD END"
