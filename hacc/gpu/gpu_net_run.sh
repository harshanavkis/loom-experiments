#!/usr/bin/env bash
# gpu_net: the MI210 of hacc-gpu-u55c-01 through Loom and HACC's network to a hacc-u55c server. Both booked, password logins done. tmux:
#   END=HH:MM bash gpu_net_run.sh <hacc-u55c-XX>          check, up (loom_pair.sh), gpu_net, down (always, once up was tried)
set -uo pipefail
P=${1:?peer server}; G=hacc-gpu-u55c-01; export END=${END:?END=HH:MM}; H=$(cd "$(dirname "$0")" && pwd); GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; W=/tmp/hunnibhavi_loom
export OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_gpu_net}; mkdir -p "$OUT"; LP="$H/../loom_pair.sh"; PORT=${PORT:-18900}
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }
bash $LP check $P $G || { echo "GPU NET RUN FAILED: check"; exit 1; }
trap 'bash $LP down $P $G && echo "SERVERS RESTORED" || echo "SERVERS NOT RESTORED"; echo "GPU NET RUN END ($OUT)"' EXIT
PAGES=16 bash $LP up $P $G || { echo "GPU NET RUN FAILED: up"; exit 1; }
for h in $P $G; do scp -q -o BatchMode=yes $GST/{gpu_net,gpu_net_peer,libcoyote.so} $h:$W/ 2> /dev/null || echo "copy to $h failed"; done
IP=$(sed -nE 's/^host ip: ([0-9.]+).*/\1/p' "$OUT/check_$P.log"); st() { for h in $P $G; do echo "   $h: $(on $h 'grep -E "^(ROCE|PSN|Retrans|STRM)" /sys/kernel/loom_sysfs_0/cyt_attr_nstats | tr "\n" " "' | grep ROCE)"; done; }
# small pings first: the first GPU run right after programming lost every packet on 2026-12-16 (cause unknown), not after these (i2.sh)
R="cd $W && LD_LIBRARY_PATH=$W timeout"
T=40 on $P "$R 30 ./uwin_pingpong --server --port 19200 --size 64 --rounds 2100" > "$OUT/prime.server.log" & pp=$!
sleep 4; T=40 on $G "$R 25 ./uwin_pingpong --client $IP --port 19200 --size 64 --rounds 2100" > "$OUT/prime.client.log"; wait $pp
grep -E 'PASS|FAIL|^one-way' "$OUT/prime.client.log" | cut -c1-120
for n in 1 2; do
    echo "== $(TZ=Europe/Zurich date +%T) gpu_net run $n ($G -> $P $IP)"
    T=130 on $P "cd $W && LD_LIBRARY_PATH=$W timeout 120 ./gpu_net_peer $PORT" > "$OUT/peer_$n.log" & pp=$!
    sleep 4; T=125 on $G "cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 115 ./gpu_net $IP $PORT; echo rc \$?" > "$OUT/gpu_$n.log"; wait $pp
    grep -E '^(ok|FAIL|GPU NET|rc)' "$OUT/gpu_$n.log"; grep -E 'FAIL|TIMEOUT|PEER DONE' "$OUT/peer_$n.log"; st; PORT=$((PORT + 10))
    grep -q 'GPU NET PASS' "$OUT/gpu_$n.log" || { tail -n 5 "$OUT/gpu_$n.log"; tail -n 5 "$OUT/peer_$n.log"; break; }
done
