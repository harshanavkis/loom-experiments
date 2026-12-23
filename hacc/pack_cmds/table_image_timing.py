import re,sys,glob,os
want=['clk_out1_design_ctrl_clk_wiz_0_0','xclk','txoutclk_out[0]_1','clk_out1_design_hbm_clk_wiz_0_0','txoutclk_out[0]','pipe_clk']
print(f'{"image":44s}{"WNS":>8s}{"TNS":>11s} | WNS (failing endpoints) per clock: user 250 MHz | xclk (static, QDMA) | PCIe core 500 MHz | HBM | network')
for f in sorted(glob.glob(sys.argv[1]+'/loom_switch/hw/dec*u55c*/reports/shell_timing_summary.rpt')+glob.glob(sys.argv[1]+'/09_perf_rdma/hw/dec*u55c*/reports/shell_timing_summary.rpt'),key=os.path.getmtime):
    t=open(f,errors='replace').read(); d=re.search(r'Design Timing Summary.*?\n +(-?[\d.]+) +(-?[\d.]+) +(\d+)',t,re.S)
    i=t.find('| Intra Clock Table'); j=t.find('| Inter Clock Table'); R={}
    for l in t[i:j].splitlines():
        a=l.split()
        if len(a)>=4 and re.fullmatch(r'-?\d+\.\d+',a[1]): 
            k=a[0]
            if k not in R or float(a[1])<R[k][0]: R[k]=(float(a[1]),int(a[3]))
    print(f'{f.split("/")[-3]:44s}{d[1]:>8s}{d[2]:>11s} | '+' | '.join(f'{R[k][0]:6.3f} ({R[k][1]})' if k in R else '-' for k in want[:5]))
