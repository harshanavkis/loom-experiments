# python3 table_torch.py <OUT>: PyTorch, ms a step by RCCL's channels (final/h_all, i_torch_ch, k_torch_fix, k2_torch_fix), median and range over the runs and both GPUs
import sys,re,glob,collections,statistics as st
F=sys.argv[1]+'/'; r=collections.defaultdict(list)
for f in glob.glob(F+'torch_p*.rank?.log'):
    m=re.search(r'torch_(phold|phdef|pcc1|pcc2|pcc4|pcdb|pcd|pfo|pfa|pfh|pgo|pgb)_\d\.rank',f); t=open(f,errors='replace').read(); x=re.search(r'it learns.*p50 ([\d.]+) ms',t)
    if m and x: r[m[1]].append(float(x[1]))
N={'phold':'old: 1 channel (2 coll.), a window a buffer','pcc1':'1 channel, shared windows','pcc2':'2 channels, shared','pcc4':'4 channels, shared','pcdb':'RCCL\'s 12 channels, 1 MiB buffers','pcd':'RCCL\'s defaults (12, 4 MiB)','phdef':'RCCL defaults, first series','pfo':'old, with the fixes','pfa':'NCCL_MAX_NCHANNELS=1','pfh':'gradients by the copy engine (hook)','pgo':'old, with 4 + 16','pgb':'4 channels collective + 16 send/receive'}
for k,n in N.items():
    if r[k]: print(f'{n:46s} {st.median(r[k]):5.1f} ms   ({min(r[k])}-{max(r[k])}, {len(r[k])} values)')
