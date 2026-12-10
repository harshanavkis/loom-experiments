#!/usr/bin/env bash
# Which PCI config-space accesses does the running NVIDIA stack make to the H200 (bus 0x15) while CUDA and vLLM work?
# (In a VM through Loom those reach loom_vfu, which keeps writes locally, jigsaw DESIGN.md 10.) Runs ON steve:
#   setsid nohup bash ~/loom-experiments/gpu-vllm/cfgtrace_steve.sh > /dev/null 2>&1 &
# kprobes on pci_bus_{write,read}_config_{byte,word,dword} filtered to bus 0x15, a stack trace per write, while
# run_steve.sh all runs; the probes are removed on any exit. Does not see config accesses through BAR0's mirror.
set -u
D=$HOME/loom-experiments/gpu-vllm; OUT=$D/$(date -u +%Y%m%d_%H%M%S)_cfgtrace; mkdir -p $OUT
exec > >(tee $OUT/run.log) 2>&1
T=/sys/kernel/tracing
w() { echo "$1" | sudo tee -a "$2" > /dev/null; }
PROBES=""
cleanup() {
    w 0 $T/tracing_on
    for p in $PROBES; do
        w '!stacktrace' $T/events/kprobes/$p/trigger 2>/dev/null
        w 0 $T/events/kprobes/$p/enable; w 0 $T/events/kprobes/$p/filter
        w "-:$p" $T/kprobe_events
    done
    w 1408 $T/buffer_size_kb; w "" $T/trace
    echo "$(date -u +%T) cleanup: kprobes left $(sudo cat $T/kprobe_events | wc -l), tracing_on $(sudo cat $T/tracing_on)"
}
trap cleanup EXIT
[ "$(sudo cat $T/kprobe_events | wc -l)" = 0 ] && [ "$(sudo cat $T/current_tracer)" = nop ] || { echo "CFGTRACE FAILED: tracing in use"; trap - EXIT; exit 1; }
w 0 $T/tracing_on; w "" $T/trace; w 16384 $T/buffer_size_kb
for sz in byte word dword; do
    w "p:hvw_$sz pci_bus_write_config_$sz bus->number devfn pos value" $T/kprobe_events && PROBES="$PROBES hvw_$sz"
    w "p:hvr_$sz pci_bus_read_config_$sz bus->number devfn pos" $T/kprobe_events && PROBES="$PROBES hvr_$sz"
done
F=$(sudo cat $T/events/kprobes/hvw_dword/format | grep -oE 'field:[a-z0-9_ ]+ [a-z_]*number' | awk '{print $NF}')
echo "probes:$PROBES; bus field '$F'"
for p in $PROBES; do
    w "$F == 0x15 && devfn == 0" $T/events/kprobes/$p/filter
    w 1 $T/events/kprobes/$p/enable
    case $p in hvw_*) w "stacktrace if $F == 0x15 && devfn == 0" $T/events/kprobes/$p/trigger ;; esac
done
w 1 $T/tracing_on
echo "== $(date -u +%T) tracing; run_steve.sh all"
bash $D/run_steve.sh all > $OUT/kit.log 2>&1
w 0 $T/tracing_on
sudo cat $T/trace > $OUT/trace.txt
echo "== $(date -u +%T) kit: $(grep -E 'STEVE GPU DONE' $OUT/kit.log | cut -c1-80)"
echo "config writes to the H200: $(grep -cE 'hvw_(byte|word|dword):' $OUT/trace.txt)"
grep -E 'hvw_(byte|word|dword):' $OUT/trace.txt | grep -oE 'hvw_[a-z]+: .*' | sed -E 's/\(0x[0-9a-f]+\) //' | sort | uniq -c | sort -rn | head -20
echo "config reads of the H200: $(grep -cE 'hvr_(byte|word|dword):' $OUT/trace.txt), by offset:"
grep -oE 'hvr_[a-z]+: .* pos=[0-9-]+' $OUT/trace.txt | grep -oE 'hvr_[a-z]+|pos=[0-9-]+' | paste - - | sort | uniq -c | sort -rn | head -20
echo "who reads (process names): $(grep -E 'hvr_' $OUT/trace.txt | awk '{print $1}' | sed -E 's/-[0-9]+$//' | sort | uniq -c | sort -rn | head -6 | tr '\n' ' ')"
echo "CFGTRACE DONE $(date -u +%T) ($OUT)"
