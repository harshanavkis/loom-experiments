# python3 budget.py <OUT> <names...>: receiver's cycles per host write from the counters of card 81 (250 MHz)
import sys,re,statistics as st
O=sys.argv[1]
def rd(f): return {int(a[0]):int(a[-1]) for a in (l.split() for l in open(f)) if a and a[0].isdigit() and a[-1].isdigit()}
print('run        | GB/s | writes  cycles/write | waits per write: done(131) DMA port(132) DMA engine(82+84) | writes open on average if done limits')
for n in sys.argv[2:]:
    a,b=(rd(f'{O}/{n}.{i}.loom_fpgab.csr') for i in (0,1)); d={k:b[k]-a[k] for k in b if k in a}
    us=[int(x) for x in re.findall(r'saw the flag (\d+) us',open(f'{O}/store_{n}.gpu0.log').read())]; w=d[135]; cyc=sum(us)*250/w
    print(f'{n:10s} | {16777.216/st.median(us):4.2f} | {w:8d} {cyc:6.1f}      | {d[131]/w:6.2f} {d[132]/w:6.2f} {(d[82]+d[84])/w:6.2f} | cycles not waiting {cyc-d[131]/w:5.1f}')
