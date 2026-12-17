# gpu_net again and again on the loaded cards, stops at the first failure; then the servers are put back
O=$HOME/loom-experiments/hacc/20261217_gpu_net_hdrfix; P=hacc-u55c-04; G=hacc-gpu-u55c-01; W=/tmp/hunnibhavi_loom; IP=10.1.212.174
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }
for n in $(seq 3 12); do PORT=$((18900 + 10 * n))
    T=130 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 120 ./gpu_net_peer $PORT" > $O/peer_$n.log & sleep 4
    T=125 on $G "cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 115 ./gpu_net $IP $PORT; echo rc \$?" > $O/gpu_$n.log; wait
    echo "run $n: $(grep -c '^ok .*GPU stream.*wrong words 0$' $O/gpu_$n.log) streams ok, $(grep -c '^FAIL' $O/gpu_$n.log) FAIL, $(grep -oE 'GPU NET (PASS|FAIL.*)' $O/gpu_$n.log)"
    grep -q 'GPU NET PASS' $O/gpu_$n.log || break
done
for h in $P $G; do echo "$h: $(on $h 'tr -s " " < /sys/kernel/loom_sysfs_0/cyt_attr_nstats | grep -E "^(ROCE|PSN|Retr|STRM)" | tr "\n" " "' | grep ROCE)"; done
CARDS=hacc-gpu-u55c-01=2 END=11:00 OUT=$O bash $HOME/loom-experiments/hacc/loom_pair.sh down $P $G; echo "SOAK END"
