#!/usr/bin/env bash
# chain_clara_20261101.sh: after chain_diag_20261101.sh printed CHAIN END (not STOPPED), run bidir/run_clara_20261101.sh
X=/home/harshanavkis/loom-experiments
until grep -qE 'CHAIN (END|STOPPED)' $X/chain_diag_20261101.log; do sleep 20; done
grep -q 'CHAIN END' $X/chain_diag_20261101.log || { echo "CHAIN2 STOPPED: chain_diag did not end cleanly"; exit 1; }
sleep 20
echo "== $(date -u +%T) start run_clara_20261101.sh"
bash $X/bidir/run_clara_20261101.sh > $X/bidir/run_clara_20261101.log 2>&1
grep -q 'CLARA DONE' $X/bidir/run_clara_20261101.log && echo "CHAIN2 END $(date -u +%T)" || echo "CHAIN2 STOPPED: run_clara did not finish"
