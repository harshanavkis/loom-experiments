# predict.py: do the saved HACC errors fit the three moved PCIe read-data registers (lower[150], upper[151], upper[153])?
# An answer's data bit b travels on lane b + 96 (12 B header). The packet starts in the lower or the upper 256 bits of the bus:
#   start lower: bits 54 (lower 150), 311 (upper 151), 313 (upper 153) pass a moved register; start upper: 310, 55, 57
# Prediction: a load's wrong bits are ALL the 1s of one group it covers, and none of the other group.
import re,glob
pb=lambda i:((i*7+0x11)^(i>>8))&0xff
line=lambda l:int.from_bytes(bytes(pb(0x20000+64*l+k) for k in range(64)),'little')
A,B=(54,311,313),(55,57,310)
D='/home/harshanavkis/loom-experiments/hacc/20261217_gpu_bench/bytes/'
tot=fit=mixed=part=0; na=nb=0; right_cov=0; cov_all=0
for f in sorted(glob.glob(D+'newv_*.client.log')+glob.glob(D+'mixP_*.client.log')):
    w={}
    for m in re.finditer(r'(\d) B at line (\d+) byte (\d+): \S+ want \S+ \(xor (0x[0-9a-f]+)\)',open(f).read()): w[int(m[1]),int(m[2])]=int(m[4],16)<<(8*int(m[3]))
    for s in (1,2,4,8):
        for o in range(65-s):
            L=line(o); c=[b for b in A+B if 8*o<=b<8*(o+s) and L>>b&1]
            if c: cov_all+=1
            x=w.get((s,o))
            if x is None: right_cov+=bool(c); continue
            tot+=1; e=[b for b in range(512) if x>>b&1]
            a1=[b for b in c if b in A]; b1=[b for b in c if b in B]
            if set(e)&set(A) and set(e)&set(B): mixed+=1
            if sorted(e)==sorted(a1): fit+=1; na+=1
            elif sorted(e)==sorted(b1): fit+=1; nb+=1
            else: part+=1; print('does not fit:',f[-20:],s,o,e,'covered 1s',c)
print(f'wrong loads {tot}: fit the prediction {fit} ({na} as start-lower, {nb} as start-upper), both groups mixed {mixed}, other {part}')
print(f'loads that cover a 1 in any of the six bits: {cov_all}, of these right: {right_cov}')
