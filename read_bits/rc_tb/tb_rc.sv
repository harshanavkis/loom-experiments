`timescale 1ps/1ps
/**
 * tb_rc: the PCIe block's receive path for host read data (pcie4c_ip_512b_rc_intfc, the IP's own code), with loom_bytes' 245 loads of
 * the HACC test: each is answered by a 76 B packet (12 B header + the 64 B line) that starts in the lower or the upper 256 bits.
 * FAULT = 1: the three registers the new U55C build put on die-crossing sites (lower[150], upper[151], upper[153]) always deliver 0.
 */
module tb_rc;
    parameter FAULT = 0;
    reg c2 = 0, c1 = 0, en = 0, rst = 0;
    always #1000 c2 = ~c2;                                              // 500 MHz
    always @(posedge c2) begin c1 = ~c1; en <= #100 c1 ? 1'b0 : 1'b1; end   // 250 MHz, edges together; en = 1 at the common rising edge
    reg [255:0] d = 0; reg v = 0, last = 0; reg [74:0] u = 0; reg [7:0] k = 0;
    wire [511:0] o; wire ov, ol; wire [160:0] ou; wire [15:0] ok; wire [21:0] rdy;
    design_static_qdma_0_0_pcie4c_ip_512b_rc_intfc #(.AXI4_USER_RC_TUSER_WIDTH(161)) dut (.user_clk2_i(c2), .user_clk_i(c1), .user_clk_en_i(en), .reset_n_user_clk_i(rst),
        .reset_n_user_clk2_i(rst), .link_down_reset_i(1'b0), .attr_straddle_en_i(1'b0), .attr_4tlp_straddle_en_i(1'b0), .attr_alignment_mode_i(2'b00),
        .m_axis_rc_tdata_o(o), .m_axis_rc_tvalid_o(ov), .m_axis_rc_tuser_o(ou), .m_axis_rc_tlast_o(ol), .m_axis_rc_tkeep_o(ok), .m_axis_rc_tready_i(1'b1),
        .core_rc_tdata_i(d), .core_rc_tvalid_i(v), .core_rc_tuser_i(u), .core_rc_tlast_i(last), .core_rc_tkeep_i(k), .core_rc_tready_o(rdy),
        .compl_delivered_o(), .compl_delivered_tag0_o(), .compl_delivered_tag1_o());
    generate if (FAULT) initial begin
        force dut.fifo_in_data[150] = 1'b0; force dut.fifo_in_data[310 + 151] = 1'b0; force dut.fifo_in_data[310 + 153] = 1'b0;
    end endgenerate
    reg [1023:0] got; integer nb = 0; reg done = 0;
    always @(posedge c1) if (ov) begin got[512 * nb +: 512] = o; nb = nb + 1; if (ol) done = 1; end
    function [7:0] pb(input integer i); pb = ((i * 7 + 17) ^ (i >> 8)); endfunction   // loom_bytes' pattern
    task send(input [607:0] p, input half);                             // half: the first 256 bits go to the upper register
        integer j;
        begin
            @(negedge c2); while (en !== (half ? 1'b0 : 1'b1)) @(negedge c2);
            for (j = 0; j < 3; j = j + 1) begin
                d = (j < 2) ? p[256 * j +: 256] : {160'd0, p[607:512]}; v = 1; last = (j == 2); k = (j < 2) ? 8'hFF : 8'h07;
                u = 0; u[31:0] = (j == 0) ? 32'hFFFFF000 : (j == 1) ? 32'hFFFFFFFF : 32'h00000FFF; u[32] = (j == 0); u[34] = (j == 2); u[37:35] = (j == 2) ? 3'd2 : 3'd0;
                @(negedge c2);
            end
            v = 0; last = 0; d = 0; u = 0; k = 0;
        end
    endtask
    integer s, o1, i, h, n = 0, bad = 0, w[0:511], z[0:511], mix = 0, g0, g1, t; reg [511:0] L, R, x;
    initial begin
        for (i = 0; i < 512; i = i + 1) begin w[i] = 0; z[i] = 0; end
        #20000 rst = 1; #200000;
        for (h = 0; h < 2; h = h + 1) for (s = 1; s <= 8; s = s * 2) for (o1 = 0; o1 + s <= 64; o1 = o1 + 1) begin
            for (i = 0; i < 64; i = i + 1) L[8 * i +: 8] = pb(131072 + 64 * o1 + i);
            nb = 0; done = 0; send({L, 96'h0000_0000_0010_0040_0000_0000}, h[0]);
            for (t = 0; t < 60 && !done; t = t + 1) @(posedge c1); #500;
            if (!done) begin $display("NO PACKET size %0d byte %0d half %0d", s, o1, h); $finish; end
            R = got[607:96]; x = 0; for (i = 8 * o1; i < 8 * (o1 + s); i = i + 1) x[i] = R[i] ^ L[i];
            n = n + 1; g0 = x[54] | x[311] | x[313]; g1 = x[55] | x[57] | x[310];
            if (x != 0) begin bad = bad + 1; if (g0 && g1) mix = mix + 1;
                if (bad <= 3 || (h == 1 && bad < 78 && bad > 74)) $display("  %0d B at byte %0d, packet starts in the %s half: xor of the load %h", s, o1, h ? "upper" : "lower", (x >> (8 * o1)) & 64'hFFFFFFFFFFFFFFFF); end
            for (i = 0; i < 512; i = i + 1) if (x[i]) begin if (L[i]) w[i] = w[i] + 1; else z[i] = z[i] + 1; end
            repeat (6) @(posedge c1);
        end
        $display("RC FAULT=%0d: %0d loads, %0d wrong, both groups mixed %0d", FAULT, n, bad, mix);
        for (i = 0; i < 512; i = i + 1) if (w[i] + z[i] != 0) $display("  line bit %0d: 1 read as 0 %0d times, 0 read as 1 %0d times", i, w[i], z[i]);
        $finish;
    end
endmodule
