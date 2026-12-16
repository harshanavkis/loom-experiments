#!/usr/bin/env bash
# gpu_loom for the GPU server, compiled on hacc-build-01 (ROCm 6.3.3, which hacc-gpu-u55c-01 has too) -> $ST
C=/scratch/harshanavkis/loom-proj/Coyote; ST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; S=${S:-hacc-build-01}; O="-o BatchMode=yes -o ConnectTimeout=20"; mkdir -p $ST
W=/tmp/hunnibhavi_gpu; ssh $O $S "rm -rf $W; mkdir -m 700 $W" 2>/dev/null || { echo "BUILD FAILED: no login on $S"; exit 1; }
{ tar -C $C --exclude='build*' --exclude='*.pre_*' -cf - sw examples/loom_switch/sw/src/loom_switch.hpp; } | ssh $O $S "tar -C $W -xf -" 2>/dev/null; scp -q $O "$(dirname "$0")"/*.{cpp,hpp} $S:$W/ 2>/dev/null
timeout 300 ssh $O $S "cd $W && R=/opt/rocm-6.3.3; g++ -O2 -std=c++17 -march=znver2 -mavx -fPIC -shared -Isw/include -o libcoyote.so -DEN_AVX sw/src/cThread.cpp -lpthread -lrt > lib.log 2>&1; echo \"lib rc \$?\"; grep -E 'error' lib.log | head
  \$R/bin/hipcc --offload-arch=gfx90a -O2 -std=c++17 -march=znver2 -DEN_AVX -Isw/include -Iexamples/loom_switch/sw/src -I\$R/include gpu_loom.cpp -o gpu_loom -L. -lcoyote -L\$R/lib -lhsa-runtime64 -lpthread > hip.log 2>&1; echo \"hip rc \$?\"; grep -E 'error|undefined' hip.log | head -20
  \$R/bin/hipcc --offload-arch=gfx90a -O2 -std=c++17 -march=znver2 -DEN_AVX -Isw/include -Iexamples/loom_switch/sw/src -I\$R/include gpu_net.cpp -o gpu_net -L. -lcoyote -L\$R/lib -lhsa-runtime64 -lpthread > net.log 2>&1; echo \"net rc \$?\"; grep -E 'error|undefined' net.log | head -20
  \$R/bin/hipcc --offload-arch=gfx90a -O2 -std=c++17 -march=znver2 -DEN_AVX -Isw/include -Iexamples/loom_switch/sw/src -I\$R/include gpu_pp.cpp -o gpu_pp -L. -lcoyote -L\$R/lib -lhsa-runtime64 -lpthread > pp.log 2>&1; echo \"pp rc \$?\"; grep -E 'error|undefined' pp.log | head -20
  g++ -O2 -std=c++17 -march=znver2 -DEN_AVX -Isw/include -Iexamples/loom_switch/sw/src gpu_net_peer.cpp -o gpu_net_peer -L. -lcoyote -lpthread > peer.log 2>&1; echo \"peer rc \$?\"; grep -E 'error|undefined' peer.log | head; ls -l gpu_loom gpu_net gpu_net_peer libcoyote.so" 2>/dev/null
scp -q $O "$S:$W/gpu_loom" "$S:$W/gpu_net" "$S:$W/gpu_pp" "$S:$W/gpu_net_peer" "$S:$W/libcoyote.so" $ST/ 2>/dev/null && echo "BUILD OK $ST"; ssh $O $S "rm -rf $W" 2>/dev/null
