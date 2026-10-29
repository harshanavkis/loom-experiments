#!/usr/bin/env bash
# 2026-10-15: are the ~150-250 us host PCIe write stalls idle-state related? Loom program puts rose's V80 -> amy
# (V80 --trace 2, and host), 64 MiB x1, 10 runs each, in 4 phases: base | rose C2 (CC6) off | rose C2 off + amy's
# CPUs kept busy (nice 19 spinners that exit by themselves after 100 s; amy has no cpuidle driver) | base again.
# Rose's C2 is re-enabled on exit. Standard images expected (no setup here).
#   tmux: bash ~/loom-experiments/e1/run_idle_ab_20261015.sh 2>&1 | tee ~/loom-experiments/e1/run_idle_ab_20261015.log
C=/scratch/harshanavkis/loom-proj/Coyote; CE=$C/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_idle_ab; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 25 amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
c2() { on rose "sudo bash -c 'for f in /sys/devices/system/cpu/cpu*/cpuidle/state2/disable; do echo $1 > \$f; done; cat /sys/devices/system/cpu/cpu*/cpuidle/state2/disable | sort | uniq -c | tr -s \" \" | tr \"\\n\" \" \"'"; }
trap 'echo "rose C2 disable flags restored: $(c2 0)"; hog_release' EXIT
[ "$(on rose "cat /sys/devices/system/cpu/cpu*/cpuidle/state2/disable | sort -u")" = 0 ] || { echo "IDLE: rose C2 not all enabled at start, stopping"; exit 1; }
PORT=26100
runs() {   # runs <phase>
    for dst in v80 host; do
        PORT=$((PORT + 2)); L=$OUT/$1_$dst
        sflags=""; [ $dst = v80 ] && sflags="--land-v80 --no-stamp --trace 2"
        on amy "cd $CE && sudo stdbuf -oL timeout 120 $N ./ce_remote --server $sflags --size 67108864 --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 4
        on rose "cd $CE && sudo stdbuf -oL timeout 100 $N ./ce_remote --client 131.159.102.20 --reps 10 --burst 1 --prog --port $PORT" > $L.client.log 2>&1 \
            || { echo "IDLE: client $1 $dst failed (logs $L.*), stopping"; wait $sp; exit 3; }
        wait $sp || { echo "IDLE: server $1 $dst failed (logs $L.*), stopping"; exit 3; }
        eng=$(sed -nE 's/^ +program: .*\(([0-9.]+) GB\/s\)/\1/p' $L.client.log | tail -n +2)   # run 0 = cold, left out
        st=$(grep -E '^ +loom_rx over' $L.server.log | tail -n +2 | sed -nE 's/.*, ([0-9]+) stalled.*/\1/p')
        echo "IDLE $1 -> $dst: engine (runs 1-9) $(echo $eng | tr '\n' ' ')| clean (>= 12.2) $(echo "$eng" | awk '$1 >= 12.2' | wc -l)/9 | receiver write stalls $(echo "$st" | awk '$1 > 0' | wc -l)/9$(grep -qE '^FAIL' $L.*.log && echo ' FAIL')"
    done
}
runs 1_base
[ -n "${ONLY_BASE:-}" ] && { echo "IDLE: done (ONLY_BASE) $(date -Is) $OUT"; exit 0; }   # ONLY_BASE (env): the baseline phase only
echo "rose C2 disabled: $(c2 1)"
runs 2_roseC2off
on amy "setsid nohup /home/harshanavkis/loom-experiments/e1/spin_all.sh 100 > /dev/null 2>&1 < /dev/null &"
sleep 2; echo "amy spinners: $(on amy "pgrep -c -f 'end=.*SECONDS'"), load $(on amy "cut -d' ' -f1 /proc/loadavg")"
runs 3_roseC2off_amybusy
echo "rose C2 enabled: $(c2 0)"
echo "amy spinners left (exit by themselves within 100 s): $(on amy "pgrep -c -f 'end=.*SECONDS'")"
runs 4_base_again
echo "IDLE: done $(date -Is) $OUT"
