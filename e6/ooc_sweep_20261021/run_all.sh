#!/usr/bin/env bash
# All points in parallel; one log line per start/done/fail in sweep.log.
D=$(cd "$(dirname "$0")" && pwd); cd "$D"
{ echo "== sweep $(date -u +%FT%TZ) on $(hostname)"
  printf '%s\n' "table 16 orig" "exports 16 orig" \
    "table 16 new" "table 64 new" "table 256 new" "table 1024 new" \
    "exports 16 new" "exports 64 new" "exports 256 new" "exports 1024 new" |
  xargs -P 10 -L 1 ./run_job.sh
  echo "== ALL DONE $(date -u +%FT%TZ)"; } >> sweep.log 2>&1
