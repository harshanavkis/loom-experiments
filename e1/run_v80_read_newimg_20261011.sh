#!/usr/bin/env bash
# 2026-10-11: the U280's peer-to-peer reads of V80 memory (3.7 GB/s) on a new V80 image, with the window's read
# counters (Coyote 655371d0) and, if the image has it, uwin_hbm's read-ahead (89441049) off and on.
#   amy's V80 <- the given image (JTAG); rose's V80 stays as it is (no JTAG cable); both U280s on the RDMA image.
#   amy V80 -> rose host memory, 64 MiB in 1 MiB writes, 3 runs: read-ahead off, read-ahead on; host-source control.
#   landing_client (perf_rdma_landing/build_hp) prints the window's counters over its runs: axi_main reads (uwin_mon,
#   words 23-30, xclk) and the window's reads (uwin_hbm, words 32-39, aclk), read-ahead words 40-49.
#   Then the standard images (images.sh) on both hosts.
#   RA="0 1 2" (env, default "0 1"): landing_client --read-ahead values for the V80 runs: 0 off, 1 uwin_hbm's
#   read-ahead (lines 61/60), 2 uwin_ra's on axi_main (Coyote 700750ac; lines 59/58, counter words 64-76).
# Diagnostic only: run regress.sh on an image before using it for paper numbers.
#   bash ~/loom-experiments/e1/run_v80_read_newimg_20261011.sh ~/coyote-bitstreams/loom-ce-rdctr/cyt_top.pdi
#                                                               (on clara, in tmux) -> e1/<time>_v80read_<image>/
set -u
[ $# -eq 1 ] && [ -f "$1" ] || { sed -n '2,13p' "$0"; exit 2; }
PDI=$(realpath "$1"); NAME=$(basename "$(dirname "$PDI")")
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80read_$NAME; mkdir -p $OUT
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
md5sum $PDI $T/land_server $T/landing_client | tee $OUT/binaries.md5
echo "== $(date +%T) amy: RDMA U280 + $NAME V80; rose: RDMA U280, V80 unchanged"
setup $U280_RDMA $PDI amy_new amy && setup $U280_RDMA - rose_rdma rose || { echo "setup failed"; setup $U280_LOOM $V80_LOOM back_amy amy; setup $U280_LOOM - back_rose rose; exit 1; }
PORT=21100
for case in $(for r in ${RA:-0 1}; do echo v80:$r; done) host:0; do
    case=${case/:/ }
    set -- $case; from=$1; ra=$2; PORT=$((PORT + 2)); L=$OUT/amy_${from}_ra${ra}_to_rose_host
    cflags=""; [ $from = v80 ] && cflags="--src-v80 1 --read-ahead $ra"
    on rose "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 20
    on amy "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.21 --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
    wait $sp
    echo "read amy $from (read-ahead $ra) -> rose host: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
    grep -hE 'read-ahead|reads|axi_main|V80 window' $L.client.log | sed 's/^/    /'
done
echo "== $(date +%T) back to the standard images"
setup $U280_LOOM $V80_LOOM back_amy amy; setup $U280_LOOM - back_rose rose
echo "v80read_new: done $(date -Is) $OUT"
