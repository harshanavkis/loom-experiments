#!/usr/bin/env bash
# 2026-11-12 (owner: "yes" to both checks):
#  A. reduce_bench (CPU only, no card) on amy and rose: 10 separate program starts per host x (warm, COLD=1) x 2 MiB and
#     8 MiB (the 4 / 16 MiB rs / ar_ring reductions), 100 calls each, numactl -C 32-35 -m 1, bench_env on -> is the 1.3x slow
#     mode per start, per size, per host?
#  B. write-combining check of the Loom window: loom-switch-f6m on amy + rose, uwin_pingpong --size 0 (the breakdown's store
#     test) with 2,000,000 rounds; while it runs, the sender's x86 PAT memtype list (the window's mapping type) and the
#     store time; rose -> amy, then amy -> rose.
#   tmux new-session -d -s wcred "bash /home/harshanavkis/loom-experiments/e2/run_wc_reduce_20261112.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_wc_reduce_20261112.log"
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
SW=$C/examples/loom_switch/sw/build_fid; RB=$X/reduce_bench
LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-f6m/hw/bitstreams/cyt_top.bit
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
OUT=$X/e2/$(date -u +%Y%m%d_%H%M)_wcred; mkdir -p $OUT
ALL="amy rose"; declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
cleanup() {
    for h in $ALL; do on $h "sudo pkill -KILL -x uwin_pingpong; sudo pkill -KILL -x reduce_bench" ; done
    for h in $ALL; do on $h "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "WCRED FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do on $h "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do on $h "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
    || { echo "WCRED FAILED: bench_env on $h"; exit 1; }; done
md5sum $RB/reduce_bench $SW/uwin_pingpong $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $RB/ $h.dos.cit.tum.de:$RB/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

echo "== $(date -u +%T) A. reduce_bench, 10 starts per host, warm and cold"
for s in $(seq 1 10); do
    for cold in 0 1; do
        for h in $ALL; do
            L=$OUT/red_${h}_cold${cold}_s$s.log
            on $h "$BENV show; cd $RB && sudo COLD=$cold $N ./reduce_bench 100 2097152 8388608" > $L 2>&1 &
        done
        wait
        for h in $ALL; do echo "red $h cold$cold start $s: $(grep -E '^len' $OUT/red_${h}_cold${cold}_s$s.log | awk '{printf "%s B %s ns  ", $2, $5}')"; done
    done
done

echo "== $(date -u +%T) B. write-combining check, Loom image"
$C/scripts/fpga/setup_loom_hosts.sh $LOOM_IMG none amy rose > $OUT/setup_loom.log 2>&1
[ "$(grep -c '^SETUP OK' $OUT/setup_loom.log)" = 2 ] && ! grep -q FAILED $OUT/setup_loom.log || { echo "WCRED FAILED: Loom setup"; exit 1; }
PORT=26000
for pair in "amy rose" "rose amy"; do set -- $pair; hs=$1; hc=$2; PORT=$((PORT + 10))
    on $hc "sudo cat /sys/kernel/debug/x86/pat_memtype_list" > $OUT/pat_${hc}_before.txt
    on $hs "cd $SW && sudo timeout 120 $N ./uwin_pingpong --server --port $PORT --size 0 --rounds 2000000 --flag-in-data" > $OUT/wc_${hc}.server.log 2>&1 &
    sp=$!; sleep 4
    on $hc "cd $SW && sudo timeout 110 $N ./uwin_pingpong --client ${IP[$hs]} --port $PORT --size 0 --rounds 2000000 --flag-in-data" > $OUT/wc_${hc}.client.log 2>&1 &
    cp=$!; sleep 6
    on $hc "sudo cat /sys/kernel/debug/x86/pat_memtype_list" > $OUT/pat_${hc}_during.txt
    on $hc "p=\$(pgrep -x uwin_pingpong | head -1); sudo grep -B1 -A22 -E '^[0-9a-f]+-[0-9a-f]+ .*(ptq|loom|coyote|fpga|/dev/)' /proc/\$p/smaps 2>/dev/null | grep -E '^[0-9a-f]+-|VmFlags|Size:' | head -40" > $OUT/smaps_${hc}.txt
    wait $cp; wait $sp
    echo "wc $hc sender: $(grep -E '^(post|one-way) 0 B' $OUT/wc_${hc}.client.log | cut -c1-100 | tr '\n' '|') $(grep -ho 'PINGPONG PASS' $OUT/wc_${hc}.client.log $OUT/wc_${hc}.server.log | wc -l)/2 PASS"
    echo "   PAT entries new while running on $hc: $(diff <(sort $OUT/pat_${hc}_before.txt) <(sort $OUT/pat_${hc}_during.txt) | grep '^>' | sort | uniq -c | tr '\n' ';')"
done
echo "== $(date -u +%T) back to the standard Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none amy rose > $OUT/setup_back.log 2>&1
grep -c '^SETUP OK' $OUT/setup_back.log | sed 's/^/setup back OK hosts: /'
echo "WCRED DONE $(date -Is) $OUT"
