# the fixed U55C image: link up + checked (gpu_net_run.sh with its 2 runs), the CPU tests of loom_pair.sh, then GPU streams + latencies with ack windows 16 32 64 (3 runs each, interleaved)
O=$HOME/loom-experiments/hacc/20261217_gpu_bench; P=hacc-u55c-04; G=hacc-gpu-u55c-01; W=/tmp/hunnibhavi_loom; IP=10.1.212.174; export CARDS=hacc-gpu-u55c-01=2 END=11:00
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }
st() { for h in $P $G; do echo "   $h: $(on $h 'tr -s " " < /sys/kernel/loom_sysfs_0/cyt_attr_nstats | grep -E "^(ROCE|PSN|Retr)" | tr "\n" " "' | grep ROCE)"; done; }
NODOWN=1 OUT=$O bash $HOME/loom-experiments/hacc/gpu/gpu_net_run.sh $P > $O/first.log 2>&1; grep -cE 'GPU NET PASS' $O/first.log | sed 's/^/first runs passed: /'
[ "$(grep -c 'GPU NET PASS' $O/first.log)" = 2 ] || { tail -5 $O/first.log; echo "BENCH STOPPED"; exit 1; }
echo "== CPU tests"; OUT=$O PORT=18600 bash $HOME/loom-experiments/hacc/loom_pair.sh test $P $G > $O/cpu_tests.log 2>&1; grep -E 'PASS|FAIL|one-way|bigwin|load|B:|threads|GB' $O/cpu_tests.log | cut -c1-200
n=20; for rep in 1 2 3; do for win in 16 32 64; do n=$((n + 1)); PORT=$((18900 + 10 * n))
    T=130 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 120 ./gpu_net_peer $PORT" > $O/peer_w${win}_$rep.log & sleep 4
    T=125 on $G "cd $W && TXWIN=$win LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 115 ./gpu_net $IP $PORT; echo rc \$?" > $O/gpu_w${win}_$rep.log; wait
    echo "window $win run $rep: $(grep -oE 'GPU NET (PASS|FAIL.*)' $O/gpu_w${win}_$rep.log) streams $(grep -oE '[0-9.]+ GB/s' $O/gpu_w${win}_$rep.log | sort -g | tr '\n' ' ')"
    grep -q 'GPU NET PASS' $O/gpu_w${win}_$rep.log || { st; echo "BENCH STOPPED"; exit 1; }
done; done; st; echo "BENCH END"
