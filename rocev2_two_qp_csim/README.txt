Two QPs to the same peer in the RoCE stack's C-simulation (2026-09-27).
Two ib_transport_protocol instances (INSTID 0/1) joined by the repo's
simSwitch; QP setup mirrors cThread::writeQpContext + cnfg_slave; writes are
split like rdma_req_parser.sv (FIRST/MIDDLE/LAST at 4096 B).
The repo's own test_ib_transport.cpp does not compile: the stack defines
DBG_IBV (ib_transport_protocol.hpp:40), which adds three psnPkg debug streams.

RESULT: matched/crossed x distinct/same PSN all PASS - every byte lands on
the right QP, 0 PSN drops, 0 retransmits, including QP B set up after QP A
carried traffic and both QPs in both directions at once (logs here).
=> the hardware multi-QP failure is not in the stack's C++ logic.

cfg/ = the configure_file() outputs (DATA_WIDTH 64 B, MAX_QPS 500, PMTU 4096).
Build + run (from the Coyote checkout; g++ comes from its nix-shell):
  cd /scratch/harshanavkis/loom-proj/Coyote
  H=/scratch/harshanavkis/loom-proj/Coyote/hw/services/network/hls
  D=/home/harshanavkis/loom-experiments/rocev2_two_qp_csim
  nix-shell shell.nix --run "g++ -std=c++14 -O1 -w -I$D/cfg -I/share/xilinx/Vitis_HLS/2023.2/include -I$H/rocev2 $H/axi_utils.cpp $H/ib_transport_protocol/ib_utils.cpp $H/ib_transport_protocol/ib_transport_protocol.cpp $D/test_two_qp.cpp -o $D/tb_two_qp"
  $D/tb_two_qp matched diffpsn > $D/log.txt     # summary on stderr
