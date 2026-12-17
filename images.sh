# The standard images. Every current experiment script sources this file, so a
# new image is changed here once (2026-10-07: E1/E2 RDMA scripts had kept the
# stale 2026-08-20 perf_rdma image and loom-ce-prog2 after newer ones existed).
B=/home/harshanavkis/coyote-bitstreams
U280_LOOM=$B/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit          # md5 a0a11524, commit 821c5010 (shell only on the w38 static; lost-beat fix, Coyote DESIGN.md 33; as before: shell arbiter fix, TLBL_BITS 30: 1 GiB huge pages, hosts need the 1 GiB pool + /dev/hugepages1G from setup_loom_hosts.sh; DESIGN.md 31/32), ACK gap 16 (was loom-switch-w38arb1g 10e22e59 8eddad02 until 2026-12-17, loom-switch-w38 aeea6e1f 9eea0e10 until 2026-12-11, loom-switch-c3 d9c55ee7 f2f8eb28 until 2026-12-09, loom-switch-qdma64 a797fbd5 a01db078 until 2026-12-05; the paper's 2026-11-11 runs used loom-switch-f6m via LOOM_IMG)
V80_LOOM=$B/loom-ce-rawin/cyt_top.pdi                               # md5 6b6726f5, commit 0fe84ab0 (uwin_ra WINDOW; was loom-ce-sc32 01ff1973 until 2026-10-19, loom-ce-uwinra dc57636b until 2026-10-13)
U280_RDMA=$B/perf_rdma-qdma/hw/bitstreams/cyt_top.bit              # md5 fbcf760e, commit 1a778e78 (QDMA static, as U280_LOOM), ACK gap 16 (was perf_rdma-ackgap16 f97633f9, XDMA static, until 2026-10-15)
for f in $U280_LOOM $V80_LOOM $U280_RDMA; do [ -f $f ] || { echo "images.sh: missing $f"; exit 1; }; done
