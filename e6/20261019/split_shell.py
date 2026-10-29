# Split the Loom image (cyt_top) into shell components, from the routed hierarchical report (measured).
import re, sys
rpt = sys.argv[1]
rows = {}
path = []
for l in open(rpt):
    c = l.split('|')
    if len(c) < 15 or not c[1].strip() or c[1].strip() in ('Instance',): continue
    name = c[1].rstrip(); ind = len(name) - len(name.lstrip()); name = name.strip()
    try: v = [int(x) for x in (c[5], c[9], c[10], c[11], c[12])]   # Total LUTs, FFs, RAMB36, RAMB18, URAM (cols after PR Attribute, PPLOCs)
    except ValueError: continue
    lvl = (ind - 1) // 2
    path = path[:lvl] + [name]
    rows['/'.join(path)] = dict(lut=v[0], ff=v[1], bram=v[2] + v[3] / 2, uram=v[4])
def g(p): return rows[p]
top = g('cyt_top'); st = g('cyt_top/inst_static'); sh = g('cyt_top/inst_shell')
q = g('cyt_top/inst_static/inst_int_static/qdma_0')
net = g('cyt_top/inst_shell/inst_network_top'); hbm = g('cyt_top/inst_shell/inst_int_hbm')
mmu = g('cyt_top/inst_shell/inst_dynamic/inst_mmu_top')
loom = g('cyt_top/inst_shell/inst_dynamic/inst_user_wrapper_0/inst_user_c0_0')
def sub(a, *bs): return {k: a[k] - sum(b[k] for b in bs) for k in a}
parts = [('PCIe DMA (QDMA IP)', q), ('Rest of static region', sub(st, q)), ('RoCE stack', net),
         ('HBM controller', hbm), ('MMU', mmu), ('Loom logic', loom), ('Rest of shell', sub(sh, net, hbm, mmu, loom))]
L, F, B, U = 1303680, 2607360, 2016, 960
for n, r in [('whole image', top)] + parts:
    print(f"{n:24s} {r['lut']:8,d} ({100*r['lut']/L:5.2f}) {r['ff']:8,d} ({100*r['ff']/F:5.2f}) {r['bram']:6g} ({100*r['bram']/B:4.1f}) {r['uram']:3d} ({100*r['uram']/U:4.1f})")
s = {k: sum(r[k] for _, r in parts) for k in top}; print('sum of parts', s, 'top', top)
