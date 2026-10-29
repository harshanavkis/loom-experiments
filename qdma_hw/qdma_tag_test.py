#!/usr/bin/env python3
# Replays pci_qdma.c's C2H queue setup (FMAP, SW context with bypass, prefetch context bypass+valid, completion
# context, prefetch tag) on the soft-QDMA test image (10ee:9f3f, no driver bound, DMA registers on BAR0) for N C2H
# queues from qid 256, and prints the prefetch tag the QDMA hands out for each: are tags past the prefetch cache
# depth (16 on this IP) duplicated or invalid?
#   sudo python3 qdma_tag_test.py [--bdf 0000:e1:00.0] [--bar 0] [--n 64]
import argparse, mmap, os, time

ap = argparse.ArgumentParser()
ap.add_argument("--bdf", default="0000:e1:00.0")
ap.add_argument("--bar", type=int, default=0)
ap.add_argument("--n", type=int, default=64)
a = ap.parse_args()

fd = os.open(f"/sys/bus/pci/devices/{a.bdf}/resource{a.bar}", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x20000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
q = memoryview(m).cast("I")
rd = lambda o: q[o // 4]
def wr(o, v): q[o // 4] = v & 0xFFFFFFFF

CMD, DATA, MASK = 0x844, 0x804, 0x824
SW_C2H, SW_H2C, HW_C2H, HW_H2C, CR_C2H, CR_H2C, WRB, PFTCH, FMAP = 0, 1, 2, 3, 4, 5, 6, 7, 0xC
CLR, WR, RD, INV = 0, 1, 2, 3

def cmd(sel, op, qid):
    wr(CMD, ((sel & 0xF) << 1) | ((op & 3) << 5) | ((qid & 0x1FFF) << 7))
    for _ in range(100000):
        if not rd(CMD) & 1:
            return True
    return False

def data(words):
    for i in range(8):
        wr(DATA + 4 * i, words[i] if i < len(words) else 0)

for i in range(8):
    wr(MASK + 4 * i, 0xFFFFFFFF)
data([0, 511])                                        # FMAP: qid base 0, 511 (as pci_qdma.c)
print("FMAP", "ok" if cmd(FMAP, WR, 0) else "BUSY STUCK")
wr(0xAB0, 4096)                                       # C2H buffer size 0

tags = {}
for qid in range(256, 256 + a.n):
    for sel in (SW_C2H, SW_H2C, HW_C2H, HW_H2C, CR_C2H, CR_H2C):
        if not cmd(sel, CLR, qid):
            print("clear stuck", qid, sel); raise SystemExit(1)
    data([0, 0x00040001])                             # SW ctx: qen (32) + bypass (50)
    if not cmd(SW_C2H, WR, qid): print("sw ctx stuck", qid); raise SystemExit(1)
    cmd(HW_C2H, RD, qid)
    idl_stp_b = (rd(DATA + 4) >> 9) & 1
    cmd(PFTCH, CLR, qid); cmd(WRB, CLR, qid)
    data([0x1, 0x2000])                               # prefetch ctx: bypass (0), valid (45)
    cmd(PFTCH, WR, qid)
    cmd(PFTCH, RD, qid)
    pf_valid = (rd(DATA + 4) >> 13) & 1
    wr(0x1408, qid)
    time.sleep(0.001)
    t = rd(0x140C)
    data([0, 0, 0, 0x10000000, 0x40000])               # completion ctx: valid (124), dir_c2h (146)
    cmd(WRB, WR, qid)
    tags[qid] = (t, idl_stp_b, pf_valid)

seen = {}
for qid, (t, idl, pfv) in tags.items():
    tag, tqid = t & 0x7F, (t >> 8) & 0xFFF
    dup = seen.get(tag)
    seen.setdefault(tag, qid)
    print(f"qid {qid}: 0x140C={t:#010x} tag {tag:3d} qid-field {tqid:4d} sw-ctx-enabled {idl} pfch-valid {pfv}"
          + (f"  DUPLICATE of qid {dup}" if dup is not None else "") + ("  QID MISMATCH" if tqid != qid else ""))
print(f"distinct tags {len(seen)} for {len(tags)} queues; GLBL_ERR_STAT {rd(0x248):#x} TRQ_ERR {rd(0x264):#x} "
      f"C2H_ERR {rd(0xAF0):#x} C2H_FATAL {rd(0xAF8):#x}")
