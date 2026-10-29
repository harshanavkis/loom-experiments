/*
 * shell_regs - print a vFPGA's shell writeback register (AVX config region,
 * WBACK_REG = register 4, four 64-bit writeback base addresses: local rd/wr,
 * RDMA rd/wr) and the driver's view of the same bytes. Read only.
 * Why: every completion writeback faults at IOVA 0 (AMD-Vi IO_PAGE_FAULT
 * address=0x0), although the driver writes the bases (coyote_setup.c, wback[j]).
 *
 *   sudo ./shell_regs [vfid]
 */
#include <fcntl.h>
#include <immintrin.h>
#include <sys/mman.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>

#include <coyote/cDefs.hpp>

__attribute__((target("avx2"))) static void lanes(volatile __m256i *avx, uint32_t reg, uint64_t out[4]) {
    const __m256i v = avx[reg];
    out[0] = uint64_t(_mm256_extract_epi64(v, 0)); out[1] = uint64_t(_mm256_extract_epi64(v, 1));
    out[2] = uint64_t(_mm256_extract_epi64(v, 2)); out[3] = uint64_t(_mm256_extract_epi64(v, 3));
}

int main(int argc, char **argv) {
    const int vfid = argc > 1 ? atoi(argv[1]) : 0;
    const std::string dev = "/dev/loom_fpga_0_v" + std::to_string(vfid);
    const int fd = open(dev.c_str(), O_RDWR | O_SYNC);
    if (fd < 0) { printf("FAIL: open %s\n", dev.c_str()); return 1; }
    void *p = mmap(nullptr, coyote::CNFG_AVX_REGION_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, coyote::MMAP_CNFG_AVX);
    if (p == MAP_FAILED) { printf("FAIL: mmap of the AVX config region\n"); return 1; }
    volatile __m256i *avx = static_cast<volatile __m256i *>(p);
    uint64_t w[4];
    lanes(avx, uint32_t(coyote::CnfgAvxRegs::WBACK_REG), w);
    printf("%s WBACK_REG (AVX reg %u): lcl rd 0x%lx  lcl wr 0x%lx  rdma rd 0x%lx  rdma wr 0x%lx\n", dev.c_str(),
           uint32_t(coyote::CnfgAvxRegs::WBACK_REG), (unsigned long) w[0], (unsigned long) w[1], (unsigned long) w[2],
           (unsigned long) w[3]);
    munmap(p, coyote::CNFG_AVX_REGION_SIZE);
    close(fd);
    return 0;
}
