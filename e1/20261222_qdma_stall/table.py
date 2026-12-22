import re,sys
print(' ch  len  beats | cycles/write  cmd wait  data wait  rest | GB/s | M writes/s')
for l in open(sys.argv[1]):
    m=re.search(r'SWEEP (\d) ch (\d) len (\d+) beats (\d+) writes (\d+) cycles (\d+) cmdwait (\d+) datawait (\d+)',l)
    if m:
        k,ch,ln,b,n,c,cs,ds=map(int,m.groups())
        if k==1: print(f'{ch:3d} {ln:5d} {b:4d}   | {c/n:8.2f} {cs/n:10.2f} {ds/n:10.2f} {c/n-b-ds/n:8.2f} | {ln*n/(c*4e-9)/1e9:6.2f} | {n/(c*4e-9)/1e6:5.1f}')
