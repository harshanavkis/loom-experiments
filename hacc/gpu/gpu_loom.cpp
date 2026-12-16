// An AMD GPU and Loom's window on one server, one U55C, windows routed locally (no network):
//   rocm      the GPU works at all: a kernel fills GPU memory, the CPU checks it
//   cpu2gpu   CPU stores -> window -> U55C -> GPU memory (the GPU buffer is the window's target)
//   gpu2host  a GPU kernel's stores -> window -> U55C -> host memory   (the GPU itself drives Loom)
//   gpu2gpu   a kernel on GPU 0 -> window -> U55C -> memory of GPU 1
//   register  which ways of giving the GPU the window work (dma-buf import, lock of the mapping, hipHostRegister IoMemory)
// Every word is checked. One mode per run: a GPU fault ends the process.     gpu_loom <mode> [bytes, default 1 MiB]
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <unistd.h>
#include <hip/hip_runtime.h>
#include <hsa/hsa.h>
#include <hsa/hsa_ext_amd.h>
#include <coyote/cThread.hpp>
#include "loom_switch.hpp"

using clk = std::chrono::steady_clock;
static double us(clk::time_point a, clk::time_point b) { return std::chrono::duration<double, std::micro>(b - a).count(); }
static uint64_t pat(uint64_t i, uint64_t s) { return (0x4c4f4f4d00000000ULL + s * 0x1000000000ULL) ^ (i * 0x9E3779B97F4A7C15ULL); }
#define HIP(x) do { hipError_t e_ = (x); if (e_ != hipSuccess) { printf("FAIL: %s: %s\n", #x, hipGetErrorString(e_)); exit(1); } } while (0)

__global__ void k_fill(volatile uint64_t *d, uint64_t words, uint64_t s) {          // one 8 B store per work-item
    const uint64_t n = uint64_t(blockDim.x) * gridDim.x;
    for (uint64_t i = uint64_t(blockIdx.x) * blockDim.x + threadIdx.x; i < words; i += n)
        d[i] = (0x4c4f4f4d00000000ULL + s * 0x1000000000ULL) ^ (i * 0x9E3779B97F4A7C15ULL);
}
__global__ void k_flag(volatile uint64_t *f, uint64_t v) { if (threadIdx.x == 0 && blockIdx.x == 0) *f = v; }

static std::vector<hsa_agent_t> gpus() {
    std::vector<hsa_agent_t> v;
    hsa_init();
    hsa_iterate_agents([](hsa_agent_t a, void *p) {
        hsa_device_type_t t; hsa_agent_get_info(a, HSA_AGENT_INFO_DEVICE, &t);
        if (t == HSA_DEVICE_TYPE_GPU) static_cast<std::vector<hsa_agent_t> *>(p)->push_back(a);
        return HSA_STATUS_SUCCESS; }, &v);
    return v;
}
static const char *hs(hsa_status_t s) { const char *m = "?"; hsa_status_string(s, &m); return m; }

// the window as the GPU sees it: Loom's driver exports it as a dma-buf, ROCm maps it for the agent
static volatile uint64_t *window_for_gpu(coyote::cThread &t, hsa_agent_t a, uint64_t len) {
    const int fd = t.exportDmabuf(EXPORT_REGION_UWIN, 0, len);
    size_t sz = 0, msz = 0; const void *meta = nullptr; void *p = nullptr;
    hsa_status_t s = hsa_amd_interop_map_buffer(1, &a, fd, 0, &sz, &p, &msz, &meta);
    printf("%s window as dma-buf -> GPU: %s, %zu bytes at %p\n", s == HSA_STATUS_SUCCESS ? "ok  " : "FAIL", hs(s), sz, p);
    return s == HSA_STATUS_SUCCESS ? static_cast<volatile uint64_t *>(p) : nullptr;
}
// GPU memory as a Loom target: exported by ROCm, mapped into the switch's MMU at its GPU address
static bool gpu_target(coyote::cThread &t, void *g, uint64_t len) {
    int fd = -1; uint64_t off = 0;
    hsa_status_t s = hsa_amd_portable_export_dmabuf(g, len, &fd, &off);
    if (s != HSA_STATUS_SUCCESS || off) { printf("FAIL: export of GPU memory: %s, offset %lu\n", hs(s), (unsigned long) off); return false; }
    t.importDmabuf(fd, g);
    printf("ok   GPU memory %p, %lu bytes mapped for Loom\n", g, (unsigned long) len);
    return true;
}
static uint64_t check(const uint64_t *d, uint64_t words, uint64_t s) {
    uint64_t bad = 0, first = 0;
    for (uint64_t i = 0; i < words; i++) if (d[i] != pat(i, s)) { if (!bad) first = i; bad++; }
    if (bad) printf("     first wrong word %lu: %016lx, expected %016lx\n", (unsigned long) first, (unsigned long) d[first], (unsigned long) pat(first, s));
    return bad;
}

int main(int argc, char **argv) {
    setvbuf(stdout, nullptr, _IOLBF, 0);
    const std::string mode = argc > 1 ? argv[1] : "";
    const uint64_t len = argc > 2 ? strtoull(argv[2], nullptr, 0) : 1ULL << 20, words = len / 8, PAGE = 4096;
    if (mode.empty() || len % PAGE || len > (8ULL << 20)) { printf("usage: gpu_loom rocm|cpu2gpu|gpu2host|gpu2gpu|register [bytes, 4 KiB..8 MiB]\n"); return 2; }
    int n = 0; HIP(hipGetDeviceCount(&n)); auto ag = gpus();
    printf("%s: %d GPU(s), %lu bytes\n", mode.c_str(), n, (unsigned long) len);
    HIP(hipSetDevice(0));
    std::vector<uint64_t> back(words, 0);
    uint64_t bad = 0; bool ok = true;
    const int B = 256, G = int(std::min<uint64_t>(words / B, 256));

    if (mode == "rocm") {
        uint64_t *g; HIP(hipMalloc(&g, len)); k_fill<<<G, B>>>(g, words, 1); HIP(hipDeviceSynchronize());
        HIP(hipMemcpy(back.data(), g, len, hipMemcpyDeviceToHost)); bad = check(back.data(), words, 1);
        printf("GPU LOOM %s (rocm, wrong words %lu)\n", bad ? "FAIL" : "PASS", (unsigned long) bad); return bad != 0;
    }
    coyote::cThread t(0, getpid());
    using namespace loom_switch;
    const uint32_t pid = t.getCtid();
    const uint64_t ulen = (len + PAGE + 0x1fffff) & ~0x1fffffULL;                  // data, then the flag's page
    volatile uint64_t *flag = static_cast<uint64_t *>(t.getMem({coyote::CoyoteAllocType::HPF, PAGE}));
    *flag = 0;
    void *uw = t.mapUwin(ulen);

    if (mode == "register") {
        window_for_gpu(t, ag.at(0), ulen);
        void *p = nullptr; hsa_status_t s = hsa_amd_memory_lock(uw, ulen, &ag.at(0), 1, &p);
        printf("%s lock of the CPU mapping: %s\n", s == HSA_STATUS_SUCCESS ? "ok  " : "no  ", hs(s)); if (s == HSA_STATUS_SUCCESS) hsa_amd_memory_unlock(uw);
        hipError_t e = hipHostRegister(uw, ulen, hipHostRegisterIoMemory);
        printf("%s hipHostRegister IoMemory: %s\n", e == hipSuccess ? "ok  " : "no  ", hipGetErrorString(e)); if (e == hipSuccess) hipHostUnregister(uw);
        printf("GPU LOOM DONE (register)\n"); return 0;
    }
    const int tgt = mode == "cpu2gpu" ? 0 : 1;                                      // which GPU's memory receives
    uint64_t *dst = nullptr;
    if (mode == "gpu2host") { dst = static_cast<uint64_t *>(t.getMem({coyote::CoyoteAllocType::HPF, len})); memset(dst, 0, len); }
    else {
        if (tgt >= n) { printf("FAIL: no GPU %d\n", tgt); return 1; }
        HIP(hipSetDevice(tgt)); HIP(hipMalloc(&dst, len)); HIP(hipMemset(dst, 0, len)); HIP(hipDeviceSynchronize());
        if (!gpu_target(t, dst, len)) return 1;
        HIP(hipSetDevice(0));
    }
    program_window(t, 1, false, pid, dst, len, 0);
    program_window(t, 2, false, pid, const_cast<uint64_t *>(flag), PAGE, len);
    volatile uint64_t *gw = nullptr;
    if (mode != "cpu2gpu" && !(gw = window_for_gpu(t, ag.at(0), ulen))) { printf("GPU LOOM FAIL (%s: the GPU cannot map the window)\n", mode.c_str()); return 1; }
    std::vector<uint64_t> src(words);

    for (uint64_t r = 1; r <= 5; r++) {
        const IngressCounters c0 = IngressCounters::read(t);
        for (uint64_t i = 0; i < words; i++) src[i] = pat(i, r);
        const auto a = clk::now();
        if (mode == "cpu2gpu") { t.uwinWrite(0, src.data(), len); t.uwinWrite(len, &r, 8); }
        else { k_fill<<<G, B>>>(gw, words, r); k_flag<<<1, 1>>>(gw + words, r); }
        while (*flag != r && us(a, clk::now()) < 2e6) _mm_pause();
        const double d = us(a, clk::now());
        if (mode != "cpu2gpu") HIP(hipDeviceSynchronize());
        usleep(2000);
        if (mode == "gpu2host") bad = check(dst, words, r);
        else { HIP(hipSetDevice(tgt)); HIP(hipMemcpy(back.data(), dst, len, hipMemcpyDeviceToHost)); HIP(hipSetDevice(0)); bad = check(back.data(), words, r); }
        const IngressCounters c1 = IngressCounters::read(t);
        const bool f = *flag == r; ok &= f && !bad;
        printf("%s round %lu: flag %s after %.1f us (%.2f GB/s with launch), wrong words %lu of %lu; bursts %lu, 8 B stores %lu\n", f && !bad ? "ok  " : "FAIL",
               (unsigned long) r, f ? "seen" : "NOT SEEN", d, len / d / 1e3, (unsigned long) bad, (unsigned long) words,
               (unsigned long) (c1.v[0] - c0.v[0]), (unsigned long) (c1.v[4] - c0.v[4]));
    }
    release_window(t, 1); release_window(t, 2);
    printf("GPU LOOM %s (%s, %lu bytes)\n", ok ? "PASS" : "FAIL", mode.c_str(), (unsigned long) len);
    return ok ? 0 : 1;
}
