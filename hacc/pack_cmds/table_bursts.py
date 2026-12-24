# python3 table_bursts.py <OUT> <name> ...: stamps_<name>.<card>.gz (stamp_rec, the last 4096 packets): does a card send in one steady stream or in bursts with pauses? Point 2 = first beat of a packet to the network, 7 = first landing beat
# out; a pause = more than PAUSE us between two packets. MB from the packets' number x mean size is not known here: rates are packets a us (a full 4 KiB packet = 0.336 us at 12.2 GB/s)
import sys,gzip,collections,statistics as st
O=sys.argv[1]; PAUSE=1.5
for n in sys.argv[2:]:
    for c,k in (('loom_fpga','a1'),('loom_fpgab','81')):
        P=collections.defaultdict(list)
        try: f=gzip.open(f'{O}/stamps_{n}.{c}.gz','rt')
        except OSError: continue
        for l in f:
            w=l.split()
            if len(w)>=3 and w[0].isdigit(): P[int(w[0])].append((int(w[1]),int(w[2])/250))
        for p,t in ((2,'sends'),(7,'lands')):
            v=[x for _,x in sorted(P[p])]
            if len(v)<200: continue
            g=[b-a for a,b in zip(v,v[1:])]; big=[x for x in g if x>PAUSE and x<2000]; run=[];c0=1
            for x in g:
                if x>PAUSE: run.append(c0); c0=1
                else: c0+=1
            run.append(c0); span=sum(x for x in g if x<2000); busy=span-sum(big)
            print(f'{n:12s} card {k} {t}: {len(v)} packets in {span:7.0f} us = {len(v)/span:5.2f} a us; without pauses {len(v)/max(busy,1e-9):5.2f} a us; {len(big)} pauses > {PAUSE} us, {100*sum(big)/span:4.1f} % of the time, median {st.median(big) if big else 0:5.1f} us; packets between pauses median {st.median(run):.0f}; gap p50 {st.median(g):.2f} us')
