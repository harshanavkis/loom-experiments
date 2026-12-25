# python3 table_posters.py <folder with the logs of d_posters.cmds>: small RDMA messages with 16 / 24 / 32 posting work-groups, million a second: median (smallest-largest), and the highest fill of the card's command queue / looks that found it too full
import sys,re,glob,statistics as st
O=sys.argv[1]; print('MEASURED, image with 16 open reads. Million messages a second: median (smallest-largest) | highest fill of the 32-deep command queue | looks that found it too full, median')
for h,n in ((0,'data in the GPU'),(1,'data in the server\'s memory')):
    print(n); 
    for b in (64,256,1024,2048,4096):
        r=f'  {b:5d} B'
        for p in (16,24,32):
            v=[tuple(map(float,m)) for f in glob.glob(f'{O}/rdma_po{p}h{h}_*.gpu0.log') for m in re.findall(rf'^ok .*?messages of +{b} B, 16384 messages.*?p50 +([\d.]+) us.*?FIFO waits (\d+) \(count up to (\d+)\)',open(f,errors='replace').read(),re.M)]
            q=[16384/x[0] for x in v]; r+=f'   {p} posters: '+(f'{st.median(q):4.1f} ({min(q):.1f}-{max(q):.1f}) = {st.median(q)*b/1e3:5.2f} GB/s | {max(x[2] for x in v):2.0f} | {st.median([x[1] for x in v]):6.0f}' if v else '-')
        print(r)
L=[l for f in glob.glob(f'{O}/rdma_po*.log') for l in open(f,errors='replace') if l.startswith('FAIL')]; print('lines with FAIL:',len(L)); [print('  ',l.strip()[:200]) for l in L[:6]]
