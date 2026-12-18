#!/usr/bin/env bash
# Waits for the booking of hacc-gpu-u55c-01 and the owner's password login there (our key works only after it), checks that nobody else is on the server, then runs gpu_pair_run.sh.
#   START="2026-12-17 23:30" END="2026-12-18 02:30" OUT=<folder> [RCCL=1 HOLD=10 ...] bash start_when_logged_in.sh      (tmux on clara; dates in full: a booking can pass midnight)
set -uo pipefail
G=hacc-gpu-u55c-01; S=$(TZ=Europe/Zurich date -d "${START:?}" +%s) || exit 1; E=$(TZ=Europe/Zurich date -d "${END:?}" +%s) || exit 1; mkdir -p "${OUT:?}"
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
[ "$E" -gt "$S" ] || { echo "NOT STARTED: END is before START"; exit 1; }
say "waiting for $START"; while [ "$(date +%s)" -lt "$S" ]; do sleep 5; done
say "waiting for the login on $G"
until timeout 40 ssh -n -o BatchMode=yes -o ConnectTimeout=15 $G 'test -r ~/.ssh/authorized_keys && echo LOGIN_OK' 2> /dev/null | grep -q LOGIN_OK; do [ "$(date +%s)" -lt $((E - 2700)) ] || { echo "NOT STARTED: no login until 45 min before the end"; exit 1; }; sleep 20; done
say "login works"
timeout 60 ssh -n -o BatchMode=yes $G 'echo "logged in: $(who | awk "{print \$1}" | sort | uniq -c | tr -s " " | tr "\n" ";")"; me=$(id -un); echo "OTHERS $(who | awk -v m=$me "\$1 != m" | wc -l)"
    echo "programs of other users:"; ps -eo uid=,user:20=,etime=,comm= | awk -v i=$(id -u) "\$1 > 60000 && \$1 != 65534 && \$1 != i" | head; echo "PyTorch folder: $(ls /pub/scratch/hunnibhavi/loom-torch 2>&1 | tr "\n" " ")"; uptime; lsmod | grep -c ^loom_coyote; rocm-smi --showpids 2> /dev/null | grep -iE "pid|no kfd" | head -5' 2> /dev/null | grep -vE '^\||^\+-' | tee "$OUT/before.log"
grep -q '^OTHERS 0$' "$OUT/before.log" || { echo "NOT STARTED: somebody else is on the server (before.log)"; exit 1; }
exec bash "$(dirname "$0")/gpu_pair_run.sh"
