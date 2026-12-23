# python3 why_csr.py <OUT> <variant> ...: what both cards counted during one gpu_moe run (snap <v>.0 / .1): share of the busy time each part waited, bytes a host write
import sys,re
O=sys.argv[1]
def rd(f): return {int(a[0]):int(a[-1]) for a in (l.split() for l in open(f)) if len(a)>1 and a[0].isdigit() and a[-1].isdigit()}
N={44:'loom_rx stalled: write not taken',69:'packet waited on the packet limit',70:'packet waited on sq_wr',72:'local request on sq_wr',73:'rdma request on sq_wr',82:'DMA engine a',84:'DMA engine b',131:'host write waits for a done',132:'waits on the DMA port',133:'waits for the TLB lock',91:'packets sent',112:'bulk packets landed',113:'masked writes landed',122:'(122)',123:'(123)',127:'(127)',129:'landing waits for its data',130:'landing waits to go to the MMU',135:'host writes done',249:'packs sent',250:'runs sent in packs',251:'packs landed',252:'runs landed'}
for v in sys.argv[2:]:
    for d in ('loom_fpga','loom_fpgab'):
        a,b=rd(f'{O}/csr_{v}.0.{d}'),rd(f'{O}/csr_{v}.1.{d}'); x={k:b[k]-a[k] for k in b if k in a}; w=max(1,x.get(135,1))
        print(f'{v} {d}: '+'; '.join(f'{N[k]} {x[k]/1e6:.2f}M' + (f' = {x[k]/w:.2f} a write' if k in (44,69,131,132,129,130) else '') for k in N if x.get(k)))
