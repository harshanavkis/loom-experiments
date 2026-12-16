P=hacc-u55c-01; G=hacc-gpu-u55c-01; H=~/loom-experiments/hacc; O1=$H/20261216_gpu_net_1
for i in $(seq 1 60); do grep -q 'RUN END' $O1/run.log && break; sleep 2; done; tail -n 4 $O1/run.log | cut -c1-120
export OUT=$H/20261216_gpu_net_iso END=15:30; mkdir -p $OUT; cp $O1/check_*.log $OUT/
PAGES=16 bash $H/loom_pair.sh up $P $G 2>&1 | grep -E 'UP_OK|FAIL|PAIR'
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | grep -vE '^\||^\+|^$|Ubuntu 22.04 \(x86'; }
st() { for h in $P $G; do echo "   $h: $(on $h 'tr -s " " < /sys/kernel/loom_sysfs_0/cyt_attr_nstats | grep -E "^(RX|TX|ARP|ICMP RX|ROCE|IBV|PSN|Retr|STRM)" | tr "\n" " "')"; done; }
echo "== fresh"; st
echo "== small pings, host port -> card"; for x in "$P 10.253.74.68" "$P 10.253.74.112" "$G 10.253.74.112" "$G 10.253.74.68"; do set -- $x; echo "$1 -> $2: $(on $1 "ping -c 5 -i 0.2 -W 1 -s 56 $2 | grep packets")"; done; st
R='cd /tmp/hunnibhavi_loom && LD_LIBRARY_PATH=. timeout'
pp() { echo "== CPU pingpong: client $2 -> server $1"; local ip=$(sed -nE 's/^host ip: ([0-9.]+).*/\1/p' $OUT/check_$1.log); T=40 on $1 "$R 30 ./uwin_pingpong --server --port $3 --size 64 --rounds 2100" > $OUT/pp_$3.s & sleep 4; T=40 on $2 "$R 25 ./uwin_pingpong --client $ip --port $3 --size 64 --rounds 2100" > $OUT/pp_$3.c; wait; grep -hE 'PASS|FAIL|^one-way' $OUT/pp_$3.c $OUT/pp_$3.s | cut -c1-150; st; }
pp $P $G 19000; pp $G $P 19010
TZ=Europe/Zurich date +%T
