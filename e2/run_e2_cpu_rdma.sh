#!/usr/bin/env bash
# E2, host to host, CPU at both ends: Loom (uwin_pingpong: CPU stores through
# the window) vs plain RDMA (rdma_pingpong, perf_rdma image: one CPU-posted
# write per round, flag in its last 8 B). 8 B .. 64 KiB, 2000 counted rounds.
# Waits for the rd64 chain (tmux rd64) to release the cards first.
while tmux has-session -t rd64 2>/dev/null; do sleep 30; done
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
SW=$C/examples/loom_switch/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80=$V80_LOOM
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_cpu_rdma; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image; two tries (rose's V80 JTAG has hung once in a while)
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $V80 amy rose > $OUT/setup_$2.log 2>&1
        grep -q FAILED $OUT/setup_$2.log || break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log; ! grep -q FAILED $OUT/setup_$2.log
}
sweep() {   # tool dir, tool, label
    local PORT=$4
    for size in 0 64 256 1024 4096 16384 65536; do
        PORT=$((PORT + 2))
        on amy "cd $1 && sudo timeout 120 $N ./$2 --server --port $PORT --size $size" > $OUT/$3_srv_$size.log 2>&1 & sp=$!
        sleep 3
        on rose "cd $1 && sudo timeout 120 $N ./$2 --client 131.159.102.20 --port $PORT --size $size --out /tmp/$3_$size.txt" > $OUT/$3_cli_$size.log 2>&1
        wait $sp
        on rose "cat /tmp/$3_$size.txt" > $OUT/$3_oneway_ns_$size.txt
        echo "$3 $(grep -E '^one-way' $OUT/$3_cli_$size.log) | $(grep -hoE 'PINGPONG (PASS|FAIL)' $OUT/$3_cli_$size.log $OUT/$3_srv_$size.log | tr '\n' ' ')"
    done
}
for h in amy rose; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
setup $U280_LOOM loom || { echo "E2: setup failed"; exit 1; }
sweep $SW uwin_pingpong loom_cpu 21500
setup $U280_RDMA rdma || { echo "E2: setup failed"; exit 1; }
sweep $T rdma_pingpong rdma 21600
setup $U280_LOOM back
echo "E2 CPU/RDMA: done $(date -Is) $OUT"
