#!/usr/bin/env bash
# Region-table points again with the dont_touch index wrapper (jobs_v1 = BRAM-absorbing wrapper).
D=$(cd "$(dirname "$0")" && pwd); cd "$D"
{ echo "== exports rerun $(date -u +%FT%TZ)"
  printf '%s\n' "exports 16 orig" "exports 16 new" "exports 64 new" "exports 256 new" "exports 1024 new" |
  xargs -P 5 -L 1 ./run_job.sh
  echo "== EXPORTS DONE $(date -u +%FT%TZ)"; } >> sweep.log 2>&1
