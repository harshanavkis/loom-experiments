# bytes.sh <label> <runs> <port base>: the byte test, GPU server -> hacc-u55c-04
O=$HOME/loom-experiments/hacc/20261217_gpu_bench/bytes; P=hacc-u55c-04; G=hacc-gpu-u55c-01; W=/tmp/hunnibhavi_loom; mkdir -p $O
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | grep -vE '^\||^\+-|Ubuntu|^$'; }
for n in $(seq $2); do p=$(($3 + 10 * n)); T=50 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 40 ./loom_bytes_v --mem --port $p" > $O/$1_$n.server.log & sleep 3
    T=45 on $G "cd $W && LD_LIBRARY_PATH=$W timeout 35 ./loom_bytes_v --probe 10.1.212.174 --port $p" > $O/$1_$n.client.log; wait
    echo "$1 run $n: $(grep -E ' B: [0-9]+ of' $O/$1_$n.client.log | tr -s ' ' | tr '\n' ';') $(grep -E 'U1 STORES|LOOM BYTES' $O/$1_$n.client.log | tr '\n' ' ')"; done
