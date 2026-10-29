#!/usr/bin/env bash
# 2026-10-15: test the uwin_ra WINDOW V80 image (build_oct15_rawin, Coyote 0fe84ab0). 1) test_build.sh: wait for the
# build, stage loom-ce-rawin, set up amy + rose (U280_LOOM + the new V80 image), full regression against
# regress/20261015_std-qdma64-v80drv, ce_prog. 2) the RDMA pull baseline from V80 memory (U280_RDMA, the V80s keep the
# new image: V80_SETUP=-) with uwin_ra STRICT (--read-ahead 2) and WINDOW (6), V80 -> V80 and V80 -> host, 4 KiB -
# 64 MiB, 10 runs, per-run counters. Hosts end on U280_LOOM + loom-ce-rawin. Run in tmux on clara.
C=/scratch/harshanavkis/loom-proj/Coyote; E=/home/harshanavkis/loom-experiments/e1
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
$C/scripts/fpga/test_build.sh ce build_oct15_rawin loom-ce-rawin /home/harshanavkis/loom-experiments/regress/20261015_std-qdma64-v80drv/metrics.tsv
rc=$?; echo "CHAIN: test_build exit $rc $(date -Is)"
[ $rc = 0 ] || { echo "CHAIN: stopping (no image or no hosts)"; exit 1; }
RAS="2 6" RUN_CTR=1 SRCS=v80 DSTS="v80 host" MSGS="4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864" \
    REPS=10 V80_SETUP=- SKIP_STEP7=1 TAG=rawin HOG_MIN=60 bash $E/run_e1_rdma_20261015.sh
echo "CHAIN: done $(date -Is)"
