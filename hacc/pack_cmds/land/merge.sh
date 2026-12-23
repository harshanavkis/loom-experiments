#!/usr/bin/env bash
# merge.sh <folder> <OUT> ...: one folder of links to the runs of several sessions, for table_land.py / table_limits.py (the runs' numbers must differ). Without the failed runs of 20261223_2238_land (setting 8, round 2: MoE
# after the GPU fault; 12, round 2: on the dead link)
set -u; M=$1; shift; mkdir -p "$M"; for o in "$@"; do for f in "$(realpath "$o")"/{rccl,flow,moe,csr,store}_*; do case $f in *20261223_2238_land/*moe_*_l8_2.*|*20261223_2238_land/*flow_l8_2.*|*20261223_2238_land/*_l12_2.*) ;; *) ln -sf "$f" "$M/" ;; esac; done; done; ls "$M" | wc -l
