# new image on the GPU server's card, old one on hacc-u55c-04: loom_pair.sh's CPU tests, then GPU runs with window 16 and 32
O=$HOME/loom-experiments/hacc/20261217_gpu_bench/mix_new_on_gpu; P=hacc-u55c-04; G=hacc-gpu-u55c-01; W=/tmp/hunnibhavi_loom; IP=10.1.212.174; export CARDS=hacc-gpu-u55c-01=2 END=11:00
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }
OUT=$O PORT=18700 bash $HOME/loom-experiments/hacc/loom_pair.sh test $P $G > $O/cpu_tests.log 2>&1; grep -E 'PASS|FAIL|one-way|bigwin:|load:|16384 B:|threads:' $O/cpu_tests.log | cut -c1-190
for n in $(hostname > /dev/null; echo 1 2 3 4); do win=$((n % 2 ? 16 : 32)); PORT=$((19700 + 10 * n))
    T=130 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 120 ./gpu_net_peer $PORT" > $O/peer_$n.log & sleep 4
    T=125 on $G "cd $W && TXWIN=$win LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 115 ./gpu_net $IP $PORT; echo rc \$?" > $O/gpu_$n.log; wait
    echo "GPU window $win: $(grep -oE 'GPU NET (PASS|FAIL.*)' $O/gpu_$n.log), streams $(grep -oE '[0-9.]+ GB/s' $O/gpu_$n.log | sort -g | sed -n '1p;$p' | tr '\n' ' ')"; done
echo "MIXED END"
