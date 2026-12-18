# 2026-12-18 15:45 CET, hacc-gpu-u55c-01: first try of GPU-initiated networking (rocSHMEM GDA) between the two MI210s through the ConnectX-5 Ex
rocSHMEM = rocm-systems 5a3e8f0 projects/rocshmem, GDA + mlx5 only (scripts/build_configs/gda_mlx5), gfx90a, built with ROCm 6.3.3 after two changes
(hacc/shmem/rocm63_fence.py: __scoped_atomic_thread_fence -> __builtin_amdgcn_fence; cmake -DROCSHMEM_NATIVE_LINK_JOBS=1: no --offload-jobs),
in /pub/scratch/hunnibhavi/loom-shmem/install. Run: mpirun -np 2, ROCSHMEM_BACKEND=gda ROCSHMEM_DISABLE_MIXED_IPC=1 ROCSHMEM_USE_IB_HCA=mlx5_0
ROCSHMEM_GDA_ENABLE_DMABUF=1 ROCSHMEM_GDA_OVERRIDE_NIC_FIRMWARE_CHECK=1, rocshmem_functional_tests -a PingPong -t 1 -w 1 -s 65536.
RESULT: both ranks stop at start-up: "Failed to lock memory pool ... 0x1000" (rocm_memory_lock_to_fine_grain, src/util.cpp:143), called from
src/gda/mlx5/backend_gda_mlx5.cpp:103 for qp.uar->reg_addr = the card's doorbell (BlueFlame) register page: ROCm 6.3.3 / Linux 6.8 do not map another device's
register page for the GPU (hsa_amd_memory_lock_to_pool). No packet sent; U55Cs untouched. ("XILINX_XRT must be set" and "Read -1, expected 4136" are noise.)
