#!/usr/bin/env bash
# 2026-10-11: E4 RDMA rerun, every point with ONE binary: rdma_dispatch with its host memory on 2 MiB huge pages
# (perf_rdma_landing/build_hp; on 4 KiB pages rose's U280 page-faulted 1 MiB into the receive region and the
# rest never landed: every transfer above ~1.2 MB failed in e4/20261011_0909_like). Waits until the E4
# (hw_rdma_loom) and E5 (e5_run) scripts have exited; cards on the Loom images at the start and the end.
#   bash ~/loom-experiments/e4/run_e4_rdma_hp_20261011.sh     (on clara, in tmux)  -> e4/<time>_rdma_hp/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
while pgrep -f '^bash /home/harshanavkis/loom-experiments/(e4/run_rdma_then_loom_20261011|e5/run_e5)\.sh' >/dev/null; do sleep 30; done
OUT=/home/harshanavkis/loom-experiments/e4/$(date -u +%Y%m%d_%H%M)_rdma_hp; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && break   # both hosts (a refused setup prints no FAILED)
    done
    grep -E '^SETUP|FAILED|not starting' $OUT/setup_$2.log; [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
md5sum $T/rdma_dispatch | tee $OUT/binaries.md5
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "setup to RDMA failed"; setup $U280_LOOM back; exit 1; }
PORT=20500
POINTS="dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336"
echo "== $(date +%T) E4 RDMA (host memory on huge pages)"
for src in "" "--src-host"; do for mode in "" "--flush"; do
    for p in $POINTS; do
        IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2))
        L=$OUT/rdma_${op}_t${tok}_$( [ -n "$src" ] && echo host || echo v80 )_$( [ -n "$mode" ] && echo flush || echo ordered )
        on rose "cd $T && sudo timeout 300 $N ./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT $src" > $L.server.log 2>&1 & sp=$!
        sleep 20
        on amy "cd $T && sudo timeout 270 $N ./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT $src $mode" > $L.client.log 2>&1
        wait $sp
        echo "rdma $op $tok ${src:-v80} ${mode:-ordered}: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log) $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
        grep -q 'RDMA DISPATCH PASS' $L.client.log && grep -q 'RDMA DISPATCH PASS' $L.server.log || setup $U280_RDMA rdma_after_$(basename $L)
    done
done; done
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "e4_rdma_hp: done $(date -Is) $OUT"
