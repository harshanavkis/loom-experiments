#!/usr/bin/env bash
# waits for the rerun chain's CHAIN DONE, re-claims amy+rose (exclusive, hog, 60 min), runs the store-time A/B, releases.
X=/home/harshanavkis/loom-experiments
until grep -q "^CHAIN DONE" $X/chain_rerun_20261111.log; do grep -q "^CHAIN STOPPED" $X/chain_rerun_20261111.log && { echo "chain STOPPED, A/B not started"; exit 1; }; sleep 30; done
sleep 60
for h in amy rose; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog claim --exclusive 60min loom > /dev/null && sudo hosthog hog > /dev/null && echo claimed || echo CLAIM FAILED')"; done
LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-f6m/hw/bitstreams/cyt_top.bit bash $X/e2/run_storeswap_20261111.sh
for h in amy rose; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog release > /dev/null 2>&1 && echo released')"; done
echo "AFTER CHAIN END $(date -Is)"
