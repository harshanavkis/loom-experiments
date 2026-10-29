#!/usr/bin/env bash
# 2026-10-15, run as root on amy/rose: kp_iommu.sh on|off|dump|clear - kprobes (group loomio, trace_clock mono) on the
# AMD IOMMU flush/invalidation paths. Only our loomio probes are added/removed; other kprobes stay.
T=/sys/kernel/tracing
case $1 in
on)
    echo 0 > $T/tracing_on; echo mono > $T/trace_clock; echo 16384 > $T/buffer_size_kb
    for f in amd_iommu_domain_flush_pages amd_iommu_flush_iotlb_all amd_iommu_iotlb_sync domain_flush_complete \
             iommu_completion_wait.isra.0 amd_iommu_flush_all_caches iommu_flush_dte; do
        n=$(echo $f | sed -E 's/\.isra\.0//; s/amd_iommu_//; s/iommu_//'); n=${n:0:20}
        echo "p:loomio/$n $f" >> $T/kprobe_events 2>/dev/null || echo "cannot probe $f"
    done
    echo 1 > $T/events/loomio/enable; echo > $T/trace; echo 1 > $T/tracing_on
    grep loomio $T/kprobe_events ;;
off)
    echo 0 > $T/tracing_on
    [ -d $T/events/loomio ] && echo 0 > $T/events/loomio/enable
    for e in $(sed -nE 's/^[pr][0-9]*:loomio\/([a-z0-9_]+) .*/\1/p' $T/kprobe_events); do echo "-:loomio/$e" >> $T/kprobe_events; done
    echo > $T/trace; echo local > $T/trace_clock
    echo "loomio left: $(grep -c loomio $T/kprobe_events)" ;;
dump)  grep -v '^#' $T/trace ;;
clear) echo > $T/trace ;;
*) echo "usage: $0 on|off|dump|clear"; exit 2 ;;
esac
