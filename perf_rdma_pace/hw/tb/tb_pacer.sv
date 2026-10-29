`timescale 1ns / 1ps
import lynxTypes::*;

/**
 * perf_rdma_pacer:
 *  1. reset (off): landings pass every cycle;
 *  2. registers write/read back over AXI-Lite;
 *  3. while sending, landings are spaced exactly PACE_GAP cycles;
 *  4. sending stops: after PACE_WINDOW cycles landings pass every cycle again;
 *  5. a landing offered while the shell is not ready stays offered until taken;
 *  6. HOLD and LANDINGS count what the TB saw.
 */
module tb_pacer;

logic aclk = 0, aresetn = 0;
always #2 aclk = ~aclk;

AXI4L axi (.*);
logic land_valid = 0, land_ready = 1, send_beat = 0, land_ok;

perf_rdma_pacer dut (
    .aclk(aclk), .aresetn(aresetn), .axi_ctrl(axi),
    .land_valid(land_valid), .land_ready(land_ready), .land_ok(land_ok), .send_beat(send_beat)
);

longint cyc = 0, last_acc = -1;
int unsigned accepted = 0, hold = 0, min_gap = '1, ok_dropped = 0;
logic offered_q = 0;
always @(posedge aclk) begin
    cyc <= cyc + 1;
    if (land_valid && land_ok && land_ready) begin
        accepted++;
        if (last_acc >= 0 && cyc - last_acc < min_gap) min_gap = cyc - last_acc;
        last_acc = cyc;
    end
    if (land_valid && !land_ok) hold++;
    // valid stability: once offered (valid && ok, not taken) it must stay ok
    if (offered_q && !land_ok) ok_dropped++;
    offered_q = land_valid && land_ok && !land_ready;
end

task automatic axil_write(input int r, input longint unsigned v);
    @(negedge aclk);
    axi.awaddr = r * 8; axi.awvalid = 1; axi.wdata = v; axi.wstrb = '1; axi.wvalid = 1; axi.bready = 1;
    do @(posedge aclk); while (!axi.awready);
    @(negedge aclk); axi.awvalid = 0; axi.wvalid = 0;
    do @(posedge aclk); while (!axi.bvalid);
    @(negedge aclk); axi.bready = 0;
endtask

// What the host's 64-bit store becomes: two 32-bit writes, low half first,
// then the high half (+4) with zeros in the low lane
task automatic axil_write_split(input int r, input longint unsigned v);
    @(negedge aclk);
    axi.awaddr = r * 8; axi.awvalid = 1; axi.wdata = {32'h0, v[31:0]}; axi.wstrb = 8'h0f; axi.wvalid = 1; axi.bready = 1;
    do @(posedge aclk); while (!axi.awready);
    @(negedge aclk); axi.awvalid = 0; axi.wvalid = 0;
    do @(posedge aclk); while (!axi.bvalid);
    @(negedge aclk);
    axi.awaddr = r * 8 + 4; axi.awvalid = 1; axi.wdata = {v[63:32], 32'h0}; axi.wstrb = 8'hf0; axi.wvalid = 1;
    do @(posedge aclk); while (!axi.awready);
    @(negedge aclk); axi.awvalid = 0; axi.wvalid = 0;
    do @(posedge aclk); while (!axi.bvalid);
    @(negedge aclk); axi.bready = 0;
endtask

task automatic axil_read(input int r, output longint unsigned v);
    @(negedge aclk);
    axi.araddr = r * 8; axi.arvalid = 1; axi.rready = 1;
    do @(posedge aclk); while (!axi.arready);
    @(negedge aclk); axi.arvalid = 0;
    do @(posedge aclk); while (!axi.rvalid);
    v = axi.rdata;
    @(negedge aclk); axi.rready = 0;
endtask

int fails = 0;
task automatic check(input string what, input bit ok);
    $display("%s %s", ok ? "  ok  " : "  FAIL", what);
    if (!ok) fails++;
endtask

// send beats every 50 cycles while `sending_on`
bit sending_on = 0;
always @(negedge aclk) send_beat = sending_on && (cyc % 50 == 0);

initial begin
    longint unsigned v;
    int unsigned a0, h0;
    axi.awvalid = 0; axi.wvalid = 0; axi.bready = 0; axi.arvalid = 0; axi.rready = 0;
    axi.awaddr = 0; axi.araddr = 0; axi.wdata = 0; axi.wstrb = 0;
    axi.awprot = 0; axi.arprot = 0; axi.awqos = 0; axi.arqos = 0; axi.awregion = 0; axi.arregion = 0;
    repeat (10) @(posedge aclk);
    aresetn = 1;

    // 1. off at reset, even while sending
    sending_on = 1;
    @(negedge aclk) land_valid = 1;
    a0 = accepted; repeat (100) @(posedge aclk);
    check($sformatf("reset (off): %0d landings in 100 cycles", accepted - a0), accepted - a0 >= 99);

    // 2. registers
    @(negedge aclk) land_valid = 0;
    axil_write(0, 100); axil_write(1, 1000);
    axil_read(0, v); check($sformatf("PACE_GAP reads back %0d", v), v == 100);
    axil_read(1, v); check($sformatf("PACE_WINDOW reads back %0d", v), v == 1000);

    // 2b. the split form the host actually sends
    axil_write_split(0, 77); axil_write_split(1, 4321);
    axil_read(0, v); check($sformatf("split 64-bit write: PACE_GAP %0d (want 77)", v), v == 77);
    axil_read(1, v); check($sformatf("split 64-bit write: PACE_WINDOW %0d (want 4321)", v), v == 4321);
    axil_write(0, 100); axil_write(1, 1000);

    // 3. paced while sending
    repeat (200) @(posedge aclk);
    min_gap = '1; last_acc = -1;
    @(negedge aclk) land_valid = 1;
    a0 = accepted; repeat (2050) @(posedge aclk);
    check($sformatf("sending: %0d landings in 2050 cycles, min spacing %0d (gap 100)", accepted - a0, min_gap),
          min_gap == 100 && (accepted - a0) >= 20 && (accepted - a0) <= 21);

    // 4. sending stops -> unpaced after the window
    sending_on = 0;
    repeat (1100) @(posedge aclk);
    a0 = accepted; repeat (100) @(posedge aclk);
    check($sformatf("not sending for > window: %0d landings in 100 cycles", accepted - a0), accepted - a0 >= 99);

    // 5. offered while not ready: stays offered until taken
    sending_on = 1;
    @(negedge aclk) land_ready = 0;
    repeat (400) @(posedge aclk);
    @(negedge aclk) land_ready = 1;
    repeat (300) @(posedge aclk);
    check($sformatf("offer held while not ready (%0d drops of land_ok)", ok_dropped), ok_dropped == 0);

    // 6. counters
    @(negedge aclk) land_valid = 0;
    repeat (5) @(posedge aclk);
    axil_read(3, v); check($sformatf("LANDINGS %0d = seen %0d", v, accepted), v == accepted);
    axil_read(2, v); check($sformatf("HOLD %0d = seen %0d", v, hold), v == hold);

    // off again
    axil_write(0, 0);
    @(negedge aclk) land_valid = 1;
    a0 = accepted; repeat (100) @(posedge aclk);
    check($sformatf("PACE_GAP 0 (off) while sending: %0d landings in 100 cycles", accepted - a0), accepted - a0 >= 99);

    $display("tb_pacer: %s", fails ? "FAILED" : "PASSED");
    $finish;
end

endmodule
