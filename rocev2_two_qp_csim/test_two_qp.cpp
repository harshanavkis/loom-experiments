// Two QPs between the same pair of nodes, in the RoCE stack's C-simulation.
// Reproduces the hardware multi-QP failure (a second QP to the same peer never
// works and breaks the first) at the stack level, with nothing but the stack:
// two ib_transport_protocol instances joined by the repo's simSwitch.
//
// QP setup mirrors cThread::writeQpContext + cnfg_slave: per QP one qpContext
// (qpn = local qpn, local_psn = own PSN, remote_psn = peer's PSN, r_key 0) and
// one ifConnReq (local qpn, remote qpn, remote ip, port). Writes are split the
// way rdma_req_parser.sv splits them: WRITE_FIRST / MIDDLE / LAST at PMTU,
// or WRITE_ONLY when len <= PMTU.
//
// usage: tb [matched|crossed] [diffpsn|samepsn]
//   matched: N0.q0<->N1.q0 and N0.q1<->N1.q1 (hardware two-process, 09-28)
//   crossed: N0.q0<->N1.q1 and N0.q1<->N1.q0
//   samepsn: every QP of a node starts at that node's one PSN (cThread seeds
//            the PSN generator once per process)
// Stack debug prints go to stdout; the summary goes to stderr.
#include "rocev2.hpp"
#include "../axi_utils.hpp"
#include "../ib_transport_protocol/ib_transport_protocol.hpp"
#include "rocev2_config.hpp"
#include "newFakeDram.hpp"
#include "simSwitch.hpp"
#include <map>
#include <string>
#include <cstdio>

struct Node {
    stream<ipUdpMeta> rx_meta, tx_meta;
    stream<net_axis<DATA_WIDTH> > rx_data, tx_data;
    stream<txMeta> sq;
    stream<ackMeta> ack;
    stream<qpContext> qp;
    stream<ifConnReq> conn;
    stream<memCmd> wr_cmd, rd_cmd;
    stream<net_axis<DATA_WIDTH> > wr_data, rd_data;
    stream<psnPkg> dbg0, dbg1, dbg2;
    ap_uint<32> psn_drops = 0, retrans = 0, ibv_rx = 0, ibv_tx = 0;
    newFakeDRAM<DATA_WIDTH> mem;
    bool wr_active = false;
    memCmd wr;
    std::map<int, uint64_t> landed; // qpn of the write command -> bytes
    std::map<int, int> acks;        // qpn -> ack meta count
};

template <int I>
void step(Node& n) {
    ib_transport_protocol<DATA_WIDTH, I>(n.rx_meta, n.rx_data, n.tx_meta, n.tx_data,
        n.sq, n.ack, n.wr_cmd, n.rd_cmd, n.wr_data, n.rd_data, n.qp, n.conn,
        n.dbg0, n.dbg1, n.dbg2, n.psn_drops, n.retrans, n.ibv_rx, n.ibv_tx);
}

void memory(Node& n) {
    if (!n.wr_active && !n.wr_cmd.empty()) {
        n.wr_cmd.read(n.wr);
        n.wr_active = true;
    }
    if (n.wr_active && !n.wr_data.empty()) {
        net_axis<DATA_WIDTH> w;
        n.wr_data.read(w);
        int bytes = 0;
        for (int i = 0; i < DATA_WIDTH / 8; i++) bytes += w.keep[i];
        n.landed[n.wr.qpn.to_int()] += bytes;
        if (w.last) n.wr_active = false;
    }
    if (!n.rd_cmd.empty()) {
        memCmd c;
        n.rd_cmd.read(c);
        n.mem.processRead(c, n.rd_data);
    }
    if (!n.ack.empty()) {
        ackMeta a;
        n.ack.read(a);
        n.acks[a.qpn.to_int()]++;
    }
    // dbg0..2 are left undrained: psnPkg has no default constructor, so
    // hls::stream::read cannot be instantiated for it; csim streams are
    // unbounded and hardware ties their ready high (roce_stack.sv:362).
}

static Node N0, N1;
static ap_uint<128> ip0, ip1;

void run(int cycles) {
    for (int i = 0; i < cycles; i++) {
        step<0>(N0);
        step<1>(N1);
        simSwitch<DATA_WIDTH>(N0.rx_meta, N0.rx_data, N0.tx_meta, N0.tx_data,
                              N1.rx_meta, N1.rx_data, N1.tx_meta, N1.tx_data,
                              ip0, ip1, 0);
        memory(N0);
        memory(N1);
    }
}

void setup(Node& n, int lqpn, int rqpn, uint32_t lpsn, uint32_t rpsn, ap_uint<128> rip) {
    n.qp.write(qpContext(READY_RECV, lqpn, rpsn, lpsn, 0, 0));
    n.conn.write(ifConnReq(lqpn, rqpn, rip, 18488));
}

void post_write(Node& n, int qpn, uint64_t laddr, uint64_t raddr, uint32_t len) {
    if (len <= PMTU) {
        n.sq.write(txMeta(RC_RDMA_WRITE_ONLY, qpn, 1, 1, 0, laddr, raddr, len, 0));
        return;
    }
    ibOpCode op = RC_RDMA_WRITE_FIRST;
    while (len > PMTU) {
        n.sq.write(txMeta(op, qpn, 1, 0, 0, laddr, raddr, PMTU, 0));
        laddr += PMTU; raddr += PMTU; len -= PMTU;
        op = RC_RDMA_WRITE_MIDDLE;
    }
    n.sq.write(txMeta(RC_RDMA_WRITE_LAST, qpn, 1, 1, 0, laddr, raddr, len, 0));
}

void report(const char* phase) {
    fprintf(stderr, "%-34s", phase);
    for (int k = 0; k < 2; k++) {
        Node& n = k ? N1 : N0;
        fprintf(stderr, " | N%d landed", k);
        for (auto& e : n.landed) fprintf(stderr, " q%d=%llu", e.first, (unsigned long long)e.second);
        fprintf(stderr, " drops=%u rtx=%u acks", n.psn_drops.to_uint(), n.retrans.to_uint());
        for (auto& e : n.acks) fprintf(stderr, " q%d=%d", e.first, e.second);
    }
    fprintf(stderr, "\n");
}

int main(int argc, char* argv[]) {
    std::string pairing = argc > 1 ? argv[1] : "matched";
    std::string psnmode = argc > 2 ? argv[2] : "diffpsn";

    ip0(127, 64) = 0xfe80000000000000; ip0(63, 0) = 0x92e2baff0b01d4d2;
    ip1(127, 64) = 0xfe80000000000000; ip1(63, 0) = 0x92e2baff0b01d4d3;

    // QP A: N0.q0 <-> N1.q0. QP B: N0.q1 <-> N1.(1 matched | 0 crossed).
    // For crossed, A becomes N0.q0 <-> N1.q1 so both N1 QPNs are used.
    int a0 = 0, a1 = pairing == "crossed" ? 1 : 0;
    int b0 = 1, b1 = pairing == "crossed" ? 0 : 1;
    uint32_t psnA0 = 0x2a19d6, psnA1 = 0xac701e;
    uint32_t psnB0 = psnmode == "samepsn" ? psnA0 : 0x3a19d6;
    uint32_t psnB1 = psnmode == "samepsn" ? psnA1 : 0xbc701e;
    const uint32_t MSG = 32 * 1024; // 8 packets

    fprintf(stderr, "pairing=%s psn=%s  A: N0.q%d<->N1.q%d  B: N0.q%d<->N1.q%d  msg=%u B\n",
            pairing.c_str(), psnmode.c_str(), a0, a1, b0, b1, MSG);

    setup(N0, a0, a1, psnA0, psnA1, ip1);
    setup(N1, a1, a0, psnA1, psnA0, ip0);
    run(200);
    report("P0 A set up");

    post_write(N0, a0, 0x100000, 0x200000, MSG);
    run(20000);
    report("P1 N0->N1 on A");

    setup(N0, b0, b1, psnB0, psnB1, ip1);
    setup(N1, b1, b0, psnB1, psnB0, ip0);
    run(200);
    report("P2 B set up");

    post_write(N0, b0, 0x300000, 0x400000, MSG);
    run(20000);
    report("P3 N0->N1 on B");

    post_write(N0, a0, 0x100000, 0x200000, MSG);
    run(20000);
    report("P4 N0->N1 on A again");

    post_write(N0, a0, 0x100000, 0x200000, MSG);
    post_write(N0, b0, 0x300000, 0x400000, MSG);
    post_write(N1, a1, 0x500000, 0x600000, MSG);
    post_write(N1, b1, 0x700000, 0x800000, MSG);
    run(40000);
    report("P5 both QPs, both directions");
    return 0;
}
