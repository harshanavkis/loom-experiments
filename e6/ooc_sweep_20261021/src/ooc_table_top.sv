import lynxTypes::*;
// OOC wrapper for loom_table: every input and output registered, so all
// paths are reg-to-reg; lu_idx tied to 0 as in vfpga_top.svh.
module ooc_table_top #(parameter integer N_WIN = 16) (
    input  logic aclk, input logic aresetn,
    input  logic commit, input logic [$clog2(N_WIN)-1:0] prog_idx, input logic prog_valid,
    input  logic prog_route, input logic [PID_BITS-1:0] prog_pid, input logic [PID_BITS-1:0] prog_dst_pid,
    input  logic [VADDR_BITS-1:0] prog_base, input logic [LEN_BITS-1:0] prog_len, input logic [26:0] prog_ustart,
    input  logic ua_ce1, input logic ua_ce2, input logic [26:0] ua_addr,
    input  logic ub_ce1, input logic ub_ce2, input logic [26:0] ub_addr,
    output logic [255:0] q_ua, output logic [191:0] q_ub
);
localparam integer IW = $clog2(N_WIN);
logic c_r, pv_r, pr_r, a1_r, a2_r, b1_r, b2_r; logic [IW-1:0] pi_r;
logic [PID_BITS-1:0] pp_r, pd_r; logic [VADDR_BITS-1:0] pb_r; logic [LEN_BITS-1:0] pl_r;
logic [26:0] pu_r, ua_r, ub_r;
always_ff @(posedge aclk) begin
    c_r <= commit; pi_r <= prog_idx; pv_r <= prog_valid; pr_r <= prog_route; pp_r <= prog_pid;
    pd_r <= prog_dst_pid; pb_r <= prog_base; pl_r <= prog_len; pu_r <= prog_ustart;
    a1_r <= ua_ce1; a2_r <= ua_ce2; ua_r <= ua_addr; b1_r <= ub_ce1; b2_r <= ub_ce2; ub_r <= ub_addr;
end
logic ua_hit, ua_route, ub_hit, ub_route; logic [IW-1:0] ua_idx;
logic [PID_BITS-1:0] ua_pid, ua_dst_pid, ub_pid; logic [VADDR_BITS-1:0] ua_base, ub_base;
logic [26:0] ua_ustart, ub_ustart; logic [LEN_BITS:0] ua_end, ub_end;
loom_table `ifndef ORIG_RTL #(.N_WIN(N_WIN)) `endif inst_loom_table (
    .aclk(aclk), .aresetn(aresetn),
    .commit(c_r), .prog_idx(pi_r), .prog_valid(pv_r), .prog_route(pr_r), .prog_pid(pp_r),
    .prog_dst_pid(pd_r), .prog_base(pb_r), .prog_len(pl_r), .prog_ustart(pu_r),
    .lu_idx('0), .lu_valid(), .lu_route(), .lu_pid(), .lu_dst_pid(), .lu_base(), .lu_len(),
    .ua_ce1(a1_r), .ua_ce2(a2_r), .ua_addr(ua_r), .ua_hit(ua_hit), .ua_idx(ua_idx), .ua_route(ua_route),
    .ua_pid(ua_pid), .ua_dst_pid(ua_dst_pid), .ua_base(ua_base), .ua_ustart(ua_ustart), .ua_end(ua_end),
    .ub_ce1(b1_r), .ub_ce2(b2_r), .ub_addr(ub_r), .ub_hit(ub_hit), .ub_route(ub_route),
    .ub_pid(ub_pid), .ub_base(ub_base), .ub_ustart(ub_ustart), .ub_end(ub_end)
);
always_ff @(posedge aclk) begin
    q_ua <= 256'({ua_hit, ua_idx, ua_route, ua_pid, ua_dst_pid, ua_base, ua_ustart, ua_end});
    q_ub <= 192'({ub_hit, ub_route, ub_pid, ub_base, ub_ustart, ub_end});
end
endmodule
