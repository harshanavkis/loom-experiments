# cmp_chip.py: old (dec11_u55c) against new (dec17_u55c_inc) U55C build, whole chip: gates, cell positions, wire routes, by block
import re,collections,subprocess
W='/scratch/harshanavkis/loom-proj/netlist_sim/'; O,N='dec11_u55c','dec17_u55c_inc'
def blk(n):
    p=n.split('/')
    return '/'.join(p[:3] if p[0]=='inst_shell' else p[:4])[:100]
def rows(d,f,k):
    r={}
    for l in open(f'{W}{d}/{f}'):
        a=l.rstrip('\n').split('\t' if k=='r' else ' '); r[a[0]]=a[1:]
    return r
def rep(t,ch,tot):
    print(f'{t}: {sum(ch.values())} of {sum(tot.values())} differ')
    for b,c in ch.most_common(25): print(f'   {c:7d} of {tot[b]:7d}  {b}')
for t,f,k in (('cell positions','chip_place.txt','p'),('wire routes','chip_route.txt','r')):
    o,n=rows(O,f,k),rows(N,f,k)
    print(t,'only old',len(o.keys()-n.keys()),'only new',len(n.keys()-o.keys()))
    for nm,s in (('old',o.keys()-n.keys()),('new',n.keys()-o.keys())):
        for b,c in collections.Counter(blk(x) for x in s).most_common(6): print(f'     only {nm}: {c} {b}')
    tot=collections.Counter(blk(x) for x in o if x in n); ch=collections.Counter(blk(x) for x in o if x in n and o[x]!=n[x]); rep(t,ch,tot)
    open(f'{W}changed_{k}.txt','w').write('\n'.join(sorted(x for x in o if x in n and o[x]!=n[x])))
