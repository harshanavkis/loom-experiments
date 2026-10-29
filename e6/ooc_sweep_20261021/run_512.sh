#!/usr/bin/env bash
# 512-entry points (owner 2026-10-21: sweep 16/64/256/512).
D=$(cd "$(dirname "$0")" && pwd); cd "$D"
{ printf "%s\n" "table 512 new" "exports 512 new" | xargs -P 2 -L 1 ./run_job.sh
  echo "== 512 DONE $(date -u +%FT%TZ)"; } >> sweep.log 2>&1
