import re,collections,os
W=os.path.dirname(os.path.abspath(__file__)); B={54,55,57,310,311,313}
def load(d):
    r={}
    for l in __import__('gzip').open(f'{W}/{d}.paths.txt.gz','rt'):
        a=l.split(); r[a[2]]=(float(a[0]),a[1])
    return r
o,n=load('dec11_u55c'),load('dec17_u55c_inc')
def mod(p):
    m=re.search(r'inst_user_c0_0/(inst_\w+)',p) or re.search(r'inst_user_wrapper_0/(inst_\w+)',p) or re.search(r'inst_shell/(inst_\w+(?:/inst_\w+)?)',p); return m[1] if m else p.split('/')[0]
for name,r in (('old',o),('new',n)):
    c=collections.defaultdict(list)
    for e,(s,st) in r.items(): c[mod(e)].append(s)
    print(name,'endpoints below -0.30 ns by block:',[(k,len(v),min(v)) for k,v in sorted(c.items(),key=lambda x:min(x[1]))[:9]])
print('suspect bits, new image, loom_rd / host read path:')
for e,(s,st) in sorted(n.items(),key=lambda x:x[1][0]):
    m=re.search(r'\[(\d+)\](?:_\w+)?/\w+$',e)
    if m and int(m[1]) in B and re.search(r'loom_rd|host_rd|host_recv|card_rd',e): print('  %.3f (old %s) %s <- %s'%(s,o.get(e,('ok',))[0],e[-95:],st[-70:]))
