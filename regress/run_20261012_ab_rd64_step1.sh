#!/usr/bin/env bash
# 2026-10-12 A/B for the uwinra regression abort (step 1: rose V80 -> amy V80 HBM, fence = garbage + count, every
# copy): the same step with amy's V80 on the CURRENT standard image (rd64). Same failure => rose's V80 (older unknown
# image, no JTAG, HEAD's tools) is the cause, not uwinra. Leaves both hosts on the standard images.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
OUT=/home/harshanavkis/loom-experiments/regress/20261012_ab_rd64_step1; mkdir -p $OUT
while tmux has-session -t uwinra_regress 2>/dev/null; do sleep 10; done
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
md5sum $V80_LOOM $U280_LOOM | tee $OUT/images.md5
echo "== $(date +%T) setup: amy U280 Loom + V80 rd64 (standard); rose U280 Loom + V80 driver only"
for try in 1 2; do
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80_LOOM amy > $OUT/setup_amy.log 2>&1
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - rose > $OUT/setup_rose.log 2>&1
    [ "$(cat $OUT/setup_amy.log $OUT/setup_rose.log | grep -c '^SETUP OK')" = 2 ] && break
done
grep -hE '^SETUP|FAILED|not starting' $OUT/setup_amy.log $OUT/setup_rose.log
[ "$(cat $OUT/setup_amy.log $OUT/setup_rose.log | grep -c '^SETUP OK')" = 2 ] || { echo "SETUP FAILED"; exit 1; }
STEPS=1 COMPARE=/home/harshanavkis/loom-experiments/regress/20261007_loom-ce-rd64/metrics.tsv $C/examples/loom_switch/regress.sh $OUT
echo "AB: regress.sh exit $? $(date -Is)"
grep -hE '^(ok|FAIL) copy' $OUT/hbm_*server.log | head -4
