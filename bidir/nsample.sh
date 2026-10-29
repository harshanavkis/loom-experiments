#!/usr/bin/env bash
# sample the U280's RoCE TX/RX packet counters for SECONDS, one line per read: t_ms tx rx
end=$(( $(date +%s%N) + ${1:-5} * 1000000000 )); t0=$(date +%s%N)
while [ $(date +%s%N) -lt $end ]; do
  v=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats | awk -F: '/^ROCE TX pkgs/{tx=$2} /^ROCE RX pkgs/{rx=$2} END{printf "%d %d", tx, rx}')
  echo "$(( ($(date +%s%N) - t0) / 1000 )) $v"
done
