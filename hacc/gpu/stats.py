# stats.py <dir>...: median (min-max) over the repeats of each line of gpu_sdma / gpu_net / gpu_allreduce logs
import re,sys,glob,collections,statistics as st
R=collections.OrderedDict(); bad=0
for d in sys.argv[1:]:
    for f in sorted(glob.glob(d+'/*.log')):
        for l in open(f,errors='replace'):
            if l.startswith('FAIL'): bad+=1
            if not l.startswith('ok'): continue
            m=re.match(r'ok   (.+?) all-reduce\s+(\d+) B,\s+(\d+) chunks? +of +(\d+) B.*?: p50\s+([\d.]+) us .*? =\s+([\d.]+) GB/s.*wrong sums (\d+)',l)
            if m: bad+=m[7]!='0'; R.setdefault(('all-reduce',m[1],m[2]+' B',m[3]+' x '+m[4]),[]).append((float(m[5]),float(m[6]))); continue
            bad+='wrong words 0' not in l and 'wrong words' in l
            m=re.match(r'ok   many (\w+)\s*,\s+(\d+) B messages,\s+(\d+) threads \(\s*(\d+) x\s+(\d+)\), doorbell per (\w+)\s*:\s+([\d.]+) us for (\d+) =\s+([\d.]+) M messages/s,\s+([\d.]+) GB/s.*?(NOP)?',l)
            if m:
                k=('many',m[1],m[2],m[3]+' threads','bell/'+m[6],'NOP' if 'NOP' in l else ''); us=float(m[7]); n=int(m[8]); R.setdefault(k,[]).append((n/us,n*int(m[2])/us/1e3)); continue
            m=re.match(r'ok   net, (\w+)\s+stream 64 MiB in\s+(\d+) B copies, window (\d+): [\d.]+ ms = ([\d.]+)',l)
            if m: R.setdefault(('stream',m[1],m[2]+' B copies','window '+m[3]),[]).append((float(m[4]),)); continue
            m=re.match(r'ok   net, (\w+)\s+(\d+) B, window\s+(\d+): round trip us p0 ([\d.]+) p50 ([\d.]+)',l)
            if m: R.setdefault(('roundtrip us',m[1],m[2]+' B','window '+m[3]),[]).append((float(m[5]),)); continue
            m=re.match(r'ok   GPU stream 64 MiB -> peer memory: [\d.]+ ms, ([\d.]+)',l)
            if m: R.setdefault(('GPU stores stream',),[]).append((float(m[1]),)); continue
            m=re.match(r'ok   read, (.+?)\s+(\d+) B: us min [\d.]+ p50 ([\d.]+) = ([\d.]+) GB/s at p50; .*?(\d+) % from',l)
            if m: R.setdefault(('read',m[1],m[2]+' B','ahead>0' if int(m[5]) else 'ahead 0'),[]).append((float(m[3]),float(m[4])))
for k,v in R.items(): print(' '.join(x for x in k if x).ljust(62),'n=%-3d'%len(v),'  '.join('%.2f (%.2f-%.2f)'%(st.median(c),min(c),max(c)) for c in zip(*v)))
print('lines with an error:',bad)
