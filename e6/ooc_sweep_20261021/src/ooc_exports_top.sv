import lynxTypes::*;
// OOC wrapper for loom_exports: every input and output registered. The lookup
// indices are dont_touch: in the design they come from a FIFO / stream (loom_rx),
// so synthesis must not fold them into a block RAM's address register.
module ooc_exports_top #(parameter integer N_EXP = 16, parameter integer IDX_BITS = 8) (
    input  logic aclk, input logic aresetn,
    input  logic commit, input logic [IDX_BITS-1:0] prog_idx, input logic prog_valid,
    input  logic [PID_BITS-1:0] prog_pid, input logic [VADDR_BITS-1:0] prog_base, input logic [39:0] prog_len,
    input  logic [IDX_BITS-1:0] a_idx, input logic [IDX_BITS-1:0] b_idx,
    output logic [127:0] q_a, output logic [127:0] q_b
);
logic c_r, pv_r; logic [IDX_BITS-1:0] pi_r;
(* dont_touch = "true" *) logic [IDX_BITS-1:0] a_r, b_r;
logic [PID_BITS-1:0] pp_r; logic [VADDR_BITS-1:0] pb_r; logic [39:0] pl_r;
always_ff @(posedge aclk) begin
    c_r <= commit; pi_r <= prog_idx; pv_r <= prog_valid; pp_r <= prog_pid; pb_r <= prog_base; pl_r <= prog_len;
    a_r <= a_idx; b_r <= b_idx;
end
logic a_hit, b_hit; logic [PID_BITS-1:0] a_pid, b_pid; logic [VADDR_BITS-1:0] a_base, b_base; logic [39:0] a_len, b_len;
loom_exports #(.N_EXP(N_EXP)`ifndef ORIG_RTL , .IDX_BITS(IDX_BITS)`endif) inst_loom_exports (
    .aclk(aclk), .aresetn(aresetn),
    .commit(c_r), .prog_idx(pi_r), .prog_valid(pv_r), .prog_pid(pp_r), .prog_base(pb_r), .prog_len(pl_r),
    .a_idx(a_r), .a_hit(a_hit), .a_pid(a_pid), .a_base(a_base), .a_len(a_len),
    .b_idx(b_r), .b_hit(b_hit), .b_pid(b_pid), .b_base(b_base), .b_len(b_len)
);
always_ff @(posedge aclk) begin
    q_a <= 128'({a_hit, a_pid, a_base, a_len});
    q_b <= 128'({b_hit, b_pid, b_base, b_len});
end
endmodule
