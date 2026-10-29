#!/usr/bin/env bash
# 2026-10-11: is the U280's peer-to-peer read of V80 memory faster on amy than on rose? Same tool both ways
# (landing_client --plain 1 --src-v80 1 -> land_server into the peer's HOST memory, 64 MiB in 1 MiB writes, 3 runs;
# no V80 programs, no V80 landings), host-source controls both ways. RDMA image, then Loom images.
#   bash ~/loom-experiments/e1/run_v80_read_amy_rose_20261011.sh   (on clara, in tmux) -> e1/<time>_v80read/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80read; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && break
    done
    grep -E '^SETUP|FAILED|not starting' $OUT/setup_$2.log; [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
md5sum $T/land_server $T/landing_client | tee $OUT/binaries.md5
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "setup to RDMA failed"; exit 1; }
PORT=20900
for case in "amy rose v80" "rose amy v80" "amy rose host" "rose amy host"; do
    set -- $case; src=$1; dst=$2; from=$3; PORT=$((PORT + 2)); L=$OUT/${src}_${from}_to_${dst}_host
    cflags=""; [ $from = v80 ] && cflags="--src-v80 1"
    on $dst "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 20
    on $src "cd $T && sudo timeout 100 $N ./landing_client ${IP[$dst]} --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
    wait $sp
    echo "read $src $from -> $dst host: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
done
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "v80read: done $(date -Is) $OUT"
