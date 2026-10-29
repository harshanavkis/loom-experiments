#!/usr/bin/env bash
# 2026-10-13 push ceiling: can the U280 take MORE than 10.6 GB/s when the writes into it are its own (MPS 512)?
# A faster sender than rose's Loom path (capped at 10.6 by rose's own U280 inbound): rose's U280 on the stock RDMA
# image (perf_rdma, landing_client from rose's HOST memory, ~12 GB/s) -> RoCE -> amy U280 (Loom image) loom_rx:
#   A  ce_remote --passive              lands in amy's host memory (control: the RDMA -> Loom landing rate)
#   B  ce_remote --passive --land-self  lands in amy's OWN U280 uwin (root complex -> back into amy's U280, dropped)
# B > 10.6 => the U280 takes more in its own (bigger) writes; B ~ 10.6 => same cap whatever the sender.
# rose's U280 is restored to the standard Loom image at the end (V80s untouched).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_landself_rdma; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # setup <name> <u280.bit>: rose only
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $2 - rose > $OUT/setup_$1.log 2>&1
        grep -q '^SETUP OK' $OUT/setup_$1.log && break
    done
    grep -E '^SETUP|FAILED|not starting|did not come back' $OUT/setup_$1.log; grep -q '^SETUP OK' $OUT/setup_$1.log
}
rsync -a $CE/ amy.dos.cit.tum.de:$CE/ || { echo "rsync to amy FAILED"; exit 1; }
AMY_IP=131.159.102.20; P=18810
echo "== $(date +%T) setup rose U280 = RDMA ($U280_RDMA)"
if setup rdma $U280_RDMA; then
    for mode in host self; do
        P=$((P + 2)); L=$OUT/$mode; X=""; [ $mode = self ] && X="--land-self"
        echo "== $(date +%T) $mode: rose host -> RDMA -> amy loom_rx -> $mode"
        on amy "cd $CE && sudo stdbuf -oL timeout 150 $NUMA ./ce_remote --passive $X --size 67108864 --msg 1048576 --reps 6 --port $P" > $L.server.log 2>&1 & sp=$!
        sleep 5
        on rose "cd $T && sudo timeout 120 $NUMA ./landing_client $AMY_IP --size 67108864 --msg 1048576 --reps 6 --gap-ms 50 --port $P" > $L.client.log 2>&1
        echo "   client rc=$?"; wait $sp; echo "   server rc=$?"
        grep -E "run [0-9]+:|own uwin|PASSIVE|words wrong|stalled|FAIL|rror" $L.server.log | sed 's/^/   /'
        grep -E "FAIL|rror|GB/s" $L.client.log | head -4 | sed 's/^/   client: /'
    done
else
    echo "SETUP FAILED for the RDMA image - restoring"
fi
echo "== $(date +%T) setup rose U280 = Loom ($U280_LOOM)"
setup back $U280_LOOM || { echo "RESTORE FAILED - rose U280 not on the Loom image"; exit 1; }
echo "landself_rdma: done $(date -Is) $OUT"
