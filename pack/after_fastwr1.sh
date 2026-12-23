#!/usr/bin/env bash
# Night of 2026-12-22: after the test chain of the U280 image with everything (tmux fastwr_chain) ended with 0 failures, by itself, in tmux fastwr_after; prints AFTER lines:
#   1 counters: cycles a host write (csr_fastwr1.sh, no pings); 2 more than 2^23 writes under 64 B into rose's card, the last ones amid bulk traffic (the counter overflow, 8a046e33)
#   3 vm dmatest 1 MiB, 3 times; 4 standard image back on both hosts; 5 vm dmatest again, 3 times, on it
# If the test failed or was held nothing is run and nothing is changed.
set -u
export SSH_AUTH_SOCK= LOOM_HOG="off (no hosthog for dev runs)"
P=/home/harshanavkis/loom-experiments/pack; C=/scratch/harshanavkis/loom-proj/Coyote; L=$C/examples/loom_switch
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-fastwr1/hw/bitstreams/cyt_top.bit; STD=/home/harshanavkis/coyote-bitstreams/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit
say() { echo "AFTER $(date +%H:%M) $*"; }
say "waiting for the test chain (tmux fastwr_chain)"
while tmux has-session -t =fastwr_chain 2>/dev/null; do sleep 30; done
grep -qE '^TEST DONE.* 0 failure' $P/chain_fastwr1.out || { say "STOP: the test did not end with 0 failures, nothing more is run, cards left as they are: $(grep -E 'HELD|STOP|TEST (DONE|FAILED)' $P/chain_fastwr1.out | tail -1)"; exit 1; }
O=$P/$(date -u +%Y%m%d_%H%M)_after_fastwr1; mkdir -p $O; cp $L/sw/build/{loom_scatter,uwin_pingpong,csrs} $L/sw/build/coyote/libcoyote.so $O/
R="cd $O && sudo env LD_LIBRARY_PATH=$O"

say "1 counters"
EXTRA=--no-ping timeout 900 bash $P/csr_fastwr1.sh > $O/csr.log 2>&1; grep -E '^CSR|FAILED' $O/csr.log | sed 's/^/AFTER   /'

small() { ssh -n rose "$R timeout 20 ./csrs 113" 2>/dev/null | awk '$1 == 113 {print $NF}'; }
PORT=26000
pp() {   # pp <rounds>: 8 B ping-pong amy <-> rose
    PORT=$((PORT + 8))
    ssh -n amy "$R timeout 280 taskset -c 24-47 ./uwin_pingpong --server --port $PORT --size 8 --rounds $1" > $O/pp_$PORT.server.log 2>&1 & local s=$!
    sleep 3; ssh -n rose "$R timeout 270 taskset -c 24-47 ./uwin_pingpong --client 131.159.102.20 --port $PORT --size 8 --rounds $1" > $O/pp_$PORT.client.log 2>&1; wait $s
}
sc() {   # sc <label> <options>: bulk traffic amy -> rose, PACK on, every word checked
    local l=$1; shift; PORT=$((PORT + 8))
    ssh -n rose "$R stdbuf -oL timeout 200 taskset -c 24-47 ./loom_scatter --server --port $PORT" > $O/$l.rose.log 2>&1 & local s=$!
    sleep 3; ssh -n amy "$R stdbuf -oL timeout 170 taskset -c 24-47 ./loom_scatter --client 131.159.102.21 --port $PORT --rounds 30 --pack on $*" > $O/$l.amy.log 2>&1; wait $s
    say "  $l: $(grep -m1 -oE 'LOOM SCATTER (PASS|FAIL).*|FAIL: .*' $O/$l.amy.log || echo 'NO VERDICT (hung?)') $(grep -oE '^[0-9]+ rounds:.*|[0-9.]+ GB/s;' $O/$l.amy.log | grep -oE '[0-9.]+ GB/s' | tail -1); small writes landed on rose $(small)"
}
say "2 small writes, 2^23 = 8388608; landed on rose so far: $(small)"
T=$((8388608 - 20000))
for t in 1 2 3 4; do
    n=$(small); r=$((T - n)); [ $r -gt 3000 ] || break
    [ $t = 1 ] && { pp 20000; m=$(small); PER=$(( (m - n) / 20000 )); [ $PER -ge 1 ] || PER=1; r=$((T - m)); say "  $PER small writes a round"; }
    pp $((r / PER)); say "  push $t: now $(small) ($(grep -hoE 'UWIN PINGPONG (PASS|FAIL).*' $O/pp_$PORT.client.log | head -1 | cut -c1-60))"
done
sc cross_scat4 --mode scatter --threads 4       # ~115,000 more writes under 64 B among the bulk ones: 2^23 is crossed here
sc after_seq --mode seq
n=$(small); [ "${n:-0}" -gt 8388608 ] && say "  2^23 crossed ($n)" || say "  2^23 NOT crossed (${n:-?})"

vm3() {   # vm3 <image> <label>
    local i; for i in 1 2 3; do
        env IMG=$1 DEV_EXTRA= PORT=$((27000 + 20 * NV)) DT_SIZE=1048576 DT_ITERS=1000 timeout 280 $L/jigsaw/scripts/run_vm.sh dmatest > $O/vm_$2_$i.log 2>&1; NV=$((NV + 1))
        say "  vm 1 MiB, $2, run $i: $(grep -m1 -oE 'summary .*' $O/vm_$2_$i.log | cut -c1-80 || true)"
    done
}
NV=0
say "3 vm dmatest 1 MiB on the new image"; vm3 $IMG new
say "4 standard image back"; timeout 600 $C/scripts/fpga/setup_loom_hosts.sh $STD none amy rose > $O/restore.log 2>&1; grep -E '^SETUP|FAIL' $O/restore.log | cut -c1-120 | sed 's/^/AFTER   /'
[ "$(grep -c '^SETUP OK' $O/restore.log)" = 2 ] && { say "5 vm dmatest 1 MiB on the standard image"; vm3 $STD standard; }
say "END $O"
