#!/usr/bin/env bash
# Does the stock GPU stack behave the same with the H200's 10-bit tags off (as it must run behind a U280, jigsaw
# DESIGN.md 8)? Runs ON steve, only when the GPU is idle:
#   ssh steve.dos.cit.tum.de bash ~/loom-experiments/gpu-vllm/tag10_steve.sh
# 1. baseline: run_steve.sh all with 10-bit tags ON; 2. DevCtl2 bit 12 (10-Bit Tag Requester Enable) cleared,
# run_steve.sh all; 3. the bit set again. The bit is changed only while no process uses the GPU (PCIe: undefined if
# it changes with reads in flight); the restore waits for an idle GPU and also runs on interrupt.
# PAUSE_PID=<pid> (+ PAUSE_MATCH, a string its command line must contain): SIGSTOP that GPU job for the test (it keeps
# its GPU memory; a stopped process counts as idle) and SIGCONT it at the end, after the bit is restored (owner
# 2026-12-10: the user agreed to a kill; a pause loses less).
set -u
BDF=15:00.0; D=$HOME/loom-experiments/gpu-vllm
SP="sudo $(command -v setpci)"
OUT=$D/$(date -u +%Y%m%d_%H%M%S)_tag10; mkdir -p $OUT
exec > >(tee $OUT/run.log) 2>&1
dc2() { $SP -s $BDF CAP_EXP+28.w; }
apps() {   # compute processes that are not stopped
    local n=0 pid; for pid in $(nvidia-smi --query-compute-apps=pid --format=csv,noheader); do
        case "$(ps -o stat= -p $pid 2>/dev/null)" in T*|'') ;; *) n=$((n + 1)) ;; esac; done; echo $n; }
util() { nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits; }
wait_idle() {   # until no compute process for 2 checks 30 s apart
    local ok=0
    while [ $ok -lt 2 ]; do
        if [ "$(apps)" = 0 ] && [ "$(util)" -lt 5 ]; then ok=$((ok + 1)); else ok=0; echo "$(date -u +%T) waiting: GPU in use ($(nvidia-smi --query-compute-apps=process_name --format=csv,noheader | tr '\n' ' '))"; fi
        [ $ok -lt 2 ] && sleep 30
    done
}
ORIG=$(dc2); echo "$(date -u +%T) DevCtl2 at start: $ORIG"
restore() {
    if [ "$(dc2)" = "$ORIG" ]; then echo "DevCtl2 is $ORIG (original)"
    else wait_idle; $SP -s $BDF CAP_EXP+28.w=$ORIG; echo "$(date -u +%T) RESTORED DevCtl2 $(dc2) (original $ORIG)"; fi
    if [ -n "${PAUSE_PID:-}" ]; then sudo kill -CONT $PAUSE_PID
        echo "$(date -u +%T) RESUMED pid $PAUSE_PID: state $(ps -o stat= -p $PAUSE_PID)"; fi
}
trap restore EXIT

if [ -n "${PAUSE_PID:-}" ]; then
    ps -o args= -p $PAUSE_PID | grep -qF "${PAUSE_MATCH:?}" || { echo "TAG10 FAILED: pid $PAUSE_PID is not '$PAUSE_MATCH'"; exit 1; }
    sudo kill -STOP $PAUSE_PID; sleep 2; echo "$(date -u +%T) PAUSED pid $PAUSE_PID ($(ps -o args= -p $PAUSE_PID)): state $(ps -o stat= -p $PAUSE_PID)"
    wait_idle; echo "$(date -u +%T) GPU idle: util $(util)%"
fi
[ "$(apps)" = 0 ] || { echo "TAG10 FAILED: GPU in use at start"; exit 1; }
echo "== $(date -u +%T) baseline, 10-bit tags ON (DevCtl2 $(dc2))"
bash $D/run_steve.sh all > $OUT/on.log 2>&1; echo "on: $(grep -oE '/home/[^ )]*_steve' $OUT/on.log | tail -1)"

wait_idle
$SP -s $BDF CAP_EXP+28.w=0000:1000
echo "== $(date -u +%T) 10-bit tags OFF (DevCtl2 $(dc2))"
[ $(( 0x$(dc2) & 0x1000 )) = 0 ] || { echo "TAG10 FAILED: bit still set"; exit 1; }
bash $D/run_steve.sh all > $OUT/off.log 2>&1; echo "off: $(grep -oE '/home/[^ )]*_steve' $OUT/off.log | tail -1)"
echo "DevCtl2 after the OFF run: $(dc2) (bit 12 still clear: $([ $(( 0x$(dc2) & 0x1000 )) = 0 ] && echo yes || echo NO))"

for m in on off; do
    s=$(grep -oE '/home/[^ )]*_steve' $OUT/$m.log | tail -1)/summary.txt
    echo "-- 10-bit tags $m:"
    grep -E 'HELLO|FAIL|pinned copies|pageable copies|OFFLINE DONE|server up|valid JSON|streaming|Successful|Failed requests|Output token|Mean TTFT|Mean TPOT|Xid' $s | cut -c1-120
done
echo "TAG10 DONE $(date -u +%T) ($OUT)"
