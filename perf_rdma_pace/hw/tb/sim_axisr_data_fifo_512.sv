`timescale 1ns / 1ps
import lynxTypes::*;

/**
 * Simulation stand-in for the axisr_data_fifo_512 IP (AXI4-Stream data FIFO
 * with TID). Depth as generated: n_outs * (pmtu/64) = 8 * 64 = 512 beats.
 * tready reflects occupancy only.
 */
module axisr_data_fifo_512 #(
    parameter int DEPTH = N_OUTSTANDING * PMTU_BYTES / 64
) (
    input  logic         s_axis_aclk,
    input  logic         s_axis_aresetn,

    input  logic [511:0] s_axis_tdata,
    input  logic [63:0]  s_axis_tkeep,
    input  logic [5:0]   s_axis_tid,
    input  logic         s_axis_tvalid,
    output logic         s_axis_tready,
    input  logic         s_axis_tlast,

    output logic [511:0] m_axis_tdata,
    output logic [63:0]  m_axis_tkeep,
    output logic [5:0]   m_axis_tid,
    output logic         m_axis_tvalid,
    input  logic         m_axis_tready,
    output logic         m_axis_tlast
);

typedef struct packed {
    logic [511:0] tdata;
    logic [63:0]  tkeep;
    logic [5:0]   tid;
    logic         tlast;
} beat_t;

beat_t mem [DEPTH-1:0];
int unsigned wr_ptr, rd_ptr, count;

assign s_axis_tready = (count < DEPTH);
assign m_axis_tvalid = (count != 0);
assign m_axis_tdata  = mem[rd_ptr].tdata;
assign m_axis_tkeep  = mem[rd_ptr].tkeep;
assign m_axis_tid    = mem[rd_ptr].tid;
assign m_axis_tlast  = mem[rd_ptr].tlast;

wire push = s_axis_tvalid && s_axis_tready;
wire pop  = m_axis_tvalid && m_axis_tready;

always_ff @(posedge s_axis_aclk) begin
    if (!s_axis_aresetn) begin
        wr_ptr <= 0;
        rd_ptr <= 0;
        count  <= 0;
    end else begin
        if (push) begin
            mem[wr_ptr] <= '{s_axis_tdata, s_axis_tkeep, s_axis_tid, s_axis_tlast};
            wr_ptr <= (wr_ptr == DEPTH-1) ? 0 : wr_ptr + 1;
        end
        if (pop)
            rd_ptr <= (rd_ptr == DEPTH-1) ? 0 : rd_ptr + 1;
        case ({push, pop})
            2'b10: count <= count + 1;
            2'b01: count <= count - 1;
            default: ;
        endcase
    end
end

endmodule
