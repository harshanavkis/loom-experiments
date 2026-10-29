# Post-route OOC results per job: the table instance's LUT / LUTRAM / FF / BRAM / URAM + design WNS.
import glob, os, re
D = os.path.dirname(os.path.abspath(__file__))
def inst_row(rpt, inst):
    for l in open(rpt):
        c = [x.strip() for x in l.split('|')]
        if len(c) > 3 and c[1] == inst:
            # Instance | Module | Total LUTs | Logic LUTs | LUTRAMs | SRLs | FFs | RAMB36 | RAMB18 | URAM | DSP
            return dict(lut=int(c[3]), lutram=int(c[5]), ff=int(c[7]), bram=int(c[8]) + int(c[9]) / 2, uram=int(c[10]))
def wns(rpt):
    t = open(rpt).read().split('WNS(ns)')[1].splitlines()[2].split()
    return float(t[0]), float(t[4])
print(f"{'job':20s} {'LUT':>7s} {'LUTRAM':>7s} {'FF':>7s} {'BRAM':>5s} {'URAM':>5s} {'WNS':>7s} {'WHS':>6s}")
for j in sorted(glob.glob(f"{D}/jobs/*"), key=lambda p: (p.split('_')[-3], p.endswith('orig'), int(p.split('_')[-2]))):
    n = os.path.basename(j); r = f"{j}/util_route.rpt"
    if not os.path.exists(f"{j}/timing_route.rpt"): print(f"{n:20s} (running)"); continue
    inst = 'inst_loom_table' if n.startswith('table') else 'inst_loom_exports'
    u = inst_row(r, inst); w, h = wns(f"{j}/timing_route.rpt")
    print(f"{n:20s} {u['lut']:7d} {u['lutram']:7d} {u['ff']:7d} {u['bram']:5g} {u['uram']:5d} {w:7.3f} {h:6.3f}")
