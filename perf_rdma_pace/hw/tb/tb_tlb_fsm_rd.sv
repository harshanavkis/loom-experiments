`timescale 1ns / 1ps
import lynxTypes::*;

/**
 * The read tlb_fsm as mmu_region_top instantiates it
 * (N_ACTV = max(N_HOST_RD_OUTSTANDING, N_TLB_ACTV)), every lookup a large-page
 * hit: with no DMA completions exactly N_ACTV PMTU requests go out; each
 * completion lets one more through and reports one host completion.
 */
module tb_tlb_fsm_rd;

localparam integer N_ACTV = N_HOST_RD_OUTSTANDING > N_TLB_ACTV ? N_HOST_RD_OUTSTANDING : N_TLB_ACTV;
localparam integer PHY_L_BITS = PADDR_BITS - PG_L_BITS;
localparam integer PHY_S_BITS = PADDR_BITS - PG_S_BITS;
localparam integer TAG_L_BITS = VADDR_BITS - TLB_L_ORDER - PG_L_BITS;
localparam integer TAG_S_BITS = VADDR_BITS - TLB_S_ORDER - PG_S_BITS;
localparam integer TLB_L_DATA_BITS = TAG_L_BITS + PID_BITS + 2 + PHY_L_BITS + HPID_BITS;
localparam integer TLB_S_DATA_BITS = TAG_S_BITS + PID_BITS + 2 + PHY_S_BITS + HPID_BITS;

logic aclk = 0, aresetn = 0;
always #2 aclk = ~aclk;

tlbIntf #(.TLB_INTF_DATA_BITS(TLB_L_DATA_BITS)) lTlb ();
tlbIntf #(.TLB_INTF_DATA_BITS(TLB_S_DATA_BITS)) sTlb ();
metaIntf #(.STYPE(ack_t)) m_host_done (.*);
dmaIntf m_HDMA (.aclk(aclk));
metaIntf #(.STYPE(req_t)) s_req (.*);
metaIntf #(.STYPE(irq_pft_t)) m_pfault (.*);
metaIntf #(.STYPE(pf_t)) s_pfault (.*);
metaIntf #(.STYPE(inv_t)) s_invldt (.*);
metaIntf #(.STYPE(irq_inv_t)) m_invldt (.*);
logic lock, unlock;
logic [1:0] mutex;
logic [LEN_BITS-1:0] pf_rng;
logic [4:0] dbg;

tlb_fsm #(.ID_REG(0), .RDWR(0), .N_ACTV(N_ACTV)) dut (
    .aclk(aclk), .aresetn(aresetn),
    .lTlb(lTlb), .sTlb(sTlb),
    .m_host_done(m_host_done), .m_HDMA(m_HDMA),
    .s_req(s_req),
    .m_pfault(m_pfault), .m_pfault_rng(pf_rng), .s_pfault(s_pfault),
    .s_invldt(s_invldt), .m_invldt(m_invldt),
    .lock(lock), .unlock(unlock), .mutex(mutex),
    .dbg(dbg)
);

// The mutex as mmu_region_top has it, with only the read FSM asking
always_ff @(posedge aclk) begin
    if (!aresetn) mutex <= 2'b01;
    else if (mutex[0]) begin if (lock) mutex <= 2'b00; end
    else if (unlock) mutex <= 2'b01;
end

// Every lookup hits a large page
assign lTlb.hit = 1'b1;   // the real TLB answers a few cycles after the lookup and holds it
assign lTlb.data = '0;
assign sTlb.hit = 1'b0;
assign sTlb.data = '0;

logic done = 0;
assign m_HDMA.ready = 1'b1;
assign m_HDMA.rsp.done = done;
assign m_host_done.ready = 1'b1;
assign m_pfault.ready = 1'b1;
assign m_invldt.ready = 1'b1;
initial begin s_pfault.valid = 0; s_pfault.data = 0; s_invldt.valid = 0; s_invldt.data = 0; end

int unsigned issued = 0, host_dones = 0, accepted = 0;
longint unsigned va = 64'h1_0000_0000;

always @(negedge aclk) begin
    s_req.valid = aresetn;
    s_req.data = '0;
    s_req.data.opcode = LOCAL_READ;
    s_req.data.strm = STRM_HOST;
    s_req.data.pid = 1;
    s_req.data.last = 1'b1;
    s_req.data.vaddr = va;
    s_req.data.len = PMTU_BYTES;
end

always @(posedge aclk) begin
    if (s_req.valid && s_req.ready) begin accepted++; va = va + PMTU_BYTES; end
    if (m_HDMA.valid && m_HDMA.ready) issued++;
    if (m_host_done.valid) host_dones++;
end

int fails = 0;
task automatic check(input string what, input bit ok);
    $display("%s %s", ok ? "  ok  " : "  FAIL", what);
    if (!ok) fails++;
endtask

initial begin
    $display("tb_tlb_fsm_rd: N_ACTV = %0d (N_HOST_RD_OUTSTANDING %0d, N_TLB_ACTV %0d)", N_ACTV, N_HOST_RD_OUTSTANDING, N_TLB_ACTV);
    repeat (10) @(posedge aclk);
    aresetn = 1;
    repeat (3000) @(posedge aclk);
    check($sformatf("no completions: %0d DMA requests (want %0d)", issued, N_ACTV), issued == N_ACTV);
    for (int k = 0; k < 5; k++) begin
        @(negedge aclk) done = 1;
        @(negedge aclk) done = 0;
        repeat (200) @(posedge aclk);
    end
    check($sformatf("5 completions: %0d DMA requests (want %0d)", issued, N_ACTV + 5), issued == N_ACTV + 5);
    check($sformatf("5 host completions reported (%0d)", host_dones), host_dones == 5);
    $display("tb_tlb_fsm_rd: %s", fails ? "FAILED" : "PASSED");
    $finish;
end

endmodule
