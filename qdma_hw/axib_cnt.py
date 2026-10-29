#!/usr/bin/env python3
# qdma_hw: read (or clear) axib_sink_cnt's counter page through BAR4 (sysfs resource4 mmap, 64-bit loads).
#   sudo python3 axib_cnt.py [--bdf 0000:e1:00.0] [--clear] [--json out.json] [--diff before.json]
# Counter index = BAR4 offset / 8 (offsets 0x000..0x0b0); a read at offset 0x800 clears all but the cycle counter.
import argparse, json, mmap, os, sys

NAMES = ["magic", "cycle", "aw", "w_beats", "w_last", "awlen0", "awlen3", "awlen_other", "bytes", "t_first", "t_last",
         "gap_le3", "gap4", "gap5", "gap6", "gap7", "gap8_15", "gap_ge16", "gap_sum_lt16", "b", "outst_max",
         "w_bubble", "clears"]
MAGIC = 0x51DA0C0FFEE00001
CLK = 250e6

ap = argparse.ArgumentParser()
ap.add_argument("--bdf", default="0000:e1:00.0")
ap.add_argument("--clear", action="store_true")
ap.add_argument("--json")
ap.add_argument("--diff")
a = ap.parse_args()

fd = os.open(f"/sys/bus/pci/devices/{a.bdf}/resource4", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 4096, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
q = memoryview(m).cast("Q")
if a.clear:
    _ = q[0x800 // 8]
c = {n: q[i] for i, n in enumerate(NAMES)}
q.release(); m.close(); os.close(fd)
if c["magic"] != MAGIC:
    sys.exit(f"bad magic {c['magic']:#x} (want {MAGIC:#x}): not the qdma_hw image, or BAR4 MEM decode off")
if a.json:
    json.dump(c, open(a.json, "w"))
d = dict(c)
if a.diff:
    b = json.load(open(a.diff))
    d = {n: (c[n] - b[n] if n not in ("magic", "t_first", "t_last", "outst_max") else c[n]) for n in NAMES}
for n in NAMES:
    print(f"{n:14s} {d[n]}")
busy = sum(d[k] for k in ("gap_le3", "gap4", "gap5", "gap6", "gap7", "gap8_15"))
if busy:
    print(f"busy gaps (<16 cyc) {busy}: {d['gap_sum_lt16'] / busy:.3f} cycles per burst between first beats"
          f" = {d['bytes'] / max(d['w_last'], 1) * CLK / (d['gap_sum_lt16'] / busy) / 1e9:.2f} GB/s at the mean burst size")
if d["w_last"]:
    print(f"mean burst {d['bytes'] / d['w_last']:.1f} B, {d['w_beats'] / d['w_last']:.2f} beats; bursts 256 B (awlen 3) "
          f"{d['awlen3']}, 64 B (awlen 0) {d['awlen0']}, other {d['awlen_other']}")
if c["t_last"] > c["t_first"] and not a.diff:
    span = (c["t_last"] - c["t_first"]) / CLK
    print(f"first to last beat since clear: {span * 1e3:.3f} ms, {c['bytes'] / span / 1e9:.2f} GB/s over the span")
