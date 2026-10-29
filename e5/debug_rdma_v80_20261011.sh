#!/usr/bin/env bash
# 2026-10-11: why E5's RDMA all-gather at 64 KiB per rank failed (e5/20261011_1004/rdma_ag_65536: amy -> rose data
# wrong beyond the first 4 KiB, rose -> amy right, flags arrive). Only rose -> amy V80 landings were ever tested
# (E1 2026-10-07), and rose's V80 runs an image of unknown exact version since 2026-10-10 (no JTAG cable).
# Waits for the E4 RDMA rerun; RDMA image; then
#   1. plain RDMA WRITEs amy (V80 source) -> rose V80 HBM (land_server --land-v80 --stamp on rose), 4 KiB and 64 KiB
#   2. control: the same into rose's HOST memory, 64 KiB
#   3. rdma_coll ag 65536 with the roles swapped (rank 0 = server on rose, rank 1 = client on amy)
# then Loom images.   bash ~/loom-experiments/e5/debug_rdma_v80_20261011.sh   (on clara, in tmux) -> e5/<time>_debug/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
while pgrep -f '^bash /home/harshanavkis/loom-experiments/e4/run_e4_rdma_hp_20261011\.sh' >/dev/null; do sleep 30; done
OUT=/home/harshanavkis/loom-experiments/e5/$(date -u +%Y%m%d_%H%M)_debug; mkdir -p $OUT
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
md5sum $T/land_server $T/landing_client $T/rdma_coll | tee $OUT/binaries.md5
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "setup to RDMA failed"; exit 1; }
PORT=20800
for case in "v80 4096" "v80 65536" "host 65536"; do
    set -- $case; dst=$1; msg=$2; PORT=$((PORT + 2)); L=$OUT/amy_v80_to_rose_${dst}_$msg
    sflags=""; [ $dst = v80 ] && sflags="--land-v80 --stamp"
    on rose "cd $T && sudo timeout 120 $N ./land_server --size 16777216 --msg $msg --reps 3 --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
    sleep 20
    on amy "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.21 --size 16777216 --msg $msg --reps 3 --gap-ms 50 --port $PORT --plain 1 --src-v80 1" > $L.client.log 2>&1
    wait $sp
    echo "amy V80 -> rose $dst, $msg B writes: $(grep -hE 'words wrong' $L.server.log) $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
done
PORT=$((PORT + 2)); L=$OUT/rdma_ag_65536_swapped
on rose "cd $T && sudo timeout 300 $N ./rdma_coll --server --coll ag --size 65536 --port $PORT" > $L.r0_rose.log 2>&1 & sp=$!
sleep 20
on amy "cd $T && sudo timeout 270 $N ./rdma_coll --client 131.159.102.21 --coll ag --size 65536 --port $PORT" > $L.r1_amy.log 2>&1
wait $sp
echo "rdma_coll ag 65536, rank 0 on rose: $(grep -hE 'FAIL run|words wrong|RDMA COLL (PASS|FAIL)' $L.r0_rose.log $L.r1_amy.log | tr '\n' ' ')"
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "e5_debug: done $(date -Is) $OUT"
