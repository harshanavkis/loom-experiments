# gen_shim.py <netlist.v> <out.sv>: design_user_wrapper_0 of the exported circuit has its struct ports split into fields; a shim with struct ports
import re,sys
t=open(sys.argv[1]).read(); i=t.index('module design_user_wrapper_0'); body=t[i:t.index(');',i)+20000*8]
names=[n.strip().rstrip(',').strip() for n in re.split(r',\s*\n',t[i:t.index(');',i)].split('(',1)[1])]
decl={}
for m in re.finditer(r'^\s*(?:\(\*[^*]*\*\)\s*)*(input|output)\s*(\[\d+:\d+\])?\s*(\\\S+|\w+)\s*;',body,re.M): decl.setdefault(m[3],(m[1],m[2] or ''))
con=[]; odd=[]
for n in names:
    b=n.lstrip('\\').strip()
    m=re.fullmatch(r'(\w+)((?:\[[a-z_0-9]+\])+)',b)
    if m and re.match(r'(host_sq|bpss_\w+|rdma_\w+)_data$',m[1]): con.append(f'.{n.strip()} (w.{m[1]}{"".join("."+x for x in re.findall(r"[a-z_0-9]+",m[2]))})')
    elif re.fullmatch(r'\w+',b) and 'repN' not in b and 'alias' not in b: con.append(f'.{b}(w.{b})')
    elif 'peripheral_aresetn' in b: con.append(f'.{n.strip()} (w.aresetn[0])')            # replicated resets
    elif b.startswith('aresetn_d_reg') and decl[n.strip()][0]=='input': con.append(f'.{n.strip()} (w.rst_d)')       # the neighbours' registered reset
    elif b.startswith('state[0]_i_1') and decl[n.strip()][0]=='input': con.append(f'.{n.strip()} (w.nrst_d)')       # ... inverted
    elif b.startswith('S_READY_repN'): con.append(f'.{n.strip()} (w.axi_udata_rready)')
    else: odd.append(n); con.append(f'.{n} ()')
open(sys.argv[2],'w').write('module netlist_shim(wrap_if w);\ndesign_user_wrapper_0 dut (\n  '+',\n  '.join(con)+'\n);\nendmodule\n')
print('ports',len(names),'unmapped',odd[:10],[decl.get(x.strip()) for x in odd[:10]])
