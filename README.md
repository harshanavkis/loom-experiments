# Loom experiments

Scripts, plotting and model code, and the measured / modelled data behind the Loom paper's prototype and model results.
Third-party code is not stored here: `bash fetch_thirdparty.sh` fetches it (pinned nixpkgs + upstream commits). Build
outputs are not stored either; every run directory records the md5 of the binaries and images it used (`binaries.md5`).

Related repos: Coyote (`github.com/harshanavkis/Coyote`, branches `loom-v80` .. `icrc-fast`: switch RTL, driver, `ce_*` /
`uwin_*` tools, `scripts/fpga/setup_loom_hosts.sh`), the ASTRA-sim fork (`github.com/harshanavkis/astra-sim`, branch
`loom`: LoomNet model, `e8-astrasim/tools` incl. `plot_strips.py` for Figs 8, 10, 11), the paper (Overleaf).

## Layout (main parts)
- `e1/ e2/ e4/ e5_ptdma/` prototype experiments: `run_*.sh` drivers, one `<UTC time>_<name>/` directory per session with
  per-point logs, `nstats.log`, `bench_env.log`, `binaries.md5`. Fig 8: `e5_ptdma/*_fig9s*`, `e2/*_reads`, `e2/*_rdchunk4k`,
  `e2/*_breakdown`; Fig 9: `e5_ptdma/*_lstep`, `*_coll2f`, `*_coll3`, `*_redloom`, plotted by `e5_ptdma/plot_coll_absbars.py`.
- `val_model/` model validation through ASTRA-sim (`run_val_astra.py`, `run_val_an.py` helpers, `runs_astra/<run>`,
  `runs_astra/current` = the paper's model) and the sensitivity sweeps (`run_sweep_astra.py`).
- `regress/` full regression of every new U280 image (Coyote `examples/loom_switch/regress.sh`).
- `perf_rdma_*`, `ptdma_q/`, `latency/`, `gpu-posted/`, `nvshmem-loopback/`, `perftest-*` baselines and micro-tools.
- `chain_*.sh` multi-step runs; `images.sh` the standard bitstreams; `bench_env.sh` the controlled host environment;
  `e1/recover_u280.sh` card recovery after a host reset.
