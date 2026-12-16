SP=/tmp/claude-1005/-home-harshanavkis/1505ee07-32d0-4b5a-9073-630cae3a1097/scratchpad; H=~/loom-experiments/hacc; export OUT=$H/20261216_gpu_net_iso END=15:30; P=hacc-u55c-01; G=hacc-gpu-u55c-01
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | grep -vE '^\||^\+|^$|Ubuntu 22.04 \(x86'; }
bash $H/loom_pair.sh down $P $G 2>&1 | grep -E 'DOWN_OK|PAIR'; PAGES=16 bash $H/loom_pair.sh up $P $G 2>&1 | grep -E 'UP_OK|FAIL|PAIR'
R='cd /tmp/hunnibhavi_loom && LD_LIBRARY_PATH=. timeout'
T=40 on $P "$R 30 ./uwin_pingpong --server --port 19200 --size 64 --rounds 2100" > $OUT/prime.s & sleep 4; T=40 on $G "$R 25 ./uwin_pingpong --client 10.1.212.171 --port 19200 --size 64 --rounds 2100" | grep -E 'PASS|FAIL|one-way' | cut -c1-120; wait
bash $SP/gnr.sh e 19210; grep -E '^ {5}' $OUT/gpu_e.log | cut -c1-260 | tail -24; grep -E 'line|wrong words:|no flag' $OUT/peer_e.log; echo I2 END
