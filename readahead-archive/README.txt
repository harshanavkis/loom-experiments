Read-ahead in loom_read (DESIGN.md 6), not pursued (owner, 2026-10-05: too
complex for an interconnect; 32 reads in flight without caching kept).
v1-loom-v80-readahead/  the built-in-sim version (branch loom-v80-readahead,
                        ef27a383 RTL + TB T17-T24, cdbb3b61 docs), on top of
                        loom-v80 6432b5dd. 8/8 mutations caught, OOC +1.22 ns.
v2-uncommitted-...diff  untested work on top of v1: loom_table uc_* write
                        lookup, loom_ingress w_acc/w_done, loom_read
                        get/write ordering + narrowed own-write drop + ramp.
                        The get/write ORDERING part also fixes a pre-existing
                        gap in plain gets (a get can pass a write whose AW was
                        taken but whose beats have not reached the queue).
