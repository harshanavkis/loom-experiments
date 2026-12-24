# python3 table_area.py <OUT>: RCCL over Loom, 64 MiB, GB/s (slower rank, median of the runs) by buffer size and channels (area/a_area.cmds): old = 4 KiB entries, area = under the card's 1 GiB entries
import sys,re,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list); bad=[]
for f in glob.glob(f'{O}/rccl_*_*_[0-9].rank0.log'):
    m=re.match(r'rccl_(b1old|c2b1old|w4area|d4area|(?:c(?:2|42|4))?b\d+area)_(one|both|ar|a2a)_(\d)\.rank0',os.path.basename(f))
    if not m: continue
    v=[float(x) for g in '01' for x in re.findall(r'^ok .* 67108864 B: wrong values 0 .*p50 ([\d.]+) us',open(f.replace('rank0','rank'+g),errors='replace').read(),re.M)]
    r[m[1],m[2]].append(67108.864/max(v)) if v else bad.append(os.path.basename(f))
N={'b1old':'1 MiB, 4 KiB entries','b1area':'1 MiB, large entry','b2area':'2 MiB, large entry','b3area':'3 MiB, large entry','b4area':'4 MiB, large entry','b6area':'6 MiB, large entry','b8area':'8 MiB, large entry','b14area':'14 MiB, large entry','w4area':'4 MiB, rounded up','d4area':"RCCL's own defaults",'c2b1old':'2 channels, 1 MiB, 4 KiB','c2b1area':'2 channels, 1 MiB','c2b2area':'2 channels, 2 MiB','c2b4area':'2 channels, 4 MiB','c2b6area':'2 channels, 6 MiB','c4b1area':'4 channels, 1 MiB','c42b1area':'4 / 2 p2p, 1 MiB'}
print(f'{"RCCL buffer":24s}'+''.join(f'{h:>13s}' for h in ('one way','both ways','all-reduce','all-to-all')))
for k,n in N.items():
    if any(x[0]==k for x in r): print(f'{n:24s}'+''.join(f'{st.median(r[k,o]):13.2f}' if r.get((k,o)) else f'{"-":>13s}' for o in ('one','both','ar','a2a')))
print('no result:',sorted(bad) or 'none')
