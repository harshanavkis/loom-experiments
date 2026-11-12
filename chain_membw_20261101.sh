#!/usr/bin/env bash
# chain_membw_20261101.sh: after chain_amynode_20261101.sh printed CHAIN3 END/STOPPED, run membw/run_membwmt_20261101.sh
X=/home/harshanavkis/loom-experiments
until grep -qE 'CHAIN3 (END|STOPPED)|CHAIN2 STOPPED' $X/chain_amynode_20261101.log $X/chain_clara_20261101.log 2>/dev/null; do sleep 20; done
sleep 20
echo "== $(date -u +%T) start run_membwmt_20261101.sh"
bash $X/membw/run_membwmt_20261101.sh
echo "CHAIN4 END $(date -u +%T)"
