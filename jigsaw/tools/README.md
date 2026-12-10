# jigsaw/tools: run watchers and test drivers (2026-12-10)

Each watcher prints one line per event, for a Claude Code Monitor (30 min max, re-arm on expiry); temp files in
/tmp/hvub-watch.

- `watch_builds.sh`: the U280 builds dec10_arb and dec10_arb1g (stage changes, ERROR, 30-min stall, session end;
  tmux names matched exactly with `=bit_<name>`)
- `watch_test.sh <image dir suffix> [stall s]`: a test_image.sh run (summary lines, failure signatures, amy/rose
  ping every 15 s, kernel errors every 60 s incl. the driver's "refused" / "MMU handler error")
- `watch_log.sh <log> <end regex> [stall s]`: any run log (ping, events, kernel errors, stall)
- `watch_vm.sh <run dir suffix, e.g. vm_check> [stall s]`: a run_vm.sh run
- `steph_counters.sh` (env H_LEN, default 64G): regress.sh step H with rose's counters before/after; checks loom_rx's
  forwarded writes (word 36) == the MMU's taken writes (124); 126 = page-fault interrupts (loom_switch DESIGN.md 31)
- `reuse_test.sh`: two run_vm.sh regs runs back to back on one port (SO_REUSEADDR in cThread::initRDMA)
