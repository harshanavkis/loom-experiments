`timescale 1ns / 1ps

import lynxTypes::*;

/**
 * Landing pacer for perf_rdma (out of tree).
 *
 * A card that sends and lands at the same time loses its payload reads behind
 * its own landing writes (host PCIe/DMA), so its send rate collapses and the
 * peer takes the link. While this side is sending (an outgoing payload beat
 * within PACE_WINDOW cycles), consecutive landing requests are spaced at
 * least PACE_GAP cycles apart; the stack backpressures and the peer's sender
 * follows. One-way traffic is never paced. PACE_GAP = 0 or PACE_WINDOW = 0
 * (the reset value) turns it off.
 *
 * Registers (64 bit, axi_ctrl):
 *   0 RW  PACE_GAP     min cycles between landing requests while sending
 *   1 RW  PACE_WINDOW  cycles after the last outgoing payload beat that count as sending
 *   2 RO  HOLD         cycles a landing request waited on the pacer
 *   3 RO  LANDINGS     landing requests passed
 */
module perf_rdma_pacer (
    input  logic        aclk,
    input  logic        aresetn,

    AXI4L.s             axi_ctrl,

    // Landing requests (rq_wr -> sq_wr): pass while land_ok
    input  logic        land_valid,
    input  logic        land_ready,
    output logic        land_ok,

    // An outgoing payload beat (this side is sending)
    input  logic        send_beat
);

localparam integer N_REGS = 4;
localparam integer ADDR_MSB = $clog2(N_REGS);
localparam integer ADDR_LSB = $clog2(AXIL_DATA_BITS/8);
localparam integer AXI_ADDR_BITS = ADDR_LSB + ADDR_MSB;

localparam integer PACE_GAP_REG    = 0;
localparam integer PACE_WINDOW_REG = 1;
localparam integer HOLD_REG        = 2;
localparam integer LANDINGS_REG    = 3;

logic [31:0] pace_gap, pace_window;
logic [63:0] cnt_hold, cnt_landings;

// -- Pacer ----------------------------------------------------------------
logic [31:0] since_land;    // cycles since the last landing request passed (saturating)
logic [31:0] since_send;    // cycles since the last outgoing payload beat (saturating)
logic        armed;         // a landing was offered and not yet taken: keep it valid
logic        sending, gap_ok;

assign sending = since_send < pace_window;
assign gap_ok  = (pace_gap == 0) || !sending || (since_land >= pace_gap);
assign land_ok = armed || gap_ok;

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        since_land   <= '1;
        since_send   <= '1;
        armed        <= 1'b0;
        cnt_hold     <= 0;
        cnt_landings <= 0;
    end
    else begin
        if (land_valid && land_ok && land_ready) begin
            since_land   <= 1;
            armed        <= 1'b0;
            cnt_landings <= cnt_landings + 1;
        end
        else begin
            if (since_land != '1) since_land <= since_land + 1;
            if (land_valid && land_ok) armed <= 1'b1;
        end

        if (send_beat)             since_send <= 0;
        else if (since_send != '1) since_send <= since_send + 1;

        if (land_valid && !land_ok) cnt_hold <= cnt_hold + 1;
    end
end

// -- AXI-Lite registers (perf_fpga_axi_ctrl_parser pattern) ------------------
logic [AXI_ADDR_BITS-1:0] axi_awaddr;
logic axi_awready;
logic [AXI_ADDR_BITS-1:0] axi_araddr;
logic axi_arready;
logic [1:0] axi_bresp;
logic axi_bvalid;
logic axi_wready;
logic [AXIL_DATA_BITS-1:0] axi_rdata;
logic [1:0] axi_rresp;
logic axi_rvalid;
logic aw_en;

logic ctrl_reg_rden;
logic ctrl_reg_wren;

assign ctrl_reg_wren = axi_wready && axi_ctrl.wvalid && axi_awready && axi_ctrl.awvalid;

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        pace_gap    <= 0;
        pace_window <= 0;
    end
    else if (ctrl_reg_wren) begin
        // Byte strobes: a 64-bit host store arrives as two 32-bit writes
        // (low half, then high half with zeros in the low lane)
        for (int i = 0; i < 4; i++) begin
            if (axi_ctrl.wstrb[i]) begin
                case (axi_awaddr[ADDR_LSB+:ADDR_MSB])
                    PACE_GAP_REG:    pace_gap[(i*8)+:8]    <= axi_ctrl.wdata[(i*8)+:8];
                    PACE_WINDOW_REG: pace_window[(i*8)+:8] <= axi_ctrl.wdata[(i*8)+:8];
                    default: ;
                endcase
            end
        end
    end
end

assign ctrl_reg_rden = axi_arready & axi_ctrl.arvalid & ~axi_rvalid;

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_rdata <= 0;
    end
    else if (ctrl_reg_rden) begin
        axi_rdata <= 0;
        case (axi_araddr[ADDR_LSB+:ADDR_MSB])
            PACE_GAP_REG:    axi_rdata[31:0] <= pace_gap;
            PACE_WINDOW_REG: axi_rdata[31:0] <= pace_window;
            HOLD_REG:        axi_rdata <= cnt_hold;
            LANDINGS_REG:    axi_rdata <= cnt_landings;
            default: ;
        endcase
    end
end

assign axi_ctrl.awready = axi_awready;
assign axi_ctrl.arready = axi_arready;
assign axi_ctrl.bresp = axi_bresp;
assign axi_ctrl.bvalid = axi_bvalid;
assign axi_ctrl.wready = axi_wready;
assign axi_ctrl.rdata = axi_rdata;
assign axi_ctrl.rresp = axi_rresp;
assign axi_ctrl.rvalid = axi_rvalid;

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_awready <= 1'b0;
        axi_awaddr <= 0;
        aw_en <= 1'b1;
    end
    else begin
        if (~axi_awready && axi_ctrl.awvalid && axi_ctrl.wvalid && aw_en) begin
            axi_awready <= 1'b1;
            aw_en <= 1'b0;
            axi_awaddr <= axi_ctrl.awaddr;
        end
        else if (axi_ctrl.bready && axi_bvalid) begin
            aw_en <= 1'b1;
            axi_awready <= 1'b0;
        end
        else begin
            axi_awready <= 1'b0;
        end
    end
end

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_arready <= 1'b0;
        axi_araddr  <= 0;
    end
    else begin
        if (~axi_arready && axi_ctrl.arvalid) begin
            axi_arready <= 1'b1;
            axi_araddr  <= axi_ctrl.araddr;
        end
        else begin
            axi_arready <= 1'b0;
        end
    end
end

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_bvalid  <= 0;
        axi_bresp   <= 2'b0;
    end
    else begin
        if (axi_awready && axi_ctrl.awvalid && ~axi_bvalid && axi_wready && axi_ctrl.wvalid) begin
            axi_bvalid <= 1'b1;
            axi_bresp  <= 2'b0;
        end
        else if (axi_ctrl.bready && axi_bvalid) begin
            axi_bvalid <= 1'b0;
        end
    end
end

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_wready <= 1'b0;
    end
    else begin
        if (~axi_wready && axi_ctrl.wvalid && axi_ctrl.awvalid && aw_en)
            axi_wready <= 1'b1;
        else
            axi_wready <= 1'b0;
    end
end

always_ff @(posedge aclk) begin
    if (aresetn == 1'b0) begin
        axi_rvalid <= 0;
        axi_rresp  <= 0;
    end
    else begin
        if (axi_arready && axi_ctrl.arvalid && ~axi_rvalid) begin
            axi_rvalid <= 1'b1;
            axi_rresp  <= 2'b0;
        end
        else if (axi_rvalid && axi_ctrl.rready) begin
            axi_rvalid <= 1'b0;
        end
    end
end

endmodule
