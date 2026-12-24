# python3 pool_test.py, then g++ -std=c++17 -o /tmp/loom_pool_test /tmp/loom_pool_test.cpp and run it: # the block logic of libloom_rccl.so taken out of the source and run without a GPU: random allocations and frees against a stand-in for HIP
import re,subprocess,sys
src=open('/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/gpu/rccl/loom_rccl.cpp').read()
a=src.index('static size_t whole('); b=src.index('    { std::lock_guard<std::mutex> l(mu); auto it = exps.find(p);'); body=src[a:b]
body=body.replace('__builtin_return_address(0)','caller').replace('hipError_t hipMalloc(void **p, size_t n)','hipError_t xMalloc(void **p, size_t n)').replace('hipError_t hipExtMallocWithFlags(void **p, size_t n, unsigned int f)','hipError_t xExt(void **p, size_t n, unsigned int f)').replace('hipError_t hipFree(void *p)','hipError_t xFree(void *p)')
t='''#include <map>
#include <mutex>
#include <set>
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
typedef int hipError_t; enum { hipSuccess = 0, hipErrorOutOfMemory = 2 }; struct Dl_info { const char *dli_fname; }; static const char *who = "librccl.so.1"; static int caller_; static const void *caller = &caller_;
static int dladdr(const void *, Dl_info *i) { i->dli_fname = who; return 1; } static int hipGetDevice(int *d) { *d = 0; return 0; } static int hipDeviceSynchronize() { return 0; }
constexpr uint64_t SLOT = 16ULL << 20, CSLOT = 2ULL << 20; static std::map<uint8_t *, size_t> sys; static uint8_t *next = (uint8_t *)(1ULL << 40);
static int m0(void **p, size_t n) { *p = next; sys[next] = n; next += (n + 4095) / 4096 * 4096 + (32ULL << 20); return 0; } static int m1(void **p, size_t n, unsigned) { return m0(p, n); }
template <class F> F real(const char *n) { if constexpr (std::is_same_v<F, int (*)(void **, size_t)>) return m0; else return m1; }
'''+body+'''
    if (!sys.erase((uint8_t *) p)) { printf("FREE OF SOMETHING UNKNOWN %p\\n", p); exit(1); } return hipSuccess;
}
int main() { srand(1); struct A { uint8_t *p; size_t n; bool pool; }; std::vector<A> live; size_t peak = 0, bufs = 0, blocks = 0;
    for (int k = 0; k < 400000; k++) {
        if (live.size() < 60 && rand() % 100 < 55) { const bool rc = rand() % 4; who = rc ? "/opt/rocm/lib/librccl.so.1" : "/tmp/x/libloom_rccl.so"; const size_t n = rand() % 5 == 0 ? 1 + rand() % (40 << 20) : size_t(1 + rand() % 9) << 21; void *p; if ((rand() & 1) ? xMalloc(&p, n) : xExt(&p, n, 1)) return 1;
            const bool pool = subs.count(p); if (pool != (rc && n % CSLOT == 0 && n <= SLOT)) { printf("wrong choice\\n"); return 1; } uint8_t *u = (uint8_t *) p;
            for (auto &a : live) if (u < a.p + a.n && a.p < u + n) { printf("OVERLAP\\n"); return 1; }
            auto s = sys.upper_bound(u); if (s == sys.begin()) return 1; --s; if (u + n > s->first + s->second) { printf("OUTSIDE ITS BLOCK\\n"); return 1; } live.push_back({u, n, pool}); }
        else if (!live.empty()) { const size_t i = rand() % live.size(); if (xFree(live[i].p)) return 1; live[i] = live.back(); live.pop_back(); }
        size_t b = 0; for (auto &a : live) b += a.pool; if (blks.size() && b > bufs) bufs = b, blocks = blks.size(); }
    for (auto &a : live) xFree(a.p); printf("400000 steps, 0 overlaps; most buffers in blocks at once %zu in %zu blocks; left over: %zu blocks, %zu buffers, %zu allocations\\n", bufs, blocks, blks.size(), subs.size(), sys.size()); return blks.size() || subs.size() || sys.size(); }
'''
d='/tmp/loom_pool_test'; open(d+'.cpp','w').write(t)
