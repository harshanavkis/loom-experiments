#!/usr/bin/env bash
# 2026-10-15, run as root on amy/rose: kp_pfault.sh on|off|dump|clear - kprobes (group loomkp, trace_clock mono) on
# the Coyote drivers' page-fault handler (+ return) and ISR, U280 (coyote_driver) and V80 (coyote_driver_versal).
# Only our loomkp probes are added/removed; other kprobes stay.
T=/sys/kernel/tracing
case $1 in
on)
    echo 0 > $T/tracing_on; echo mono > $T/trace_clock; echo 16384 > $T/buffer_size_kb
    for p in u280:coyote_driver v80:coyote_driver_versal; do
        t=${p%%:*}; m=${p#*:}
        echo "p:loomkp/pf_$t $m:vfpga_pfault_handler" >> $T/kprobe_events || exit 1
        echo "r:loomkp/pfret_$t $m:vfpga_pfault_handler" >> $T/kprobe_events || exit 1
        echo "p:loomkp/isr_$t $m:vfpga_isr" >> $T/kprobe_events || exit 1
    done
    echo 1 > $T/events/loomkp/enable; echo > $T/trace; echo 1 > $T/tracing_on
    grep loomkp $T/kprobe_events ;;
off)
    echo 0 > $T/tracing_on
    [ -d $T/events/loomkp ] && echo 0 > $T/events/loomkp/enable
    for e in $(sed -nE 's/^[pr][0-9]*:loomkp\/([a-z0-9_]+) .*/\1/p' $T/kprobe_events); do echo "-:loomkp/$e" >> $T/kprobe_events; done
    echo > $T/trace; echo local > $T/trace_clock
    echo "loomkp left: $(grep -c loomkp $T/kprobe_events)" ;;
dump)  grep -v '^#' $T/trace ;;
clear) echo > $T/trace ;;
*) echo "usage: $0 on|off|dump|clear"; exit 2 ;;
esac
