#!/usr/bin/env bash
# regress.sh step H at H_LEN (4G, 64G) on the current cards, rose's counters before and after: loom_rx's forwarded
# writes (36 = 112 + 113) must equal the writes rose's MMU took (124); 126 = page-fault interrupts; 131-135 the MMU's
# write FSM (loom_switch DESIGN.md 31). Usage: H_LEN=4G steph_counters.sh
set -u
H_LEN=${H_LEN:-64G}
export LOOM_HOG="off (no hosthog for dev runs)" H_LEN
O=/home/harshanavkis/loom-experiments/jigsaw/$(date -u +%Y%m%d_%H%M%S)_steph_$H_LEN; mkdir -p $O
exec > >(tee $O/run.log) 2>&1
S=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
W="36 112 113 114 122 123 124 125 126 131 132 133 134 135"
rd() { timeout 60 ssh -o ConnectTimeout=10 -n rose.dos.cit.tum.de "cd $S && sudo timeout 20 ./csrs $W" 2>&1 | grep -E '^[0-9]+ '; }
echo "== $(date -u +%T) step H at $H_LEN; rose counters before"; rd | tee $O/before.txt
(cd /scratch/harshanavkis/loom-proj/Coyote && NOV80=1 STEPS=H examples/loom_switch/regress.sh $O/regress) > $O/regress.log 2>&1
grep -E '^-- |^   |LOOM BIGWIN|ABORT|REGRESS DONE' $O/regress.log | cut -c1-200
echo "== $(date -u +%T) rose counters after"; rd | tee $O/after.txt
join <(awk '{print $1, $NF}' $O/before.txt) <(awk '{print $1, $NF}' $O/after.txt) | awk '{printf "word %s delta %d\n", $1, $3 - $2}' | tee $O/delta.txt
f=$(awk '$2 == 36 {print $4}' $O/delta.txt); t=$(awk '$2 == 124 {print $4}' $O/delta.txt)
echo "rose: loom_rx forwarded $f writes, the MMU took $t: $([ "$f" = "$t" ] && echo 'none lost' || echo "LOST $((f - t))")"
echo "STEPH COUNTERS DONE ($O)"
