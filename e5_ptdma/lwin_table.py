#!/usr/bin/env python3
"""lwin_table.py <session dir> [words]: per point of run_lwin_20261028.sh the measured collective time (median, both
ranks), the switch counter deltas (csrs post - pre) per card, and per-point stamp rates of the last burst on each card.

Counter deltas are printed raw and, for cycle counters, per 4 KiB rdma packet sent (word 91) where that helps.
Stamp rates: the last 4096 events of a point split into bursts at gaps > 100 us; the largest burst's middle half gives
events per us and, for packet points (2 to_stack .. 8 land_done), GB/s at 4096 B per event (computed)."""
import glob, os, re, statistics, sys

D = sys.argv[1]
NAMES = {14: 'rx_fifo_full', 30: 'rx_bp', 36: 'rx_fwd', 41: 'rx_drop', 42: 'rx_move', 43: 'rx_starve', 44: 'rx_stall',
         47: 'rx_req', 48: 'cycles', 66: 'tx_window', 67: 'tx_unacked', 68: 'tx_acks', 69: 'tx_winfull',
         70: 'tx_reqwait', 72: 'wr_wait_local', 73: 'wr_wait_rdma', 74: 'wr_blk_ing', 75: 'wr_blk_rx(0)',
         81: 'hout_beats', 82: 'hout_bp', 83: 'hout_bp_maxrun', 84: 'hreq_bp',
         88: 'ing_bursts', 89: 'ing_drops', 90: 'ing_pkt_local', 91: 'ing_pkt_rdma', 92: 'ing_stores',
         93: 'ing_partial8', 94: 'ing_flush', 95: 'ing_host_out_bp', 96: 'ing_net_out_bp', 97: 'ing_send_fifo_empty',
         98: 'ing_w_nolookup', 99: 'ing_w_bslot', 100: 'ing_w_fifofull', 101: 'ing_w_qfull', 102: 'ing_w_partial',
         103: 'ing_drop_nowin', 104: 'ing_drop_past', 105: 'ing_b1', 106: 'ing_b2_4', 107: 'ing_b5+', 108: 'ing_unal',
         112: 'rx_landed', 113: 'rx_stores', 114: 'rx_dropped', 115: 'rx_wr_wait_sq', 116: 'rx_wait_outst',
         117: 'rx_beat_wait_post', 118: 'rx_rqwr_lost(0)', 119: 'ing_pmtu_pkts', 120: 'ing_idle_pkts',
         121: 'ing_noncont_pkts', 122: 'sh_hwr_req', 123: 'sh_hwr_wait_mmu', 124: 'sh_mmu_took',
         125: 'sh_data_ahead', 126: 'sh_pf', 127: 'sh_wb', 128: 'sh_wb_wait', 129: 'sh_rx_credit_data',
         130: 'sh_rx_credit_down', 131: 'mmu_wait_dma_cpl', 132: 'mmu_wait_dma_port', 133: 'mmu_wait_mutex',
         134: 'mmu_miss_state', 135: 'mmu_dma_cpl', 136: 'get_req', 138: 'rd_jobs', 140: 'rd_pkts', 142: 'rd_wait',
         143: 'rd_wait_data'}
SHOW = [int(w) for w in sys.argv[2].split(',')] if len(sys.argv) > 2 else [
    48, 91, 112, 68, 69, 70, 72, 73, 74, 115, 116, 117, 95, 96, 97, 98, 99, 100, 101, 102, 81, 82, 84, 14, 30, 43, 44,
    122, 123, 125, 129, 130, 131, 132, 133, 134, 135]
PT = ['data_in', 'post', 'to_stack', 'ack', 'rq_wr', 'from_stack', 'land_wr', 'land_beat', 'land_done']


def csrs(f):
    v = {}
    for line in open(f):
        p = line.split()
        if len(p) >= 2 and p[0].isdigit() and p[-1].isdigit():
            v[int(p[0])] = int(p[-1])
    return v


def med(f):
    m = re.search(r'^rank \d \w+ \d+ B: ([0-9.]+)', open(f).read(), re.M) if os.path.exists(f) else None
    return float(m.group(1)) if m else None


def stamp_rates(f):
    ev = {}
    for line in open(f):
        p = line.split()
        if len(p) == 3 and p[0].isdigit():
            ev.setdefault(int(p[0]), []).append(int(p[2]))
    out = {}
    for p, cyc in ev.items():
        cyc.sort()
        segs, cur = [], [cyc[0]]
        for c in cyc[1:]:
            if c - cur[-1] > 25000:
                segs.append(cur); cur = [c]
            else:
                cur.append(c)
        segs.append(cur)
        s = max(segs, key=len)
        if len(s) < 16:
            continue
        a, b = len(s) // 4, 3 * len(s) // 4
        us = (s[b] - s[a]) * 4e-3
        out[p] = ((b - a) / us if us > 0 else 0.0, len(s))
    return out


tags = sorted({os.path.basename(f)[:-7] for f in glob.glob(f'{D}/*.r0.log')},
              key=lambda t: (t.split('_')[0], t.split('_')[1], t))
print(f'session {D}\n')
print('point                  r0 us     r1 us   GB/s/dir (16 MiB / median of r0, r1; computed)')
for t in tags:
    a, b = med(f'{D}/{t}.r0.log'), med(f'{D}/{t}.r1.log')
    m = statistics.median([x for x in (a, b) if x]) if (a or b) else None
    print(f'{t:20s} {a!s:>8} {b!s:>8}   {16777216 / m / 1e3:.2f}' if m else f'{t:20s} {a} {b}')
print('\ncounter deltas (post - pre), amy | rose; "/pkt" = per rdma packet sent (word 91)')
for t in tags:
    d = {}
    for h in ('amy', 'rose'):
        try:
            pre, post = csrs(f'{D}/{t}.csrs_pre_{h}.txt'), csrs(f'{D}/{t}.csrs_post_{h}.txt')
            d[h] = {w: post[w] - pre.get(w, 0) if w < 144 else post[w] for w in post}
        except (OSError, KeyError):
            d[h] = {}
    print(f'\n{t}')
    for w in SHOW:
        va, vr = d['amy'].get(w), d['rose'].get(w)
        pa = d['amy'].get(91) or 0; pr = d['rose'].get(91) or 0
        per = '' if w in (48, 91, 112, 68, 81, 122, 124, 135) or not pa else \
            f'   /pkt {va / pa:8.2f} | {vr / pr if pr else 0:8.2f}'
        print(f'  {w:3d} {NAMES.get(w, ""):20s} {va!s:>12} | {vr!s:>12}{per}')
print('\nstamp rates, largest burst of the last 4096 events per point, middle half: events/us (GB/s at 4 KiB, computed)')
for t in tags:
    for h in ('amy', 'rose'):
        f = f'{D}/{t}.stamps_{h}.tsv'
        if not os.path.exists(f):
            continue
        r = stamp_rates(f)
        print(f'{t:20s} {h:4s} ' + '  '.join(
            f'{PT[p]} {r[p][0]:.3f}' + (f' ({r[p][0] * 4.096:.2f})' if p >= 2 else '') for p in sorted(r)))
