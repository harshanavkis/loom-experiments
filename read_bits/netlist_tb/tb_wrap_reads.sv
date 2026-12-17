`timescale 1ns / 1ps
import lynxTypes::*;
/**
 * tb_wrap_reads: the answering card's side of a load, on the whole switch block (design_user_wrapper_0: the switch with the
 * shell's read buffer) - our code, or the circuit Vivado built out of a routed checkpoint (with real wire delays if an SDF is
 * given). A get request comes in from the network, the block reads host memory (mock: the bytes packed from lane 0, as the
 * shell's DMA read delivers them) and must send the line back with every byte on its lane, the rest zero.
 * Requests as loom_bytes' loads arrive: one at a time, 64 - o bytes from byte o of a line, random lines of random data.
 *   +P=<clock period, ps> (4000)  +ROUNDS=<n> (4: 64 loads each)  +SEED=<n>
 */
interface wrap_if;
    logic aclk = 0, dclk = 0; logic [0:0] aresetn = 0;
    logic [63:0] axi_ctrl_araddr = 0, axi_ctrl_awaddr = 0, axi_ctrl_rdata, axi_ctrl_wdata = 0; logic [2:0] axi_ctrl_arprot = 0, axi_ctrl_awprot = 0;
    logic axi_ctrl_arready, axi_ctrl_arvalid = 0, axi_ctrl_awready, axi_ctrl_awvalid = 0, axi_ctrl_bready = 1, axi_ctrl_bvalid, axi_ctrl_rready = 1, axi_ctrl_rvalid, axi_ctrl_wready, axi_ctrl_wvalid = 0;
    logic [1:0] axi_ctrl_bresp, axi_ctrl_rresp; logic [7:0] axi_ctrl_wstrb = 0; logic [14:0] dbg_host_out = 0;
    logic [5:0] axi_udata_arid = 0, axi_udata_awid = 0, axi_udata_bid, axi_udata_rid; logic [63:0] axi_udata_araddr = 0, axi_udata_awaddr = 0, axi_udata_wstrb = 0;
    logic [1:0] axi_udata_arburst = 1, axi_udata_awburst = 1, axi_udata_bresp, axi_udata_rresp; logic [0:0] axi_udata_arlock = 0, axi_udata_awlock = 0;
    logic [3:0] axi_udata_arcache = 0, axi_udata_arqos = 0, axi_udata_arregion = 0, axi_udata_awcache = 0, axi_udata_awqos = 0, axi_udata_awregion = 0;
    logic [7:0] axi_udata_arlen = 0, axi_udata_awlen = 0; logic [2:0] axi_udata_arprot = 0, axi_udata_arsize = 6, axi_udata_awprot = 0, axi_udata_awsize = 6;
    logic axi_udata_arvalid = 0, axi_udata_arready, axi_udata_awvalid = 0, axi_udata_awready, axi_udata_wlast = 0, axi_udata_wvalid = 0, axi_udata_wready, axi_udata_bvalid, axi_udata_bready = 1, axi_udata_rlast, axi_udata_rvalid, axi_udata_rready = 1;
    logic [511:0] axi_udata_wdata = 0, axi_udata_rdata;
    logic notify_valid, notify_ready = 1; irq_not_t notify_data;
    logic host_sq_valid = 0, host_sq_ready; dreq_t host_sq_data = '0;
    logic bpss_rd_sq_valid, bpss_rd_sq_ready = 1, bpss_wr_sq_valid, bpss_wr_sq_ready = 1; req_t bpss_rd_sq_data, bpss_wr_sq_data;
    logic bpss_rd_cq_valid = 0, bpss_rd_cq_ready, bpss_wr_cq_valid = 0, bpss_wr_cq_ready; ack_t bpss_rd_cq_data = '0, bpss_wr_cq_data = '0;
    logic [511:0] axis_host_sink_tdata = 0, axis_host_src_tdata; logic [63:0] axis_host_sink_tkeep = 0, axis_host_src_tkeep;
    logic axis_host_sink_tlast = 0, axis_host_sink_tready, axis_host_sink_tvalid = 0, axis_host_src_tlast, axis_host_src_tready = 1, axis_host_src_tvalid;
    logic rdma_sq_valid, rdma_sq_ready = 1; dreq_t rdma_sq_data; logic rdma_cq_valid = 0, rdma_cq_ready; ack_t rdma_cq_data = '0;
    logic rdma_rq_rd_valid = 0, rdma_rq_rd_ready, rdma_rq_wr_valid = 0, rdma_rq_wr_ready; req_t rdma_rq_rd_data = '0, rdma_rq_wr_data = '0;
    logic axis_rdma_sink_tlast = 0, axis_rdma_sink_tready, axis_rdma_sink_tvalid = 0; logic [511:0] axis_rdma_sink_tdata = 0; logic [63:0] axis_rdma_sink_tkeep = 0;
    logic axis_rdma_src_req_tlast, axis_rdma_src_req_tready = 1, axis_rdma_src_req_tvalid; logic [511:0] axis_rdma_src_req_tdata; logic [63:0] axis_rdma_src_req_tkeep;
    logic axis_rdma_src_rsp_tlast, axis_rdma_src_rsp_tready = 1, axis_rdma_src_rsp_tvalid; logic [511:0] axis_rdma_src_rsp_tdata; logic [63:0] axis_rdma_src_rsp_tkeep;
    logic rst_d = 0, nrst_d = 1;                                       // the registered reset of the blocks next door (extra ports)
    always @(posedge aclk) begin rst_d <= aresetn[0]; nrst_d <= ~aresetn[0]; end
    logic S_BSCAN_drck = 0, S_BSCAN_shift = 0, S_BSCAN_tdi = 0, S_BSCAN_update = 0, S_BSCAN_sel = 0, S_BSCAN_tdo, S_BSCAN_tms = 0, S_BSCAN_tck = 0, S_BSCAN_runtest = 0, S_BSCAN_reset = 0, S_BSCAN_capture = 0, S_BSCAN_bscanid_en = 0;
endinterface

module tb_wrap_reads;
    wrap_if w();
`ifdef RTL
    rtl_shim dut_s (w);
`else
    netlist_shim dut_s (w);
`endif
    int P = 4000, ROUNDS = 4, SEED = 1;
    real hp;
    initial begin
        void'($value$plusargs("P=%d", P)); void'($value$plusargs("ROUNDS=%d", ROUNDS)); void'($value$plusargs("SEED=%d", SEED));
        hp = P / 2000.0;
        forever begin #(hp) w.aclk = 1; #(hp) w.aclk = 0; end
    end
    localparam logic [47:0] X7 = 48'h7e70_0000_0000;
    function automatic logic [511:0] hline(input logic [47:0] a);     // host memory: random data (splitmix64 of the word's address)
        for (int l = 0; l < 8; l++) begin
            logic [63:0] x;
            x = 64'({a[47:6], 6'd0}) + 64'(8*l) + 64'h9e3779b97f4a7c15;
            x = (x ^ (x >> 30)) * 64'hbf58476d1ce4e5b9; x = (x ^ (x >> 27)) * 64'h94d049bb133111eb;
            hline[64*l +: 64] = x ^ (x >> 31);
        end
    endfunction
    logic [63:0] rs;
    function automatic int rnd(input int n);                           // the next random number below n
        rs = rs + 64'h9e3779b97f4a7c15;
        rnd = int'(hline({rs[47:6], 6'd0}) & 512'h7fff_ffff) % n;
    endfunction
    // all outputs are sampled at the falling edge and all inputs change there: half a period from the block's clock edge
    task automatic csr_wr(input int word, input logic [63:0] d);
        bit a = 0, b = 0;
        @(negedge w.aclk); w.axi_ctrl_awaddr = 64'(word * 8); w.axi_ctrl_wdata = d; w.axi_ctrl_wstrb = '1; w.axi_ctrl_awvalid = 1; w.axi_ctrl_wvalid = 1;
        #(0.01);
        while (!(w.axi_ctrl_awready === 1 && w.axi_ctrl_wready === 1)) begin @(negedge w.aclk); #(0.01); end
        @(negedge w.aclk); w.axi_ctrl_awvalid = 0; w.axi_ctrl_wvalid = 0;
        repeat (6) @(negedge w.aclk);
    endtask
    req_t rdq [$];
    always @(negedge w.aclk) if (w.aresetn[0] === 1 && w.bpss_rd_sq_valid === 1) rdq.push_back(w.bpss_rd_sq_data);    // ready is always 1
    int nacks = 0;
    always @(negedge w.aclk) begin                                     // the far card acknowledges every packet
        w.rdma_cq_valid = 0;
        if (nacks > 0) begin w.rdma_cq_valid = 1; w.rdma_cq_data = '0; w.rdma_cq_data.remote = 1; w.rdma_cq_data.strm = STRM_RDMA; w.rdma_cq_data.opcode = 5'(RC_ACK); nacks--; end
        if (w.aresetn[0] === 1 && w.rdma_sq_valid === 1) nacks++;
    end
    logic [511:0] outq [$];
    always @(negedge w.aclk) if (w.aresetn[0] === 1 && w.axis_rdma_src_req_tvalid === 1) outq.push_back(w.axis_rdma_src_req_tdata);

    initial forever begin                                              // host reads: the bytes asked for, packed from lane 0
        @(negedge w.aclk);
        if (rdq.size() != 0) begin
            req_t r; int n; logic [511:0] d;
            r = rdq.pop_front(); n = int'(r.len);
            repeat (120) @(negedge w.aclk);
            d = hline(r.vaddr) >> (8 * r.vaddr[5:0]);
            w.axis_host_sink_tdata = (n >= 64) ? d : d & ((512'd1 << (8 * n)) - 1);
            w.axis_host_sink_tkeep = (n >= 64) ? '1 : (64'd1 << n) - 1;
            w.axis_host_sink_tlast = 1; w.axis_host_sink_tvalid = 1; #(0.01);
            while (w.axis_host_sink_tready !== 1) begin @(negedge w.aclk); #(0.01); end
            @(negedge w.aclk); w.axis_host_sink_tvalid = 0; w.axis_host_sink_tlast = 0;
        end
    end

    int bad = 0, lost = 0, total = 0, w10 [512], w01 [512], wx [512], n1 [512], n0 [512];
    initial begin
        logic [47:0] a; logic [511:0] h, want, got; int t;
        foreach (w10[i]) begin w10[i] = 0; w01[i] = 0; wx[i] = 0; n1[i] = 0; n0[i] = 0; end
        #(0.5); rs = 64'(SEED) * 64'h9e3779b97f4a7c15;
        repeat (60) @(negedge w.aclk); #(100); @(negedge w.aclk); w.aresetn = 1;
        repeat (200) @(negedge w.aclk);
        csr_wr(176, 7); csr_wr(177, 1); csr_wr(178, 7); csr_wr(179, 64'(X7)); csr_wr(180, 64'h40_0000); csr_wr(181, 1);   // export 7
        csr_wr(184, 5);
        repeat (50) @(negedge w.aclk);
        for (int q = 0; q < ROUNDS; q++) for (int o = 0; o < 64; o++) begin
            a = 48'(64 * rnd(65536) + o);
            h = '0; h[63:0] = {28'd0, 28'd8, 8'd3}; h[127:64] = {16'd0, 8'd7, 40'(a)}; h[191:128] = {16'(64 - o), 8'hFE, 40'((o % 64) * 8192)};
            outq.delete();
            @(negedge w.aclk); w.rdma_rq_wr_data = '0; w.rdma_rq_wr_data.pid = 2; w.rdma_rq_wr_data.vaddr = {8'hFF, 40'd0}; w.rdma_rq_wr_data.len = 64; w.rdma_rq_wr_data.last = 1;
            w.rdma_rq_wr_data.opcode = 5'(RC_RDMA_WRITE_ONLY); w.rdma_rq_wr_data.strm = STRM_RDMA; w.rdma_rq_wr_valid = 1; #(0.01);
            while (w.rdma_rq_wr_ready !== 1) begin @(negedge w.aclk); #(0.01); end
            @(negedge w.aclk); w.rdma_rq_wr_valid = 0;
            w.axis_rdma_sink_tdata = h; w.axis_rdma_sink_tkeep = '1; w.axis_rdma_sink_tlast = 1; w.axis_rdma_sink_tvalid = 1; #(0.01);
            while (w.axis_rdma_sink_tready !== 1) begin @(negedge w.aclk); #(0.01); end
            @(negedge w.aclk); w.axis_rdma_sink_tvalid = 0;
            for (t = 0; t < 1500 && outq.size() == 0; t++) @(negedge w.aclk);
            total++;
            if (outq.size() == 0) begin lost++; if (lost < 4) $display("LOST round %0d byte %0d: no answer", q, o); if (lost > 5) break; continue; end
            got = outq.pop_front(); want = hline(X7 + a);
            for (int i = 0; i < 512; i++) if (i < 8 * o) want[i] = 0;
            for (int i = 0; i < 512; i++) begin
                if (want[i]) n1[i]++; else n0[i]++;
                if (got[i] === 1'bx || got[i] === 1'bz) wx[i]++;
                else if (want[i] && !got[i]) w10[i]++;
                else if (!want[i] && got[i]) w01[i]++;
            end
            if (got !== want) begin bad++; if (bad <= 6) $display("WRONG round %0d byte %0d: xor %h", q, o, got ^ want); end
            repeat (20) @(negedge w.aclk);
        end
        $display("SIM P=%0d ps: %0d loads, %0d wrong, %0d without an answer", P, total, bad, lost);
        for (int i = 0; i < 512; i++) if (w10[i] + w01[i] + wx[i] != 0)
            $display("  line bit %0d: 1 read as 0: %0d of %0d, 0 read as 1: %0d of %0d, unknown %0d", i, w10[i], n1[i], w01[i], n0[i], wx[i]);
        $display((bad + lost == 0) ? "SIM PASS" : "SIM FAIL");
        $finish;
    end
    initial begin #(5ms); $display("SIM FAIL timeout"); $finish; end
endmodule
