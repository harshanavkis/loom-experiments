#!/usr/bin/env bash
# chain_amynode_20261101.sh: after chain_clara_20261101.sh printed CHAIN2 END, run bidir/run_amynode_20261101.sh
X=/home/harshanavkis/loom-experiments
until grep -qE 'CHAIN2 (END|STOPPED)' $X/chain_clara_20261101.log 2>/dev/null; do sleep 20; done
grep -q 'CHAIN2 END' $X/chain_clara_20261101.log || { echo "CHAIN3 STOPPED: chain_clara did not end cleanly"; exit 1; }
sleep 20
echo "== $(date -u +%T) start run_amynode_20261101.sh"
bash $X/bidir/run_amynode_20261101.sh > $X/bidir/run_amynode_20261101.log 2>&1
grep -q 'AMYNODE DONE' $X/bidir/run_amynode_20261101.log && echo "CHAIN3 END $(date -u +%T)" || echo "CHAIN3 STOPPED: run_amynode did not finish"
