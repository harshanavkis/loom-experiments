# rocSHMEM (rocm-systems projects/rocshmem) with ROCm 6.3.3's compiler, which lacks __scoped_atomic_thread_fence (2026-12-18).
# The same fence through __builtin_amdgcn_fence (which ROCm 6.3 has), scope by scope; the original stays when the compiler has the built-in.
#   python3 rocm63_fence.py <rocshmem source folder>
import sys
p = sys.argv[1] + '/src/atomic.hpp'; s = open(p).read()
old = '''__device__ __forceinline__ void threadfence() {
  __scoped_atomic_thread_fence(static_cast<int>(order), static_cast<int>(scope));
}'''
new = '''__device__ __forceinline__ void threadfence() {
#if __has_builtin(__scoped_atomic_thread_fence)
  __scoped_atomic_thread_fence(static_cast<int>(order), static_cast<int>(scope));
#else  // ROCm 6.3 (loom-experiments hacc/shmem/rocm63_fence.py): __builtin_amdgcn_fence takes the order and the scope only as literals
#define ROCSHMEM_FENCE63(S)                                                                         \\
  if constexpr (order == memory_order::acquire || order == memory_order::consume) __builtin_amdgcn_fence(__ATOMIC_ACQUIRE, S); \\
  else if constexpr (order == memory_order::release) __builtin_amdgcn_fence(__ATOMIC_RELEASE, S);                   \\
  else if constexpr (order == memory_order::acq_rel) __builtin_amdgcn_fence(__ATOMIC_ACQ_REL, S);                   \\
  else __builtin_amdgcn_fence(__ATOMIC_SEQ_CST, S);
  if constexpr (order == memory_order::relaxed) {
  } else if constexpr (scope == memory_scope::single) {
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
  } else if constexpr (scope == memory_scope::wavefront) {
    ROCSHMEM_FENCE63("wavefront")
  } else if constexpr (scope == memory_scope::workgroup) {
    ROCSHMEM_FENCE63("workgroup")
  } else if constexpr (scope == memory_scope::system) {
    ROCSHMEM_FENCE63("")
  } else {
    ROCSHMEM_FENCE63("agent")
  }
#undef ROCSHMEM_FENCE63
#endif
}'''
if new in s: print("already patched"); sys.exit(0)
import re
m = re.search(r'__device__ __forceinline__ void threadfence\(\) \{.*?\n\}', s, re.S)      # the original, or an earlier version of this patch
assert m, "threadfence not found"; old = m.group(0)
open(p, 'w').write(s.replace(old, new)); print("patched", p)
