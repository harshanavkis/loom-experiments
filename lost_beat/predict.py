#!/usr/bin/env python3
# which payload beats read_request_trimmer.sv takes for a read request (bytes 0-1 = 45 02, byte 28 = 0c), per round of loom_scatter / gpu_net.
# On the wire the payload follows 56 B of IP/UDP/BTH/RETH, so a beat holds bytes 8-63 of line L and 0-7 of line L+1.
M=0x9E3779B97F4A7C15; U=(1<<64)-1; N=1048576
def w(i,v): return ((0x4c4f4f4d00000000+v*0x1000000000)&U) ^ ((i*M)&U)
base=[l for l in range(4398,N,8192)]
assert all(((l*8+1)*M)&0xffff==0x0245 for l in base)
assert sum(1 for i in range(0,N*8) if i%8==1 and (i*M)&0xffff==0x0245)==len(base)      # no other line can match
def magic(v): return [l for l in base if (w(l*8+4,v)>>32)&0xff==0x0c]
if __name__=="__main__":
    cls={c:magic(c) for c in range(16)}
    assert all(magic(v)==cls[v%16] for v in range(1000,1100))      # the round enters the opcode byte only through its low 4 bits
    for c in cls: print("round mod 16 = %2d: %s"%(c,cls[c] or "none"))
    print()
    obs=[("GPU run a (stream 1, 2)",15701,15702,None),("GPU run e (stream 1, 2)",15701,15702,None),("D8 DMA engines",15701,15702,None),("A in order",15701,15702,495919),
         ("A2 in order",15701,15709,733487),("A3 in order",1001,1005,733487),("S1 in order",1001,1005,733487),("S2 in order",1001,1003,758063),("S3 in order",1001,1005,282927),("S4 in order",1001,1005,282927),("S5 in order",1001,1005,733487),
         ("B1 scattered 1 thread",15701,15704,None),("C4 scattered 4 threads",15701,15720,None),("C16 scattered 16 threads",15701,15730,None)]
    for n,a,b,l in obs:
        print("%-26s failed in round %d: magic beats there %s%s; rounds with magic beats before it: %s"%(n,b,magic(b),"" if l is None else " broke at line %d -> %s"%(l,"MATCH" if l-1 in magic(b) else "no"),[v for v in range(a,b) if magic(v)]))
