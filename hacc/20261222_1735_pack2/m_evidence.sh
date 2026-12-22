cd /tmp/hunnibhavi_loom; export LD_LIBRARY_PATH=$PWD
for t in 1 2; do for d in loom_fpga loom_fpgab; do echo "### $d snapshot $t $(date +%T)"; LOOM_DEV=$d timeout 15 ./csrs $(seq 24 48) $(seq 60 108) $(seq 112 175) $(seq 182 253) 2>&1 | grep -E '^[0-9]+ '; done; sleep 2; done
for i in loom_sysfs_0 loom_sysfsb_0; do echo "### $i"; cat /sys/kernel/$i/cyt_attr_nstats; done
ps -u $(id -u) -o pid,stat,etime,args | grep -E "rccl|gpu_|loom_" | grep -v grep; true
