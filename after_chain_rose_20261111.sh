#!/usr/bin/env bash
# 2026-11-11 (owner: "if specific servers are slow, why not reboot them before rerunning the slow ones?"): after the rerun
# chain's CHAIN DONE: claim amy/rose/clara again (exclusive, hog, 150 min), WARM REBOOT rose (standing permission), check its
# U280 (e1:00.0 913f; else e1/recover_u280.sh rose), claim rose again, then on the fresh rose (all f6m, same scripts):
#   1. store-time A/B (e2/run_storeswap_20261111.sh: rose->amy and amy->rose alternating)
#   2. Fig 8d breakdown again (e2/run_breakdown_20261028.sh)
#   3. Fig 9 two-rank repeats: RDMA rs + ar_ring at 4 + 16 MiB (run_coll2fid, per-point setup), Loom rs + ar_ring 16 MiB
#      (run_redloom2, in-place reductions)
# Stops on any failure (keeps the claim). Releases the claims at the end.
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
claim() { local h; for h in "$@"; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog claim --exclusive 150min loom > /dev/null && sudo hosthog hog > /dev/null && echo claimed || echo CLAIM FAILED')"; done; }
stop() { echo "AFTER STOPPED: $* $(date -Is)"; exit 1; }
until grep -q "^CHAIN DONE" $X/chain_rerun_20261111.log; do grep -q "^CHAIN STOPPED" $X/chain_rerun_20261111.log && stop "chain stopped, nothing started"; sleep 30; done
sleep 60
claim amy rose clara
OLD=$(ssh -n rose.dos.cit.tum.de cat /proc/sys/kernel/random/boot_id)
echo "== $(date -u +%T) warm reboot of rose (boot id $OLD)"
timeout 30 ssh -n rose.dos.cit.tum.de 'sudo systemctl reboot' ; sleep 90
for i in $(seq 1 60); do NEW=$(timeout 15 ssh -o ConnectTimeout=10 -n rose.dos.cit.tum.de cat /proc/sys/kernel/random/boot_id 2>/dev/null); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] && break; sleep 20; done
[ -n "$NEW" ] && [ "$NEW" != "$OLD" ] || stop "rose did not come back within ~22 min"
echo "== $(date -u +%T) rose back (boot id $NEW): $(ssh -n rose.dos.cit.tum.de 'uname -r; lspci -d 10ee: | grep e1:00.0')"
if ! ssh -n rose.dos.cit.tum.de 'lspci -d 10ee: | grep -q "^e1:00.0 .*913f"'; then
    echo "== U280 not on the bus -> e1/recover_u280.sh rose"; bash $X/e1/recover_u280.sh rose 2>&1 | tail -5
    ssh -n rose.dos.cit.tum.de 'lspci -d 10ee: | grep -q "^e1:00.0 .*913f"' || stop "rose U280 not back"
fi
claim rose
echo "== $(date -u +%T) rose libraries: $(ssh -n rose.dos.cit.tum.de 'bash -c "for b in /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build_fid/uwin_pingpong /scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build_red/ce_colln /home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp/rdma_colln; do ldd \$b | grep -c \"not found\"; done" | tr "\n" " "') missing (want 0 0 0)"
run() { local name=$1 pat=$2 log=$3; shift 3; echo "== $(date -u +%T) $name -> $log"; "$@" > $log 2>&1; grep -qE "$pat" $log && echo "$name: $(grep -E "$pat" $log | tail -1)" || stop "$name: $(grep -E 'FAILED|WARN' $log | tail -2 | tr '\n' '|')"; }
run storeswap 'STORESWAP DONE' $X/e2/run_storeswap_20261111.log bash $X/e2/run_storeswap_20261111.sh
run breakdown 'BREAKDOWN DONE' $X/e2/run_breakdown_f6m_rose.log bash $X/e2/run_breakdown_20261028.sh
run rdma2rep 'COLL2F DONE' $X/e5_ptdma/run_coll2f_f6m_rose.log env PARTS=rdma RVARS=hoststepf COLLS="rs ar_ring" SIZES="4194304 16777216" bash $X/e5_ptdma/run_coll2fid_20261025.sh
run loom2rep 'REDSHIFT DONE' $X/e5_ptdma/run_redloom2_f6m_rose.log env SIZES="16777216" bash $X/e5_ptdma/run_redloom2_20261028.sh
for h in amy rose clara; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog release > /dev/null 2>&1 && echo released')"; done
echo "AFTER CHAIN END $(date -Is)"
