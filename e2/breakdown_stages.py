#!/usr/bin/env python3
"""Where the time of one 8 B message goes on the prototype (run_breakdown_20261022.sh; owner 2026-10-22, Fig 9).
Per quantity: the median over the runs of each run's p50 (and the min-max of those p50s), all MEASURED:
  Loom  one-way (uwin_pingpong --size 0), store time (CPU stores + sfence), CSR read round trip (PCIe from the CPU)
  RDMA  one-way (rdma_pingpong --size 0 --sq 32), post time, post -> completion count (--cqe), 8 B READ round trip (--read)
Stages, by subtraction (computed from the measurements; assumptions marked):
  network  = READ round trip - WRITE one-way: the RoCE stack (send + receive), the wire and the switch, one way; READ and
             WRITE packets assumed to cost the stack the same; Loom uses the same Coyote RoCE stack, cables and switch
  Loom     store write + landing = Loom one-way - store time - network - Loom's pipelines (21 + 7 cycles at 250 MHz, RTL);
             split evenly (ASSUMPTION, as for the H200's doorbell / write); check: vs the CSR read round trip
  RDMA     doorbell = Loom's store write, landing = Loom's (ASSUMPTION: both are the same PCIe posted writes);
             payload read (with the request handling it overlaps) = RDMA one-way - post - doorbell - network - landing
  RDMA free: post -> completion; after the data reaches the receiver: ACK back + completion written (the remainder)
  Loom free: the CPU's stores (sfence retired)
  breakdown_stages.py <session dir> [<reads dir>]   -> <dir>/stages.tsv (plot_strips.py panel_stages format) + a summary
With a reads dir (2026-10-25, owner: "can we also do the breakdown for reads?"; run_reads_20261025b.sh, get_bench): one 8 B
remote read per system, by the same subtraction:
  RDMA read = post + doorbell + network (the READ request) + payload read at the far side + network (the response) +
             landing, the WRITE's stages (= the measured READ round trip, as network = READ - WRITE)
  Loom read = the load's way to the switch and back (the CSR read round trip, MEASURED, split evenly: ASSUMPTION) + network
             twice + the far side's host read and the switches' get handling (the remainder of the MEASURED 8 B load,
             get_bench latency, median over the runs; check: vs RDMA's payload read)"""
import glob, os, re, statistics as S, sys

d = sys.argv[1]
def p50s(pattern, key):
    v = []
    for f in sorted(glob.glob(os.path.join(d, pattern))):
        if '_retry' in f or '_try' in f:
            continue
        m = re.search(key + r'[^\n]*?p50 (\d+)', open(f).read(), re.M)
        if m:
            v.append(float(m.group(1)))
    return v
Q = {
    'loom_oneway': p50s('loom_stores_r*.client.log', r'^one-way 0 B'),
    'loom_store': p50s('loom_stores_r*.client.log', r'^post 0 B'),
    'csr_rtt': p50s('loom_stores_r*.client.log', r'^csr read round trip'),
    'rdma_oneway': p50s('rdma_write_r*.client.log', r'^one-way 0 B'),
    'rdma_post': p50s('rdma_write_r*.client.log', r'^post 0 B'),
    'rdma_cqe': p50s('rdma_cqe_r*.client.log', r'^cqe 0 B'),
    'rdma_read': p50s('rdma_read_r*.client.log', r'^read 8 B round trip'),
}
M = {}
print(f'# {d}: medians over runs of the per-run p50 (ns, measured)')
for k, v in Q.items():
    if not v:
        sys.exit(f'missing {k}')
    M[k] = S.median(v)
    print(f'{k:12} {M[k]:7.0f}  (runs {len(v)}, p50 range {min(v):.0f}-{max(v):.0f})')
PIPE_TX, PIPE_RX = 21 * 4.0, 7 * 4.0                       # Loom's pipelines: RTL cycles at 250 MHz
net = M['rdma_read'] - M['rdma_oneway']
dw = M['loom_oneway'] - M['loom_store'] - net - PIPE_TX - PIPE_RX
st = wr = dw / 2
rd = M['rdma_oneway'] - M['rdma_post'] - st - net - wr
ack = M['rdma_cqe'] - (M['rdma_post'] + st + rd + net)
print(f'network (READ - WRITE)        {net:7.0f}')
print(f'Loom store write + landing    {dw:7.0f}   check: CSR read round trip {M["csr_rtt"]:.0f} (diff {dw - M["csr_rtt"]:+.0f})')
print(f'RDMA payload read             {rd:7.0f}')
print(f'RDMA ACK back + completion    {ack:7.0f}')
rows = []
def bar(system, which, segs):
    t = 0.0
    for stage, cat, ns, src in segs:
        rows.append((system, which, stage, cat, t, t + ns, src))
        t += ns
    return t
seen_r = [('CPU posts', 'CPU', M['rdma_post'], 'measured'), ('doorbell', 'PCIe write', st, 'as Loom\'s store write (assumption)'),
          ('NIC reads payload', 'NIC read', rd, 'one-way - other stages (computed)'),
          ('network stack, wire, switch', 'network', net, 'READ - WRITE (computed from measured)'),
          ('write visible', 'PCIe write', wr, 'half of Loom\'s store write + landing (assumption)')]
free_r = seen_r[:4] + [('ACK back, completion written', 'ACK and completion', ack, 'post -> completion - other stages (computed)')]
seen_l = [('CPU stores', 'CPU', M['loom_store'], 'measured'), ('stores reach the switch', 'PCIe write', st, 'half (assumption)'),
          ('Loom pipeline (send)', 'Loom pipeline', PIPE_TX, 'RTL cycles x 4 ns'),
          ('network stack, wire, switch', 'network', net, 'as RDMA (READ - WRITE)'),
          ('Loom pipeline (receive)', 'Loom pipeline', PIPE_RX, 'RTL cycles x 4 ns'),
          ('write visible', 'PCIe write', wr, 'half (assumption)')]
free_l = seen_l[:1]
tot = {('rdma', 'receiver'): bar('rdma', 'receiver', seen_r), ('rdma', 'sender'): bar('rdma', 'sender', free_r),
       ('loom', 'receiver'): bar('loom', 'receiver', seen_l), ('loom', 'sender'): bar('loom', 'sender', free_l)}
print(f'bars (ns): RDMA seen {tot[("rdma", "receiver")]:.0f} (= one-way {M["rdma_oneway"]:.0f}), free {tot[("rdma", "sender")]:.0f}'
      f' (= cqe {M["rdma_cqe"]:.0f}); Loom seen {tot[("loom", "receiver")]:.0f} (= one-way {M["loom_oneway"]:.0f}),'
      f' free {tot[("loom", "sender")]:.0f}')
if len(sys.argv) > 2:   # reads (2026-10-25)
    loads = []
    for f in sorted(glob.glob(os.path.join(sys.argv[2], 'loom_get_run*.client.log'))):
        m = re.search(r'^\s+ok\s+8 B load: median\s+([\d.]+) us', open(f).read(), re.M)
        if m:
            loads.append(1000 * float(m.group(1)))
    M['loom_load'] = S.median(loads)
    rem = M['loom_load'] - M['csr_rtt'] - 2 * net
    print(f'loom_load    {M["loom_load"]:7.0f}  (runs {len(loads)}, medians {min(loads):.0f}-{max(loads):.0f}, {sys.argv[2]})')
    print(f'Loom far host read + get handling {rem:7.0f}   check: RDMA payload read {rd:.0f} (diff {rem - rd:+.0f})')
    read_r = [('CPU posts', 'CPU', M['rdma_post'], 'measured'), ('doorbell', 'PCIe write', st, 'as Loom\'s store write (assumption)'),
              ('READ request: network', 'network', net, 'READ - WRITE (computed from measured)'),
              ('far side reads the payload', 'NIC read', rd, 'as the WRITE\'s payload read (computed)'),
              ('response: network', 'network', net, 'READ - WRITE (computed from measured)'),
              ('response visible', 'PCIe write', wr, 'as the WRITE\'s landing (assumption)')]
    read_l = [('load reaches the switch', 'PCIe write', M['csr_rtt'] / 2, 'half the CSR read round trip (measured; split: assumption)'),
              ('get request: network', 'network', net, 'as RDMA (READ - WRITE)'),
              ('far switch reads host memory, get handling', 'NIC read', rem, '8 B load - other stages (computed)'),
              ('response: network', 'network', net, 'as RDMA (READ - WRITE)'),
              ('load answered', 'PCIe write', M['csr_rtt'] / 2, 'half the CSR read round trip (measured; split: assumption)')]
    tot[('rdma', 'read')] = bar('rdma', 'read', read_r)
    tot[('loom', 'read')] = bar('loom', 'read', read_l)
    print(f'read bars (ns): RDMA {tot[("rdma", "read")]:.0f} (= READ {M["rdma_read"]:.0f}), Loom {tot[("loom", "read")]:.0f} (= load {M["loom_load"]:.0f})')
with open(os.path.join(d, 'stages.tsv'), 'w') as f:
    f.write('system\tbar\tstage\tcategory\tstart_ns\tend_ns\tsource\n')
    for r in rows:
        f.write('\t'.join([r[0], r[1], r[2], r[3], f'{r[4]:.0f}', f'{r[5]:.0f}', r[6]]) + '\n')
print('wrote', os.path.join(d, 'stages.tsv'))
