`timescale 1ns / 1ps
import lynxTypes::*;

/**
 * local_credits_host_rd: host reads in flight and the data FIFO behind them.
 * A fake DMA returns each issued request's data LAT cycles after issue, in
 * order (beat payload = running beat number).
 *  1. consumer stalled: exactly N_HOST_RD_OUTSTANDING PMTU reads go out, and
 *     the FIFO takes all their data (the DMA never sees tready low);
 *  2. consumer runs: every beat arrives, in order;
 *  3. LAT = 3000 (12 us): throughput = reads in flight x PMTU / latency.
 */
module tb_host_rd;

localparam integer BEATS_PMTU = PMTU_BYTES / 64;

logic aclk = 0, aresetn = 0;
always #2 aclk = ~aclk;

metaIntf #(.STYPE(req_t)) s_req (.*);
metaIntf #(.STYPE(req_t)) m_req (.*);
AXI4S  s_axis (.*);
AXI4SR m_axis [2] (.*);

local_credits_host_rd #(.N_DESTS(2)) dut (
    .s_req(s_req), .m_req(m_req), .s_axis(s_axis), .m_axis(m_axis),
    .aclk(aclk), .aresetn(aresetn)
);

// -- fake DMA ---------------------------------------------------------------
int unsigned LAT = 200;
longint cyc = 0;
typedef struct { int unsigned beats; longint t; } pend_t;
pend_t pend[$];
int unsigned issued = 0, dma_stalls = 0, bi = 0, seq_out = 0;

assign m_req.ready = 1'b1;

always @(negedge aclk) begin
    if (pend.size() > 0 && cyc >= pend[0].t + LAT) begin
        s_axis.tvalid = 1'b1;
        s_axis.tdata  = {480'h0, seq_out};
        s_axis.tkeep  = '1;
        s_axis.tlast  = (bi == pend[0].beats - 1);
    end else begin
        s_axis.tvalid = 1'b0;
        s_axis.tlast  = 1'b0;
    end
end

// -- consumer (dest 0; dest 1 unused) -----------------------------------------
logic cons_ready = 0;
int unsigned seq_in = 0, bad = 0, consumed = 0, max_outst = 0;
longint t_first = -1, t_last = -1;

always @(negedge aclk) begin
    m_axis[0].tready = cons_ready;
    m_axis[1].tready = 1'b1;
end

always @(posedge aclk) begin
    cyc <= cyc + 1;
    if (s_axis.tvalid && s_axis.tready) begin
        seq_out++; bi++;
        if (bi == pend[0].beats) begin void'(pend.pop_front()); bi = 0; end
    end
    else if (s_axis.tvalid && !s_axis.tready) dma_stalls++;

    if (m_req.valid && m_req.ready) begin
        pend.push_back('{m_req.data.len / 64, cyc});
        issued++;
    end

    if (m_axis[0].tvalid && m_axis[0].tready) begin
        if (m_axis[0].tdata[31:0] != seq_in) bad++;
        seq_in++; consumed++;
        if (t_first < 0) t_first = cyc;
        t_last = cyc;
    end
    if (issued - consumed / BEATS_PMTU > max_outst) max_outst = issued - consumed / BEATS_PMTU;
end

task automatic post(input longint unsigned vaddr, input int unsigned len);
    @(negedge aclk);
    s_req.valid = 1'b1;
    s_req.data = '0;
    s_req.data.opcode = LOCAL_READ;
    s_req.data.strm = STRM_HOST;
    s_req.data.pid = 1;
    s_req.data.dest = 0;
    s_req.data.last = 1'b1;
    s_req.data.vaddr = vaddr;
    s_req.data.len = len;
    do @(posedge aclk); while (!s_req.ready);
    @(negedge aclk);
    s_req.valid = 1'b0;
endtask

int fails = 0;
task automatic check(input string what, input bit ok);
    $display("%s %s", ok ? "  ok  " : "  FAIL", what);
    if (!ok) fails++;
endtask

// req_credits_rd's reset block has `else` without begin/end, so cred_reg_C
// is never reset in simulation (the FPGA powers it up at 0): start it at 0.
initial begin
    force dut.genblk1[0].inst_credits.cred_reg_C = 0;
    force dut.genblk1[1].inst_credits.cred_reg_C = 0;
    #10;
    release dut.genblk1[0].inst_credits.cred_reg_C;
    release dut.genblk1[1].inst_credits.cred_reg_C;
end

initial begin
    s_req.valid = 0; s_req.data = 0;
    repeat (20) @(posedge aclk);
    aresetn = 1;
    repeat (20) @(posedge aclk);
    $display("tb_host_rd: N_HOST_RD_OUTSTANDING = %0d, PMTU %0d B", N_HOST_RD_OUTSTANDING, PMTU_BYTES);

    // 1. consumer stalled
    LAT = 200;
    post(64'h1_0000_0000, 64 * PMTU_BYTES);
    repeat (20000) @(posedge aclk);
    check($sformatf("stalled consumer: %0d reads issued (want %0d)", issued, N_HOST_RD_OUTSTANDING), issued == N_HOST_RD_OUTSTANDING);
    check($sformatf("DMA never backpressured (%0d stall cycles)", dma_stalls), dma_stalls == 0);

    // 2. drain
    cons_ready = 1;
    wait (consumed == 64 * BEATS_PMTU);
    repeat (100) @(posedge aclk);
    check($sformatf("all %0d beats delivered, %0d out of order", consumed, bad), bad == 0 && consumed == 64 * BEATS_PMTU);
    check($sformatf("max reads in flight %0d (want %0d)", max_outst, N_HOST_RD_OUTSTANDING), max_outst == N_HOST_RD_OUTSTANDING);
    check($sformatf("DMA never backpressured (%0d stall cycles)", dma_stalls), dma_stalls == 0);

    // 3. throughput at 12 us latency
    begin
        real got, want;
        int unsigned c0 = consumed;
        LAT = 3000; t_first = -1;
        post(64'h2_0000_0000, 512 * PMTU_BYTES);
        wait (consumed == c0 + 512 * BEATS_PMTU);
        got  = real'(512 * BEATS_PMTU) / real'(t_last - t_first + 1);
        want = real'(N_HOST_RD_OUTSTANDING * BEATS_PMTU) / real'(LAT + BEATS_PMTU);
        if (want > 1.0) want = 1.0;
        check($sformatf("12 us latency: %.3f beats/cycle = %.2f GB/s (expect ~%.3f)", got, got * 64 * 0.25, want),
              got > 0.85 * want && got < 1.15 * want);
        check($sformatf("all beats in order (%0d out of order)", bad), bad == 0);
    end

    $display("tb_host_rd: %s", fails ? "FAILED" : "PASSED");
    $finish;
end

initial begin #50ms; $display("tb_host_rd: TIMEOUT (issued %0d consumed %0d)", issued, consumed); $finish; end

endmodule
