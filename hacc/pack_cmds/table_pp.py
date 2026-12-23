# python3 table_pp.py <OUT> <RDMA OUT>: one way GPU <-> GPU by size (gpu_pp), cached (kfd) and uncached (uc) window, PACK on / off, against RDMA (gpu_rdma lat); us, median of p50
import re,sys,glob,statistics as st,collections
O,R=sys.argv[1:3]; r=collections.defaultdict(list); bad=0
for f in glob.glob(f'{O}/pp-*.client.log'):
    v=re.search(r'pp-(\w+-p\d)-\d',f)[1]
    for l in open(f):
        m=re.search(r'GPU <-> GPU +(\d+) B one-way us: p0 [\d.]+ p50 ([\d.]+).*wrong words here (\d+)',l)
        if m: r[v,int(m[1])].append(float(m[2])); bad+=m[3]!='0'
for f in glob.glob(f'{R}/rdma_lat_*.gpu0.log'):
    for l in open(f):
        m=re.search(r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',l)
        if m: r['RDMA',int(m[1])].append(float(m[2]))
V=['kfd-p0','kfd-p1','uc-p0','uc-p1','kfd16-p1','uc16-p1','RDMA']; print('wrong',bad); print('%9s'%'bytes',''.join('%12s'%v for v in V))
for s in sorted({k[1] for k in r}): print('%9d'%s,''.join('%12s'%(f'{st.median(r[v,s]):.2f}' if (v,s) in r else '-') for v in V))
