#!/usr/bin/env bash
# PyTorch for AMD GPUs in a folder of its own on HACC's shared scratch (the GPU server mounts it too): a Python environment, nothing installed on the servers.
#   bash install.sh        (tmux on clara; needs no booking)      VER= another version, S= another server
set -uo pipefail
S=${S:-hacc-build-01}; D=/pub/scratch/hunnibhavi/loom-torch; VER=${VER:-2.7.1+rocm6.3}; O="-n -o BatchMode=yes -o ConnectTimeout=20"
ssh $O $S "mkdir -p -m 700 /pub/scratch/hunnibhavi && mkdir -p $D && cd $D && python3 -m venv venv && export TMPDIR=$D/tmp && mkdir -p \$TMPDIR &&
  venv/bin/pip install --no-cache-dir --progress-bar off numpy && venv/bin/pip install --no-cache-dir --progress-bar off --index-url https://download.pytorch.org/whl/rocm6.3 'torch==$VER'; echo \"pip rc \$?\"
  rm -rf \$TMPDIR; du -sh venv; venv/bin/pip list 2>/dev/null" 2>&1 | grep -vE '^\||^\+-'
echo "TORCH INSTALL END"
