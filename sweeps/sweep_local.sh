#!/usr/bin/env bash
# ce_local over sizes 4K-64M x 6 copies; prints size, median warm host GB/s, median warm CE GB/s.
#   PIN="<numactl> -N 1 -m 1" sweep_local.sh OUTDIR [--land-v80]
set -u
BIN=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build/ce_local
OUT=$1; shift
mkdir -p "$OUT"
REPS=6
printf "%10s %12s %12s %8s\n" bytes host_GB/s CE_GB/s ok
for s in 4096 16384 65536 262144 1048576 4194304 16777216 67108864; do
    sudo ${PIN:-} "$BIN" "$@" $s $REPS > "$OUT/local_$s.log" 2>&1
    python3 - "$OUT/local_$s.log" $s <<'PY'
import re, sys, statistics
log, s = sys.argv[1], int(sys.argv[2])
host, ce, ok = [], [], 0
for l in open(log):
    m = re.match(r"ok\s+copy (\d+): .*\(([\d.]+) GB/s\), CE (\d+) cycles", l)
    if m:
        ok += 1
        if int(m.group(1)) >= 1:
            host.append(float(m.group(2))); ce.append(s / (int(m.group(3)) * 4e-9) / 1e9)
passed = "PASS" in open(log).read()
print(f"{s:10d} {statistics.median(host) if host else 0:12.2f} {statistics.median(ce) if ce else 0:12.2f} {ok:4d}/6{'' if passed else ' FAIL'}")
PY
done
