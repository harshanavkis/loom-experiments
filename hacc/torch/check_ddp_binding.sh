#!/usr/bin/env bash
# No booking, no GPU: does libloom_ddp.so (the DDP hook's library, torch_check.py TORCH_HOOK=loom), loaded with ctypes into PyTorch's Python, use PyTorch's own HIP and
# HSA runtime, so that there is ONE copy of each in the process (a stream of PyTorch's handed to the library must belong to the same HIP)?
#   bash check_ddp_binding.sh       on hacc-build-01; every symbol bound at load (LD_BIND_NOW), the loader says to which library (LD_DEBUG). Library path as gpu_pair_run.sh torch_hook
set -uo pipefail
S=${S:-hacc-build-01}; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; D=/pub/scratch/hunnibhavi/loom-torch; W=$D/ddpbind; O="-o BatchMode=yes -o ConnectTimeout=20"
ssh -n $O $S "mkdir -p $W" 2>/dev/null; scp -q $O $GST/{libloom_ddp.so,libcoyote.so} $S:$W/ 2>/dev/null || { echo "no copy"; exit 1; }
ssh $O $S "D=$D W=$W bash -s" 2>/dev/null <<'IN' | grep -vE '^\||^\+-'
T=$D/venv/lib/python3.10/site-packages/torch/lib
mkdir -p $W/one; ln -sfn $T/libamdhip64.so $W/one/libamdhip64.so.6; ln -sfn $T/libhsa-runtime64.so $W/one/libhsa-runtime64.so.1
ln -sfn $T/librocm_smi64.so $W/one/librocm_smi64.so.7; ln -sfn $T/librocprofiler-register.so $W/one/librocprofiler-register.so.0
rm -f $W/dbg.*; env LD_LIBRARY_PATH=$W:$W/one:$T LD_BIND_NOW=1 LD_DEBUG=bindings LD_DEBUG_OUTPUT=$W/dbg timeout 300 $D/venv/bin/python -c '
import ctypes, os, torch
l = ctypes.CDLL(os.environ["W"] + "/libloom_ddp.so")
print("    functions:", all(hasattr(l, f) for f in ("loom_ddp_init", "loom_ddp_sum", "loom_ddp_check", "loom_ddp_counts", "loom_ddp_stop")))
m = {x.split()[-1] for x in open("/proc/self/maps") if ".so" in x}
for k in ("libamdhip64", "libhsa-runtime64", "libloom_ddp", "libcoyote"): print("   ", k, sorted(x for x in m if "/" + k in x))' 2>&1 | sed "s#$T#TORCH#g; s#$D#D#g"
echo "    what libloom_ddp.so gets from where:"; cat $W/dbg.* | grep -E "binding file [^ ]*libloom_ddp[^ ]* .*symbol .(hip[A-Za-z]*|__hip[A-Za-z]*|hsa_[a-z_]*)'" |
    sed -E "s/.*binding file ([^ ]*) \[0\] to ([^ ]*) \[0\]: normal symbol .([A-Za-z_]*)'.*/\3 -> \2/; s#$T#TORCH#; s#$W/one#ONE#" | sort -u | awk '{ print "     ", $0 }'
rm -rf $W
IN
