#!/usr/bin/env bash
# Mutation pass over the read build's RTL: each mutation must make tb_loom_switch_top fail.
H=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/9f62c591-41f9-413b-a92b-cc5ba1951f3d/scratchpad/sb/examples/lsw/hw
M=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/9f62c591-41f9-413b-a92b-cc5ba1951f3d/scratchpad/mut
cp $H/src/hdl/loom_read.sv $M/loom_read.sv.keep; cp $H/src/hdl/loom_rx.sv $M/loom_rx.sv.keep
restore() { cp $M/loom_read.sv.keep $H/src/hdl/loom_read.sv; cp $M/loom_rx.sv.keep $H/src/hdl/loom_rx.sv; }
trap restore EXIT
mut() {   # <name> <file> <python old> <python new>
    restore
    python3 - "$H/src/hdl/$2" "$3" "$4" <<'PY'
import sys
p,old,new=sys.argv[1:4]
s=open(p).read()
assert s.count(old)==1, ("not found once", old)
open(p,'w').write(s.replace(old,new))
PY
    r=$(cd $H/tb && TBS=tb_loom_switch_top timeout 400 ./run_tbs.sh 2>&1)
    if echo "$r" | grep -q "^PASS: tb_loom_switch_top"; then echo "MUT $1: SURVIVED"; else echo "MUT $1: caught ($(echo "$r" | grep -E '^FAIL \[|TB FAIL' | head -2 | cut -c1-150 | tr '\n' '|'))"; fi
}
mut quietread   loom_read.sv "        if (ev_land) quiet <= '0;" "        if (ev_land || ev_read) quiet <= '0;"
mut d0two       loom_read.sv "    parameter integer RA_D0     = 4,        // pages fetched ahead when a stream starts" "    parameter integer RA_D0     = 2,        // pages fetched ahead when a stream starts"
echo "MUT DONE"
