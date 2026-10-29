#!/usr/bin/env bash
# Stable benchmarking environment on THIS host (2026-10-19, owner: consistent environment for every experiment).
#   bench_env.sh on     save the current settings, then: performance governor on every CPU + turbo boost off (EPYC 7413 at
#                       its 2.65 GHz P0 on every core), SMT off (where the BIOS has it on), automatic NUMA balancing off,
#                       shallow C-states only (/dev/cpu_dma_latency held at 0 by a helper process)
#   bench_env.sh off    restore exactly what "on" saved (idempotent; nothing saved = nothing to do)
#   bench_env.sh show   one line: governor, boost, SMT, NUMA balancing, latency holder, node-1 clocks (logged with each run)
# Following the LLVM benchmarking tips and pyperf "system tune" (fixed frequency, no turbo, SMT sibling idle, pinned
# cores); Hoefler & Belli SC'15 for reporting. Cores are pinned by the callers (BENCH_CORES below), memory to node 1.
# isolcpus / nohz_full are not used (kernel command line + reboot).
set -u
SAVE=/run/bench_env.saved           # root-owned, cleared at reboot
PIDF=/run/bench_env.latency.pid
CPUS=$(ls -d /sys/devices/system/cpu/cpu[0-9]* | sed 's|.*/cpu||' | sort -n)
SYS=/sys/devices/system/cpu
show() {
    local g b s n l f
    g=$(cat $SYS/cpu*/cpufreq/scaling_governor 2>/dev/null | sort | uniq -c | awk '{printf "%s%sx%s", (NR>1?",":""), $1, $2}')
    b=$(cat $SYS/cpufreq/boost 2>/dev/null || echo -)
    s=$(cat $SYS/smt/control 2>/dev/null || echo -)
    n=$(cat /proc/sys/kernel/numa_balancing)
    l=$( [ -f $PIDF ] && sudo kill -0 "$(cat $PIDF)" 2>/dev/null && echo held0 || echo free)
    f=$(for c in 24 30 36 42; do [ -r $SYS/cpu$c/cpufreq/scaling_cur_freq ] && echo $(( $(cat $SYS/cpu$c/cpufreq/scaling_cur_freq) / 1000 )); done | tr '\n' '/' | sed 's|/$||')
    echo "env $(hostname): governor $g boost $b smt $s numa_balancing $n dma_latency $l MHz(cpu24/30/36/42) $f online $(cat $SYS/online)"
}
case ${1:-} in
on)
    if [ ! -f $SAVE ]; then   # save once (a second "on" must not overwrite the original state)
        {
            for c in $CPUS; do [ -r $SYS/cpu$c/cpufreq/scaling_governor ] && echo "gov $c $(cat $SYS/cpu$c/cpufreq/scaling_governor)"; done
            echo "boost $(cat $SYS/cpufreq/boost 2>/dev/null || echo -)"
            echo "smt $(cat $SYS/smt/control 2>/dev/null || echo -)"
            echo "numa $(cat /proc/sys/kernel/numa_balancing)"
        } | sudo tee $SAVE > /dev/null
    fi
    [ "$(cat $SYS/smt/control 2>/dev/null)" = on ] && echo off | sudo tee $SYS/smt/control > /dev/null
    for c in $CPUS; do
        [ -e $SYS/cpu$c/cpufreq/scaling_governor ] && echo performance | sudo tee $SYS/cpu$c/cpufreq/scaling_governor > /dev/null 2>&1
    done
    [ -e $SYS/cpufreq/boost ] && echo 0 | sudo tee $SYS/cpufreq/boost > /dev/null
    echo 0 | sudo tee /proc/sys/kernel/numa_balancing > /dev/null
    if ! { [ -f $PIDF ] && sudo kill -0 "$(cat $PIDF)" 2>/dev/null; }; then
        sudo setsid bash -c 'exec 3>/dev/cpu_dma_latency; printf "\0\0\0\0" >&3; echo $$ > '$PIDF'; exec sleep 86400' \
            < /dev/null > /dev/null 2>&1 &
        sleep 1
    fi
    sleep 1
    show
    ;;
off)
    if [ -f $PIDF ]; then sudo kill "$(cat $PIDF)" 2>/dev/null; sudo rm -f $PIDF; fi
    if [ -f $SAVE ]; then
        while read -r k a b; do
            case $k in
            gov)   echo $b | sudo tee $SYS/cpu$a/cpufreq/scaling_governor > /dev/null 2>&1 ;;
            boost) [ "$a" != - ] && echo $a | sudo tee $SYS/cpufreq/boost > /dev/null ;;
            smt)   [ "$a" = on ] && echo on | sudo tee $SYS/smt/control > /dev/null ;;
            numa)  echo $a | sudo tee /proc/sys/kernel/numa_balancing > /dev/null ;;
            esac
        done < <(sudo cat $SAVE)
        # governors of the SMT siblings that came back online after "smt on"
        while read -r k a b; do [ $k = gov ] && echo $b | sudo tee $SYS/cpu$a/cpufreq/scaling_governor > /dev/null 2>&1; done < <(sudo cat $SAVE)
        sudo rm -f $SAVE
    fi
    show
    ;;
show) show ;;
*) echo "usage: $0 on|off|show"; exit 2 ;;
esac
