#!/usr/bin/env bash
# 2026-10-15: keep every CPU of this host busy for $1 seconds (default 100), nice 19; each spinner exits by itself.
S=${1:-100}
for i in $(seq $(nproc)); do nice -n 19 bash -c "end=\$((SECONDS + $S)); while [ \$SECONDS -lt \$end ]; do :; done" & done
wait
