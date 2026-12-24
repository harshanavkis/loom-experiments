#!/usr/bin/env bash
# The GPU programs (Coyote examples/loom_switch/gpu) and loom_bytes for HACC's servers, compiled on hacc-build-01 (ROCm 6.3.3, which hacc-gpu-u55c-01 has too) -> $ST
C=/scratch/harshanavkis/loom-proj/Coyote; ST=${ST:-/scratch/harshanavkis/loom-proj/hacc-gpu-stage}; S=${S:-hacc-build-01}; O="-o BatchMode=yes -o ConnectTimeout=20"; mkdir -p $ST
ssh $O $S "rm -rf /tmp/hunnibhavi_gpu; mkdir -m 700 /tmp/hunnibhavi_gpu" 2>/dev/null || { echo "BUILD FAILED: no login on $S"; exit 1; }
tar -C $C --exclude='build*' --exclude='*.pre_*' -cf - sw examples/loom_switch/gpu examples/loom_switch/sw/src/{loom_switch.hpp,loom_bytes.cpp,uwin_pingpong.cpp} | ssh $O $S "tar -C /tmp/hunnibhavi_gpu -xf -" 2>/dev/null
timeout 400 ssh $O $S "cd /tmp/hunnibhavi_gpu/examples/loom_switch/gpu && make -j8 ROCM=/opt/rocm-6.3.3 MARCH=znver2 OUT=out > make.log 2>&1; echo \"make rc \$?\"; grep -E ' error|undefined|\*\*\*' make.log | head -20
  g++ -O2 -std=c++17 -march=znver2 -DEN_AVX -I../../../sw/include -I../sw/src ../sw/src/loom_bytes.cpp -o out/loom_bytes_v -Lout -lcoyote -lpthread > bytes.log 2>&1; echo \"bytes rc \$?\"; grep -E ' error|undefined' bytes.log | head
  g++ -O2 -std=c++17 -march=znver2 -DEN_AVX -I../../../sw/include -I../sw/src ../sw/src/uwin_pingpong.cpp -o out/uwin_pingpong_v -Lout -lcoyote -lpthread > pp.log 2>&1; echo \"pingpong rc \$?\"; grep -E ' error|undefined' pp.log | head; ls out | tr '\n' ' '" 2>/dev/null
N=$(mktemp -d); scp -q $O "$S:/tmp/hunnibhavi_gpu/examples/loom_switch/gpu/out/*" $N/ 2>/dev/null; ssh $O $S "rm -rf /tmp/hunnibhavi_gpu" 2>/dev/null
[ "$(ls $N | wc -l)" = 18 ] && mv -f $N/* $ST/ && echo "BUILD OK $ST" || { echo "BUILD FAILED: $(ls $N | wc -l) of 18 files (in $N), stage unchanged"; exit 1; }
