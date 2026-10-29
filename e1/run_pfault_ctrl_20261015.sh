#!/usr/bin/env bash
# 2026-10-15: positive control for kp_pfault.sh: probes on, /proc/interrupts + kprobe_profile before/after one Loom
# V80 landing run (64 MiB x1, 3 reps), trace dumped, probes off.
C=/scratch/harshanavkis/loom-proj/Coyote; CE=$C/examples/loom_ce/sw/build; KP=/home/harshanavkis/loom-experiments/e1/kp_pfault.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_pfault_ctrl; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 15 amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
trap 'for h in amy rose; do on $h "sudo $KP off"; done; hog_release' EXIT
irq() { on $1 "grep -E 'coyote' /proc/interrupts" | awk '{s=0; for(i=2;i<=NF-3;i++) s+=$i; printf "%s=%d ", $NF, s}'; }
prof() { on $1 "sudo cat /sys/kernel/tracing/kprobe_profile" | grep -E 'pf_|pfret_|isr_' | awk '{printf "%s=%s ", $1, $2}'; }
for h in amy rose; do on $h "sudo $KP on" > /dev/null; echo "$h before: irq $(irq $h)| probes $(prof $h)"; done
on amy "cd $CE && sudo stdbuf -oL timeout 60 $N ./ce_remote --server --land-v80 --no-stamp --trace 2 --size 67108864 --port 25300" > $OUT/server.log 2>&1 & sp=$!
sleep 4
on rose "cd $CE && sudo stdbuf -oL timeout 50 $N ./ce_remote --client 131.159.102.20 --reps 3 --burst 1 --prog --port 25300" > $OUT/client.log 2>&1; wait $sp
for h in amy rose; do echo "$h after:  irq $(irq $h)| probes $(prof $h)"; on $h "sudo $KP dump" > $OUT/$h.trace; echo "$h trace lines: $(grep -c . $OUT/$h.trace)"; done
echo "CTRL: engine $(sed -nE 's/^ +program: .*\(([0-9.]+) GB\/s\)/\1/p' $OUT/client.log | tr '\n' ' ') $OUT"
