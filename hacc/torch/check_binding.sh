#!/usr/bin/env bash
# No booking, no GPU: does PyTorch's own RCCL take hipIpc* / hipFree from our add-on, and is there only ONE copy of HIP and of the HSA runtime in the process?
# (2026-12-18: and does torch_check.py find the DDP hook's functions of the add-on?)
#   bash check_binding.sh       on hacc-build-01; every symbol is bound at start (LD_BIND_NOW) and the loader says to which library (LD_DEBUG)
set -uo pipefail
S=${S:-hacc-build-01}; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; D=/pub/scratch/hunnibhavi/loom-torch; W=$D/bindtest; O="-o BatchMode=yes -o ConnectTimeout=20"
ssh -n $O $S "mkdir -p $W" 2>/dev/null; scp -q $O $GST/{libloom_rccl.so,libcoyote.so} $S:$W/ 2>/dev/null || { echo "no copy"; exit 1; }
ssh $O $S "D=$D W=$W bash -s" 2>/dev/null <<'IN' | grep -vE '^\||^\+-'
T=$D/venv/lib/python3.10/site-packages/torch/lib
try() { # try <name> <library path> [preload]
    rm -f $W/dbg.*; env LD_LIBRARY_PATH=$2 LD_PRELOAD=${3:-} LD_BIND_NOW=1 LD_DEBUG=bindings,files LD_DEBUG_OUTPUT=$W/dbg timeout 300 $D/venv/bin/python -c '
import torch, torch.distributed as d
m = {l.split()[-1] for l in open("/proc/self/maps") if ".so" in l}
for k in ("libamdhip64", "libhsa-runtime64", "librccl", "libamd_comgr", "libloom_rccl", "libcoyote"): print("   ", k, sorted(x for x in m if "/" + k in x))
import ctypes; print("    DDP hook functions (TORCH_HOOK=loom) visible:", all(hasattr(ctypes.CDLL(None), f) for f in ("loom_ddp_init", "loom_ddp_sum", "loom_ddp_check", "loom_ddp_stop")))
print("    torch", torch.__version__, "RCCL", torch.cuda.nccl.version() if hasattr(torch.cuda, "nccl") else "", "nccl backend", d.is_nccl_available())' 2>&1 | sed "s#$T#TORCH#g; s#$D#D#g"
    echo "    who gets what from where:"; cat $W/dbg.* | grep -E "binding file [^ ]*(librccl|libtorch_hip|libc10_hip|libloom_rccl)[^ ]* .*symbol .(hipIpcGetMemHandle|hipIpcOpenMemHandle|hipIpcCloseMemHandle|hipFree|hipMalloc|hipLaunchKernel|hsa_amd_portable_export_dmabuf|hsa_init)'" |
        sed -E "s/.*binding file ([^ ]*) \[0\] to ([^ ]*) \[0\]: normal symbol .([A-Za-z_]*)'.*/\3: \1 -> \2/; s#[^ ]*/##g" | sort | uniq -c; rm -f $W/dbg.*; }
echo "== 1. PyTorch alone"; try alone ""
echo "== 2. with the add-on, HACC's ROCm in the library path"; try opt $W:/opt/rocm-6.3.3/lib $W/libloom_rccl.so
mkdir -p $W/one; ln -sfn $T/libamdhip64.so $W/one/libamdhip64.so.6; ln -sfn $T/libhsa-runtime64.so $W/one/libhsa-runtime64.so.1
echo "== 3. with the add-on, PyTorch's own HIP under the name the add-on asks for"; try one $W:$W/one:$T $W/libloom_rccl.so
rm -rf $W
IN
