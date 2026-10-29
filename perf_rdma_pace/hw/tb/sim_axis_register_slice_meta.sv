`timescale 1ns / 1ps

/**
 * Simulation stand-ins for the axis_register_slice_meta_<N> IPs that
 * meta_reg wraps: a one-deep skid buffer (full throughput, one cycle of
 * latency, registered tready).
 */
module sim_meta_slice #(parameter int W = 128) (
    input  logic         aclk,
    input  logic         aresetn,
    input  logic         s_axis_tvalid,
    output logic         s_axis_tready,
    input  logic [W-1:0] s_axis_tdata,
    output logic         m_axis_tvalid,
    input  logic         m_axis_tready,
    output logic [W-1:0] m_axis_tdata
);
logic         skid_v;
logic [W-1:0] skid_d;
assign s_axis_tready = !skid_v;
always_ff @(posedge aclk) begin
    if (!aresetn) begin
        m_axis_tvalid <= 1'b0;
        skid_v <= 1'b0;
    end else begin
        if (!m_axis_tvalid || m_axis_tready) begin
            if (skid_v) begin
                m_axis_tvalid <= 1'b1; m_axis_tdata <= skid_d; skid_v <= 1'b0;
            end else begin
                m_axis_tvalid <= s_axis_tvalid; m_axis_tdata <= s_axis_tdata;
            end
        end else if (s_axis_tvalid && s_axis_tready) begin
            skid_v <= 1'b1; skid_d <= s_axis_tdata;
        end
    end
end
endmodule

`define SIM_META_SLICE(N) \
module axis_register_slice_meta_``N ( \
    input logic aclk, input logic aresetn, \
    input logic s_axis_tvalid, output logic s_axis_tready, input logic [N-1:0] s_axis_tdata, \
    output logic m_axis_tvalid, input logic m_axis_tready, output logic [N-1:0] m_axis_tdata); \
sim_meta_slice #(.W(N)) i (.*); \
endmodule

`SIM_META_SLICE(8)
`SIM_META_SLICE(16)
`SIM_META_SLICE(32)
`SIM_META_SLICE(56)
`SIM_META_SLICE(64)
`SIM_META_SLICE(72)
`SIM_META_SLICE(96)
`SIM_META_SLICE(128)
`SIM_META_SLICE(256)
`SIM_META_SLICE(512)

/**
 * Stand-in for axis_data_fifo_cch_req_128 (tlb_fsm's miss cache buffer):
 * 128-bit AXI4-Stream FIFO, 256 deep.
 */
module axis_data_fifo_cch_req_128 (
    input  logic         s_axis_aclk,
    input  logic         s_axis_aresetn,
    input  logic         s_axis_tvalid,
    output logic         s_axis_tready,
    input  logic [127:0] s_axis_tdata,
    output logic         m_axis_tvalid,
    input  logic         m_axis_tready,
    output logic [127:0] m_axis_tdata
);
logic [127:0] mem [255:0];
int unsigned wr, rd, n;
assign s_axis_tready = n < 256;
assign m_axis_tvalid = n != 0;
assign m_axis_tdata = mem[rd];
always_ff @(posedge s_axis_aclk) begin
    if (!s_axis_aresetn) begin wr <= 0; rd <= 0; n <= 0; end
    else begin
        if (s_axis_tvalid && s_axis_tready) begin mem[wr] <= s_axis_tdata; wr <= (wr + 1) % 256; end
        if (m_axis_tvalid && m_axis_tready) rd <= (rd + 1) % 256;
        n <= n + (s_axis_tvalid && s_axis_tready) - (m_axis_tvalid && m_axis_tready);
    end
end
endmodule
