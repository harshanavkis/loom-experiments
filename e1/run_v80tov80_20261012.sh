#!/usr/bin/env bash
# 2026-10-12: RDMA V80 -> peer V80 with both V80s on the standard loom-ce-uwinra (rose's JTAG back; both programmed by
# the 07:17 regression): amy <-> rose, uwin_ra off (0) and on (2), 64 MiB in 1 MiB writes, 3 runs. The V80s are not
# reprogrammed (setup with '-': driver only); both U280s on the RDMA image, then back to the standard Loom image.
#   landing_client (perf_rdma_landing/build_hp) prints the window's counters over its runs: axi_main reads (uwin_mon,
#   words 23-30, xclk) and the window's reads (uwin_hbm, words 32-39, aclk), read-ahead words 40-49.
#   bash ~/loom-experiments/e1/run_v80tov80_20261012.sh   (on clara, in tmux) -> e1/<time>_v80tov80_uwinra/
set -u
NAME=uwinra
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80tov80_$NAME; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # setup <u280.bit> <v80.pdi|-> <name> <host>...
    local u=$1 v=$2 n=$3; shift 3
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $u $v "$@" > $OUT/setup_$n.log 2>&1
        [ "$(grep -c '^SETUP OK' $OUT/setup_$n.log)" = $# ] && break
    done
    grep -E '^SETUP|FAILED|not starting' $OUT/setup_$n.log; [ "$(grep -c '^SETUP OK' $OUT/setup_$n.log)" = $# ]
}
md5sum $V80_LOOM $T/land_server $T/landing_client | tee $OUT/binaries.md5
echo "== $(date +%T) amy + rose: RDMA U280, V80 as programmed (uwinra)"
setup $U280_RDMA - rdma amy rose || { echo "setup failed"; setup $U280_LOOM - back amy rose; exit 1; }
PORT=21600
declare -A IPOF=([amy]=131.159.102.20 [rose]=131.159.102.21)
# V80 landings WITHOUT --stamp (no V80 program on the receiver: today's V80 driver hangs came from V80 programs)
for case in "amy rose 0" "amy rose 2" "rose amy 0" "rose amy 2"; do
    set -- $case; src=$1; dst=$2; ra=$3; PORT=$((PORT + 2)); L=$OUT/${src}_v80_ra${ra}_to_${dst}_v80
    on $dst "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT --land-v80" > $L.server.log 2>&1 & sp=$!
    sleep 20
    on $src "cd $T && sudo timeout 100 $N ./landing_client ${IPOF[$dst]} --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 --src-v80 1 --read-ahead $ra" > $L.client.log 2>&1
    wait $sp
    echo "read $src v80 (read-ahead $ra) -> $dst V80: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)|words wrong' $L.server.log | tr '\n' ' ')"
    grep -hE 'read-ahead|reads|axi_main|V80 window' $L.client.log | sed 's/^/    /'
done
echo "== $(date +%T) back to the standard images (V80s stay uwinra = standard)"
setup $U280_LOOM - back amy rose
echo "v80tov80: done $(date -Is) $OUT"
