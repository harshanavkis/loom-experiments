# Computed (not measured): ACK window, retransmission buffer and table bits per entry,
# as design-hw.tex does at 100 Gb/s. Assumptions: RTT 10 us, MTU 4 KiB (PMTU), C = 64 connections.
import math
RTT, MTU, C = 10e-6, 4096, 64
# Entry widths from loom_table.sv / loom_exports.sv with the built lynx_pkg (PID 6, VADDR 48, LEN 28, uwin 27).
PID, VA, LEN, UWIN = 6, 48, 28, 27
win = {'valid':1,'route':1,'pid':PID,'dst_pid':PID,'base':VA,'len':LEN,'ustart':UWIN,'end':LEN+1}
reg = {'valid':1,'pid':PID,'base':VA,'len':40}
print(f"assumptions: RTT {RTT*1e6:.0f} us, MTU {MTU} B, C {C} connections")
for g in (100, 400, 800):
    B = g*1e9/8
    W = math.ceil(B*RTT/MTU)
    print(f"{g:4d} Gb/s: B*RTT = {B*RTT/1e3:.0f} KB  W = ceil(B*RTT/MTU) = {W} pkts  "
          f"ACK counter = {math.ceil(math.log2(W+1))} b  C*W*MTU = {C*W*MTU/1e6:.1f} MB  buffer write BW = {B/1e9:.1f} GB/s")
print(f"window entry {sum(win.values())} b {win}; region entry {sum(reg.values())} b {reg}")
print("tx_window CSR: 8 bits (vfpga_top.svh) -> W <= 255")
