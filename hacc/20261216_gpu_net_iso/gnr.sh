P=hacc-u55c-01; G=hacc-gpu-u55c-01; OUT=~/loom-experiments/hacc/20261216_gpu_net_iso; N=$1; PORT=$2; W=/tmp/hunnibhavi_loom; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }
for h in $P $G; do scp -q -o BatchMode=yes $GST/{gpu_net,gpu_net_peer,libcoyote.so} $h:$W/ 2>/dev/null; done
T=70 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 60 ./gpu_net_peer $PORT" > $OUT/peer_$N.log & sleep 4
T=65 on $G "cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 55 ./gpu_net 10.1.212.171 $PORT; echo rc \$?" > $OUT/gpu_$N.log; wait
grep -E '^(ok|FAIL|GPU NET|rc)' $OUT/gpu_$N.log | cut -c1-230; grep -E '^peer: .*(TIMEOUT|wrong words [1-9])|PEER DONE|FAIL' $OUT/peer_$N.log | head -4
for h in $P $G; do echo "   $h: $(on $h 'tr -s " " < /sys/kernel/loom_sysfs_0/cyt_attr_nstats | grep -E "^(ARP|ROCE|IBV|PSN|Retr|STRM)" | tr "\n" " "' | grep ROCE)"; done; TZ=Europe/Zurich date +%T
