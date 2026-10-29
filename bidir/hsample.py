#!/usr/bin/env python3
# Sample this host's U280 shell DMA counters (cyt_attr_hstats) for SECONDS,
# one line per read: t_us, then per channel: H2C req, C2H req, H2C cpl,
# C2H cpl, H2C beats, C2H beats (cumulative, as the shell counts them).
# Run as root: sudo python3 hsample.py SECONDS > out
import re, sys, time

PATH = "/sys/kernel/coyote_sysfs_0/cyt_attr_hstats"
secs = float(sys.argv[1]) if len(sys.argv) > 1 else 5.0
t0 = time.monotonic_ns()
end = t0 + int(secs * 1e9)
while time.monotonic_ns() < end:
    with open(PATH) as f:
        txt = f.read()
    t = (time.monotonic_ns() - t0) // 1000
    vals = re.findall(r"cnt (?:H2C|C2H): (-?\d+)", txt)
    print(t, " ".join(vals), flush=False)
sys.stdout.flush()
