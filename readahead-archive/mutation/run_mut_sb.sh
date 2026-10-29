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
mut wrap        loom_read.sv "(SLOT_W+2)'(s_out)" "(SLOT_W+2)'(wp - rp)"
mut pktend      loom_rx.sv   "assign m_cmp_valid = rret_end || (i_here && rr_ok);" "assign m_cmp_valid = i_here && rr_ok;"
mut nodropstore loom_read.sv "wire ev_land    = s_drop_store || s_drop_pkt || s_drop_write;" "wire ev_land    = s_drop_pkt || s_drop_write;"
mut nodroppkt   loom_read.sv "wire ev_land    = s_drop_store || s_drop_pkt || s_drop_write;" "wire ev_land    = s_drop_store || s_drop_write;"
mut nodropwrite loom_read.sv "wire ev_land    = s_drop_store || s_drop_pkt || s_drop_write;" "wire ev_land    = s_drop_store || s_drop_pkt;"
mut noroom      loom_read.sv "wire a_room     = (a_pg - s_tail) < RA_SPAN;" "wire a_room     = 1'b1;"
mut nobcnt      loom_read.sv "&& (b_cnt[t_idx] == 7'd0) &&" "&&"
mut noramp      loom_read.sv "((s_act && (s_fetch < s_cur + (UA'(s_d) << 12))) || (s_fetch < s_need))" "(s_act || (s_fetch < s_need))"
mut noidle      loom_read.sv "(a_b0 == l_end) && ring_idle &&" "(a_b0 == l_end) &&"
mut noneed      loom_read.sv "((s_act && (s_fetch < s_cur + (UA'(s_d) << 12))) || (s_fetch < s_need))" "(s_act && (s_fetch < s_cur + (UA'(s_d) << 12)))"
mut samebytes   loom_read.sv "wire a_seq      = s_act && a_ok && a_incr && a_win_s && (a_b0 == s_next);" "wire a_seq      = s_act && a_ok && a_incr && a_win_s && (a_b0 <= s_next);"
mut raoff       loom_read.sv "wire ra_drop    = s_act && (ev_read || ev_land || ra_off);" "wire ra_drop    = s_act && (ev_read || ev_land);"
echo "MUT DONE"
