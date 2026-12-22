cd /tmp/hunnibhavi_loom; export LD_LIBRARY_PATH=$PWD
for t in 1 2 3 4; do for d in loom_fpga loom_fpgab; do echo "### $d $t $(date +%T)"; LOOM_DEV=$d timeout 15 ./csrs $(seq 1 108) $(seq 112 175) $(seq 182 253) 2>&1 | grep -E '^[0-9]+ '; done; sleep 12; done
