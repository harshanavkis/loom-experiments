#!/usr/bin/env bash
# ce_remote over sizes: server on rose (host-memory landing), client on clara, both pinned to node 1.
# Prints size, median warm GB/s (announce -> fence seen on rose; valid only >= 16 MiB), median CE GB/s.
#   sweep_remote.sh OUTDIR PORT [client args]
set -u
B=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
OUT=$1; PORT=$2; shift 2
mkdir -p "$OUT"
REPS=6
printf "%10s %12s %12s %8s\n" bytes GB/s CE_GB/s ok
for s in 4096 16384 65536 262144 1048576 4194304 16777216 67108864; do
    PORT=$((PORT + 2))
    ssh rose.dos.cit.tum.de "cd $B && sudo $NUMA -N 1 -m 1 ./ce_remote --server --size $s --port $PORT" > "$OUT/server_$s.log" 2>&1 &
    SPID=$!
    sleep 3
    sudo $NUMA -N 1 -m 1 "$B/ce_remote" --client 131.159.102.21 --reps $REPS --port $PORT "$@" > "$OUT/client_$s.log" 2>&1
    wait $SPID
    python3 - "$OUT/client_$s.log" "$OUT/server_$s.log" $s <<'PY'
import re, sys, statistics
cl, sv, s = sys.argv[1], sys.argv[2], int(sys.argv[3])
bw, ce, ok = [], [], 0
for l in open(cl):
    m = re.match(r"ok\s+copy (\d+): \d+ bytes, server saw the fence after ([\d.]+) us, 0 words wrong; CE (\d+) cycles", l)
    if m:
        ok += 1
        if int(m.group(1)) >= 1:
            bw.append(s / float(m.group(2)) / 1e3); ce.append(s / (int(m.group(3)) * 4e-9) / 1e9)
passed = "G4 PASS" in open(cl).read() and "G4 PASS" in open(sv).read()
print(f"{s:10d} {statistics.median(bw) if bw else 0:12.2f} {statistics.median(ce) if ce else 0:12.2f} {ok:4d}/6{'' if passed else ' FAIL'}")
PY
done
