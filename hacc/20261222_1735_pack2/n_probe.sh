cd /tmp/hunnibhavi_loom; export LD_LIBRARY_PATH=$PWD
n() { for i in loom_sysfs_0 loom_sysfsb_0; do echo "$1 $i $(sed 's/\x1b\[[0-9;]*m//g' /sys/kernel/$i/cyt_attr_nstats | grep -E '^(RX|TX|ROCE|IBV|PSN|Retr|STRM|ARP)' | sed 's/ pkgs//;s/ cnt//' | tr '\n' ' ')"; done; }
c() { for d in loom_fpga loom_fpgab; do echo "$1 $d $(LOOM_DEV=$d timeout 10 ./csrs 67 68 91 92 112 113 137 207 | awk '$1 ~ /^[0-9]+$/ {printf "%s=%s ", $1, $NF}')"; done; }
n before; sleep 5; n idle5s; c before
LOOM_DEV=loom_fpga timeout 30 ./uwin_pingpong_v --server --port 19970 --size 64 --rounds 2100 > pr.s 2>&1 & sleep 3
LOOM_DEV=loom_fpgab timeout 25 ./uwin_pingpong_v --client 127.0.0.1 --port 19970 --size 64 --rounds 2100 > pr.c 2>&1; wait; grep -hE "FAIL|PASS|p50|mismatch" pr.c pr.s | head -6; n after; c after
