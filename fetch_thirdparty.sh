#!/usr/bin/env bash
# Fetch the third-party code these experiments use. None of it is modified, so it is not in this repo (owner 2026-10-29:
# "for the third party stuff, just write scripts to pull data; only if we make changes to it we should add it to our own
# repo"). Everything comes from one pinned nixpkgs revision or a pinned upstream commit.
#   NVSHMEM 3.6.5          -> nvshmem-3.6.5/          (nixpkgs cudaPackages.libnvshmem, copied out of the store as before)
#   perftest 26.07.7       -> perftest-build/src, perftest-cuda/src   (linux-rdma/perftest bae0736); build with
#                             perftest-cuda/build.sh and the steps in perftest-build/README.txt
#   nix GC roots           -> .gcroots/<name>, ncurses-gcroot, kernels/linux-7.2.6-dev-dev (rdma-core 62.0, numactl 2.0.18,
#                             ncurses 6.6, pciutils 3.15.0, mpich 5.0.1, libfabric 2.5.1, CUDA 12.9 cudart / cuBLAS,
#                             Linux 7.2.6 dev)
# Coyote (switch RTL, driver, tools) is our own repo: github.com/harshanavkis/Coyote (branches loom-v80 .. icrc-fast).
#   bash fetch_thirdparty.sh            (from the repo root; skips what exists)
set -euo pipefail
cd "$(dirname "$0")"
NIXPKGS=github:NixOS/nixpkgs/de40aa4cedb382be6f70a30c3c2c9a0c812b2fab
export NIXPKGS_ALLOW_UNFREE=1
build() { nix build --impure --out-link "$1" "$NIXPKGS#$2"; echo "$1 -> $(readlink "$1")"; }

# NVSHMEM 3.6.5 (binary distribution; copied out of the store so that NFS hosts do not fetch it again)
if [ ! -d nvshmem-3.6.5 ]; then
    P=$(nix build --impure --no-link --print-out-paths "$NIXPKGS#cudaPackages.libnvshmem" | head -1)
    cp -rL "$P" nvshmem-3.6.5 && chmod -R u+w nvshmem-3.6.5
fi

# perftest 26.07.7 (unmodified upstream), two build trees: E810 / CX-7 runs and the CUDA (dma-buf) build
for d in perftest-build perftest-cuda; do
    [ -d $d/src ] || { git clone -q https://github.com/linux-rdma/perftest.git $d/src && git -C $d/src checkout -q bae0736; }
done

# nix GC roots
mkdir -p .gcroots kernels
for a in rdma-core numactl pciutils mpich libfabric cudaPackages.cuda_cudart cudaPackages.libcublas; do
    build .gcroots/${a#cudaPackages.} $a
done
build ncurses-gcroot ncurses
build kernels/linux-7.2.6-dev-dev linuxPackages_7_2.kernel.dev
N=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18   # the path the run scripts call (N="... numactl -C 32-35 -m 1")
[ "$(readlink .gcroots/numactl)" = $N ] || echo "WARNING: numactl is $(readlink .gcroots/numactl), the run scripts call $N"
echo "FETCH DONE"
