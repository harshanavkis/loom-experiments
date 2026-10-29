`timescale 1ns / 1ps
import lynxTypes::*;

/**
 * mmu_arbiter as mmu_top instantiates it for host reads
 * (N_OUTS = N_HOST_RD_OUTSTANDING): with no DMA completions exactly N_OUTS
 * requests go out; each completion lets exactly one more through; done is
 * routed back to the requester.
 */
module tb_mmu_arb;

logic aclk = 0, aresetn = 0;
always #2 aclk = ~aclk;

dmaIntf s_req [N_REGIONS] (.aclk(aclk));
dmaIntf m_req (.aclk(aclk));
metaIntf #(.STYPE(mux_host_t)) m_mux (.*);

mmu_arbiter #(.N_OUTS(N_HOST_RD_OUTSTANDING)) dut (
    .aclk(aclk), .aresetn(aresetn), .s_req(s_req), .m_req(m_req), .m_mux(m_mux)
);

int unsigned issued = 0, dones_back = 0;
logic done = 0;

assign m_req.ready = 1'b1;
assign m_req.rsp.done = done;
assign m_mux.ready = 1'b1;

always @(negedge aclk) begin
    s_req[0].valid = aresetn;
    s_req[0].req = '0;
    s_req[0].req.len = PMTU_BYTES;
    s_req[0].req.last = 1'b1;
end

always @(posedge aclk) begin
    if (m_req.valid && m_req.ready) issued++;
    if (s_req[0].rsp.done) dones_back++;
end

int fails = 0;
task automatic check(input string what, input bit ok);
    $display("%s %s", ok ? "  ok  " : "  FAIL", what);
    if (!ok) fails++;
endtask

initial begin
    $display("tb_mmu_arb: N_OUTS = N_HOST_RD_OUTSTANDING = %0d (N_OUTSTANDING %0d)", N_HOST_RD_OUTSTANDING, N_OUTSTANDING);
    repeat (10) @(posedge aclk);
    aresetn = 1;
    repeat (2000) @(posedge aclk);
    check($sformatf("no completions: %0d issued (want %0d)", issued, N_HOST_RD_OUTSTANDING), issued == N_HOST_RD_OUTSTANDING);
    for (int k = 0; k < 5; k++) begin
        @(negedge aclk) done = 1;
        @(negedge aclk) done = 0;
        repeat (200) @(posedge aclk);
    end
    check($sformatf("5 completions: %0d issued (want %0d)", issued, N_HOST_RD_OUTSTANDING + 5), issued == N_HOST_RD_OUTSTANDING + 5);
    check($sformatf("5 completions routed back (%0d)", dones_back), dones_back == 5);
    $display("tb_mmu_arb: %s", fails ? "FAILED" : "PASSED");
    $finish;
end

endmodule
