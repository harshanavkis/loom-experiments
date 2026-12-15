// One PTDMA engine under vfio-pci: 4 KiB DRAM -> DRAM copies, every byte checked, the device opened and closed ROUNDS times
// (vfio resets the function on open/close when it has a reset method). Vfio and registers from jigsaw/sw/src/remote_ptdma.cpp.
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <fcntl.h>
#include <linux/vfio.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>
constexpr int      PT_BAR = 2;
constexpr uint32_t G_PRIO = 0x0, G_REQID = 0x4, G_TIMEOUT = 0x8, G_CONFIG = 0x1120, G_CLKGATE = 0x6004;
constexpr uint32_t Q = 0x1000;
constexpr uint32_t Q_CONTROL = Q + 0x0, Q_TAIL = Q + 0x4, Q_HEAD = Q + 0x8, Q_INT_EN = Q + 0xC,
                   Q_INT_STATUS = Q + 0x10, Q_STATUS = Q + 0x100, Q_INT_STATUS_RD = Q + 0x104;
constexpr uint32_t CMD_Q_RUN = 1, CMD_Q_HALT = 2, SUPPORTED_INTERRUPTS = 0x3;
constexpr uint32_t DESC_DW0 = 0x500012;                // passthru engine 5, eom, ioc (as the stock driver)
constexpr uint32_t QLEN = 128;
struct Desc { uint32_t dw0, length, src_lo, dw3, dst_lo, dw5, rsvd1, rsvd2; };
struct Vfio {
    int container = -1, group = -1, dev = -1;
    uint64_t bar_off = 0, bar_size = 0, cfg_off = 0;
    bool is_ptdma = false;                             // 1022:1498: PT_BAR holds PTDMA's registers
    std::vector<std::pair<uint64_t, uint64_t>> maps;   // {iova, len}

    uint32_t rd32(uint32_t off) const {
        uint32_t v = 0xffffffff;
        if (pread(dev, &v, 4, off_t(bar_off + off)) != 4) printf("vfio: BAR read at %#x failed\n", off);
        return v;
    }
    void wr32(uint32_t off, uint32_t v) const {
        if (pwrite(dev, &v, 4, off_t(bar_off + off)) != 4) printf("vfio: BAR write at %#x failed\n", off);
    }
    bool open(const std::string &bdf, bool need_pt_bar = true) {   // need_pt_bar = false: any device (--vm)
        char buf[512];
        const ssize_t n = readlink(("/sys/bus/pci/devices/" + bdf + "/iommu_group").c_str(), buf, sizeof(buf) - 1);
        if (n <= 0) { printf("FAIL: no IOMMU group for %s\n", bdf.c_str()); return false; }
        buf[n] = 0;
        const std::string grp = std::string(buf).substr(std::string(buf).rfind('/') + 1);
        container = ::open("/dev/vfio/vfio", O_RDWR);
        group = ::open(("/dev/vfio/" + grp).c_str(), O_RDWR);
        if (container < 0 || group < 0) { printf("FAIL: open /dev/vfio/vfio or /dev/vfio/%s (bound to vfio-pci?)\n", grp.c_str()); return false; }
        if (ioctl(container, VFIO_GET_API_VERSION) != VFIO_API_VERSION ||
            !ioctl(container, VFIO_CHECK_EXTENSION, VFIO_TYPE1v2_IOMMU)) { printf("FAIL: no VFIO type1v2\n"); return false; }
        vfio_group_status st{}; st.argsz = sizeof(st);
        if (ioctl(group, VFIO_GROUP_GET_STATUS, &st) || !(st.flags & VFIO_GROUP_FLAGS_VIABLE)) {
            printf("FAIL: VFIO group %s not viable (another device in it is not bound to vfio-pci)\n", grp.c_str()); return false;
        }
        if (ioctl(group, VFIO_GROUP_SET_CONTAINER, &container) || ioctl(container, VFIO_SET_IOMMU, VFIO_TYPE1v2_IOMMU)) {
            printf("FAIL: VFIO container / type1 IOMMU: %s\n", strerror(errno)); return false;
        }
        dev = ioctl(group, VFIO_GROUP_GET_DEVICE_FD, bdf.c_str());
        if (dev < 0) { printf("FAIL: VFIO device fd: %s\n", strerror(errno)); return false; }
        vfio_region_info ri{}; ri.argsz = sizeof(ri); ri.index = VFIO_PCI_BAR0_REGION_INDEX + PT_BAR;
        if (ioctl(dev, VFIO_DEVICE_GET_REGION_INFO, &ri)) { printf("FAIL: BAR%d region info\n", PT_BAR); return false; }
        bar_off = ri.offset; bar_size = ri.size;
        vfio_region_info ci{}; ci.argsz = sizeof(ci); ci.index = VFIO_PCI_CONFIG_REGION_INDEX;
        if (ioctl(dev, VFIO_DEVICE_GET_REGION_INFO, &ci)) { printf("FAIL: config region info\n"); return false; }
        cfg_off = ci.offset;
        uint16_t cmd = 0, id[2] = {0, 0};
        if (pread(dev, id, 4, off_t(cfg_off)) != 4 || pread(dev, &cmd, 2, off_t(cfg_off + 4)) != 2) { printf("FAIL: config read\n"); return false; }
        is_ptdma = id[0] == 0x1022 && id[1] == 0x1498 && bar_size >= 0x7000;
        cmd |= 0x6;                                   // memory space + bus master
        if (pwrite(dev, &cmd, 2, off_t(cfg_off + 4)) != 2) { printf("FAIL: config write\n"); return false; }
        pread(dev, &cmd, 2, off_t(cfg_off + 4));
        printf("vfio: %s group %s, BAR%d %lu B, command %#x\n", bdf.c_str(), grp.c_str(), PT_BAR,
               (unsigned long) bar_size, cmd);
        return !need_pt_bar || is_ptdma;
    }
    // PTDMA's global init (pt_core_init) and the queue's interrupt-status clear, 4 B each; queue stopped
    void init_ptdma() const {
        wr32(G_CONFIG, 1);                // CMD_CONFIG_VHB_EN
        wr32(G_PRIO, 0x6);                // CMD_QUEUE_PRIO
        wr32(G_TIMEOUT, 0);
        wr32(G_CLKGATE, 0x1001);          // CMD_CLK_GATE_CONFIG
        wr32(G_REQID, 0);
        wr32(Q_INT_EN, 0);
        wr32(Q_CONTROL, 0);
        (void) rd32(Q_INT_STATUS_RD);
        (void) rd32(Q_STATUS);
        wr32(Q_INT_STATUS, SUPPORTED_INTERRUPTS);
    }
    bool map_dma(void *vaddr, uint64_t iova_, uint64_t len_) {
        vfio_iommu_type1_dma_map m{};
        m.argsz = sizeof(m); m.flags = VFIO_DMA_MAP_FLAG_READ | VFIO_DMA_MAP_FLAG_WRITE;
        m.vaddr = reinterpret_cast<uint64_t>(vaddr); m.iova = iova_; m.size = len_;
        if (ioctl(container, VFIO_IOMMU_MAP_DMA, &m)) { printf("FAIL: VFIO_IOMMU_MAP_DMA iova %#lx: %s\n", (unsigned long) iova_, strerror(errno)); return false; }
        maps.push_back({iova_, len_});
        return true;
    }
    void unmap_all() {
        for (auto &m : maps) {
            vfio_iommu_type1_dma_unmap u{}; u.argsz = sizeof(u); u.iova = m.first; u.size = m.second;
            if (ioctl(container, VFIO_IOMMU_UNMAP_DMA, &u)) printf("vfio: unmap failed: %s\n", strerror(errno));
        }
        maps.clear();
    }
    void close_all() {
        unmap_all();
        if (dev >= 0) {
            if (is_ptdma) wr32(Q_CONTROL, 0);
            uint16_t cmd = 0;
            pread(dev, &cmd, 2, off_t(cfg_off + 4)); cmd &= uint16_t(~0x4); pwrite(dev, &cmd, 2, off_t(cfg_off + 4));
            ::close(dev); dev = -1;
        }
        if (group >= 0) { ::close(group); group = -1; }
        if (container >= 0) { ::close(container); container = -1; }
    }
};


int main(int argc, char **argv) {
    const std::string bdf = argv[1]; const int rounds = 3, copies = 200; const uint64_t IB = 0x40000000, BUF = 4ULL << 20;
    int bad = 0, undone = 0;
    for (int r = 0; r < rounds; r++) {
        Vfio v;
        if (!v.open(bdf)) { v.close_all(); printf("VFIO COPY FAIL (open)\n"); return 1; }
        v.init_ptdma();
        uint8_t *e = static_cast<uint8_t *>(mmap(nullptr, BUF, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0));
        memset(e, 0, BUF);
        if (!v.map_dma(e, IB, BUF)) { v.close_all(); printf("VFIO COPY FAIL (map)\n"); return 1; }
        const uint32_t ring = uint32_t(IB), qc = (uint32_t(__builtin_ffs(QLEN) - 2) & 0x1f) << 3 | (uint32_t(IB >> 32) << 16);
        for (int c = 0; c < copies && !undone; c++) {
            uint64_t *src = reinterpret_cast<uint64_t *>(e + (1 << 20)), *dst = reinterpret_cast<uint64_t *>(e + (2 << 20));
            for (int k = 0; k < 512; k++) { src[k] = (uint64_t(r * 1000 + c) << 32) ^ uint64_t(k) ^ 0x5054444d; dst[k] = ~0ULL; }
            v.wr32(Q_CONTROL, qc); v.wr32(Q_TAIL, ring); v.wr32(Q_HEAD, ring); v.wr32(Q_INT_STATUS, SUPPORTED_INTERRUPTS);
            Desc *d = reinterpret_cast<Desc *>(e); *d = Desc{DESC_DW0, 4096, uint32_t(IB + (1 << 20)), 0, uint32_t(IB + (2 << 20)), 0, 0, 0};
            std::atomic_thread_fence(std::memory_order_seq_cst);
            v.wr32(Q_TAIL, ring + uint32_t(sizeof(Desc))); v.wr32(Q_CONTROL, qc | CMD_Q_RUN);
            bool done = false; for (int i = 0; i < 20000 && !done; i++) { done = v.rd32(Q_HEAD) == ring + sizeof(Desc); if (!done) usleep(5); }
            usleep(20);
            if (!done) { undone++; printf("round %d copy %d NOT DONE: Q_STATUS %#x\n", r, c, v.rd32(Q_STATUS)); }
            for (int k = 0; k < 512; k++) bad += dst[k] != src[k];
            v.wr32(Q_CONTROL, qc);
        }
        v.close_all(); munmap(e, BUF); printf("round %d: %d copies, wrong words %d, not done %d\n", r, copies, bad, undone);
    }
    printf(bad || undone ? "VFIO COPY FAIL\n" : "VFIO COPY PASS\n"); return bad || undone;
}
