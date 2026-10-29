#!/usr/bin/env bash
# The 2026-10-07 22:13 rerun (perf_rdma-ackgap16 + loom-ce-rd64) had one bad
# V80 -> V80 landing (1 MiB msgs, MRRS 4096, run 2: last 8 B never landed,
# 3 words wrong). How often, and which side: V80 -> V80, host -> V80 (the V80
# landing alone), V80 -> host (the V80 source read alone); 1 MiB msgs, MRRS
# 512 and 4096, 4 x land_server --reps 3 each; land_server now prints the
# first wrong words' offsets. Waits for tmux rerun and e2_sq_lazy.
while tmux has-session -t rerun 2>/dev/null || tmux has-session -t e2_sq_lazy 2>/dev/null; do sleep 30; done
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
O=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80_repeat; mkdir -p $O
(cd $T && nix-shell -p cmake gcc boost --run "make land_server 2>&1 | grep -E ' error|Built target land'") || { echo "REPEAT: build failed"; exit 1; }
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image, log; two tries
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $V80_LOOM amy rose > $2 2>&1
        grep -q FAILED $2 || break
    done
    grep -E '^SETUP|FAILED' $2; ! grep -q FAILED $2
}
echo "images: $(md5sum < $U280_RDMA | cut -c1-8) rdma, $(md5sum < $V80_LOOM | cut -c1-8) v80; land_server $(md5sum < $T/land_server | cut -c1-8)"
setup $U280_RDMA $O/setup.log || { echo "REPEAT: setup failed"; exit 1; }
PORT=22700
for mrrs in 4096 512; do
    case $mrrs in 512) v=2000;; 4096) v=5000;; esac
    on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000"
    for rep in 1 2 3 4; do
        for case in "v80 v80" "host v80" "v80 host"; do
            set -- $case; src=$1; dst=$2
            PORT=$((PORT + 2)); L=$O/${src}_to_${dst}_mrrs${mrrs}_rep$rep
            sflags=""; [ $dst = v80 ] && sflags="--land-v80 --stamp"
            cflags=""; [ $src = v80 ] && cflags="--src-v80 1"
            on amy "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
            sleep 3
            on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
            wait $sp
            echo "REPEAT MRRS $mrrs rep $rep, $src -> $dst: $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\1 \2/p' $L.server.log | tr '\n' ' ')| $(grep -hE 'words wrong' $L.server.log) | $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
            grep -hE '^land_server: word' $L.server.log | sed 's/^/    /'
            grep -q 'LAND SERVER PASS' $L.server.log || { setup $U280_RDMA $L.setup.log; on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000"; }
        done
    done
done
on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=2000:7000"
setup $U280_LOOM $O/setup_back.log
echo "REPEAT: done $(date -Is) $O"
