#!/usr/bin/env bash
# Loom between two HACC servers with one U55C each, without root: only commands HACC allows password-free (sudo -l).
#
#   END=HH:MM hacc/loom_pair.sh check|up|test|down|all <serverA> <serverB>      (from clara, in tmux, inside the booking)
#
#   check  read-only: group, kernel, device table, /dev access, huge pages, TCP from B to A
#   up     copy the stage, program the U55C (hdev), driver with the card's HACC IP/MAC, 1 GiB pages
#   test   regress.sh's steps that need neither V80 nor PTDMA: 3 uwin_probe, B loom_bytes, W loom_bigwin, L uwin_pingpong,
#          G get_bench. Stops at the first failure.
#   down   files that exist only there copied to clara (from_hacc/), driver out, default shell back (hdev revert), huge pages
#          back, files removed. Always run it before END; then release the booking if it ends early (HACC guidelines).
#   all    check, up, test, down (down also after a failure)
#
# END: end of the booking (CET). up and test do not start later than END - 15 min; down always runs.
# The owner logs in once with a password on both servers first (the home is Kerberos NFS; key logins fail before that).
# Never ping a card with more than 480 B (README of 20261215_link_test). Stage: built on hacc-build-01 from Coyote 2de68a20.
set -uo pipefail
STAGE2=${STAGE2:-}
STAGE=${STAGE:-/scratch/harshanavkis/loom-proj/hacc-stage}
CMD=${1:?usage}; A=${2:?serverA}; B=${3:?serverB}; END=${END:?END=HH:MM, the end of the booking (CET)}
OUT=${OUT:-$HOME/loom-experiments/hacc/$(date +%Y%m%d)_pair_${A}_$B}; mkdir -p "$OUT"
W=/tmp/hunnibhavi_loom; PAGES=${PAGES:-32}; PORT=${PORT:-18600}
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
clean() { tr -d '\r' | sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' | grep -vE '^\||^\+-|Ubuntu 22.04 \(x86_64\)|^Connection to .* closed|^$'; }
on()  { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | clean; }         # plain
ont() { timeout --foreground "${T:-60}" ssh -tt -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 < /dev/null | clean; }  # with a tty (sudo)
in_time() { local n e; n=$(TZ=Europe/Zurich date +%s); e=$(TZ=Europe/Zurich date -d "$END" +%s); [ $((e - n)) -gt "$1" ]; }
# the card's line of HACC's device table: index, BDF, IP and MAC (port 0)
# CARDS="<server>=<n> ...": the n-th U55C of that server instead of its first. Never a device that is not a Xilinx card: one that did not train at
# boot leaves its address to another device (hacc-gpu-u55c-01's a1:00.0 on 2026-12-17: an AMD bridge)
card() { local n=1 c; for c in ${CARDS:-}; do [ "${c%%=*}" = "$1" ] && n=${c#*=}; done; echo "CARDN=$n;"'L=$(grep -w fpga /opt/hdev/cli/devices_acap_fpga | grep u55c | sed -n ${CARDN}p); set -- $L; IDX=$1; D=/sys/bus/pci/devices/0000:$2; IP=${8%%/*}; MAC=$(echo ${9%%/*} | tr -d :); IPX=$(printf "%02X%02X%02X%02X" ${IP//./ });'' V=$(cat $D/vendor 2>/dev/null); [ "${V:-0x10ee}" = 0x10ee ] || { echo "NO CARD: $D is $V, not the U55C"; exit 1; };'; }

check() {
    local h bad=0
    for h in $A $B; do
        say "check $h"
        on $h "$(card $h)"' echo "card: index $IDX $D ip $IP ($IPX) mac $MAC id $(cat $D/device) numa $(cat $D/numa_node)"; echo "kernel $(uname -r)"; id -nG;
            id -nG | grep -qw vivado_developers && echo GROUP_OK; [ -n "$IPX" ] && [ ${#MAC} = 12 ] && [ "$V" = 0x10ee ] && echo CARD_OK; ls -d /tools/Xilinx/Vivado/2024.2 && echo VIVADO_OK;
            grep -H . /sys/kernel/mm/hugepages/hugepages-1048576kB/{nr,free}_hugepages; grep MemFree /proc/meminfo; who; echo "host ip: $(hostname -I)"' | tee "$OUT/check_$h.log"
        ont $h 'sudo -n -l' > "$OUT/sudo_$h.log"
        for w in GROUP_OK CARD_OK VIVADO_OK; do grep -q "^$w" "$OUT/check_$h.log" || { echo "CHECK FAILED $h: no $w"; bad=1; }; done
        grep -q "^kernel $(modinfo -F vermagic $STAGE/loom_coyote.ko | cut -d' ' -f1)$" "$OUT/check_$h.log" || { echo "CHECK FAILED $h: driver is built for another kernel"; bad=1; }
        for w in insmod rmmod nr_hugepages pci_hot_plug; do grep -q "$w" "$OUT/sudo_$h.log" || { echo "CHECK FAILED $h: sudo does not allow $w"; bad=1; }; done
    done
    say "TCP $B -> $A (the tools exchange their QPs over it)"
    on $A "timeout 12 python3 -c \"import socket; s=socket.socket(); s.setsockopt(1,2,1); s.bind(('',$PORT)); s.listen(); s.settimeout(10); s.accept()\"; echo" > /dev/null & local lp=$!
    sleep 4; on $B "timeout 5 bash -c '</dev/tcp/$A/$PORT' && echo TCP_OK" | tee "$OUT/tcp.log"; wait $lp
    grep -q TCP_OK "$OUT/tcp.log" || { echo "CHECK FAILED: no TCP from $B to $A"; bad=1; }
    return $bad
}

# Our own hw_server, connected to until it answers, before hdev uses it: on hacc-gpu-u55c-01 the first connect to a fresh one failed ("Cannot support
# out-of-date hw_server", though it is the same version), the second worked (2026-12-17); hdev tries once and still returns 0. Needs settings64.sh; ends with HW_READY
HW='setsid nohup hw_server -s tcp::3121 > /dev/null 2>&1 < /dev/null & sleep 4; echo "open_hw_manager; foreach i {1 2 3 4} { if {![catch {connect_hw_server -url localhost:3121 -allow_non_jtag}]} { puts \"HW_READY try \$i targets [llength [get_hw_targets -quiet]]\"; break }; after 6000 }" > /tmp/hunnibhavi_hw.tcl; timeout 100 vivado -mode batch -nolog -nojournal -source /tmp/hunnibhavi_hw.tcl 2>&1 | grep -E "^HW_READY"; rm -f /tmp/hunnibhavi_hw.tcl;'
HWEND='pkill -u $(id -u) -x hw_server;'
up_one() {
    local h=$1
    on $h "mkdir -p $W && chmod 700 $W" > /dev/null
    local st=$STAGE; [ "${STAGE2%%=*}" = $h ] && st=${STAGE2#*=}      # STAGE2="<server>=<stage dir>": another stage (image) on one of the two
    timeout 120 scp -q -o BatchMode=yes "$st"/* $h:$W/ 2> /dev/null || { echo "UP FAILED $h: copy"; return 1; }
    T=440 ont $h "$(card $h)"' export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; cd '$W'
        cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > pages_before
        '"$HW"'
        timeout 280 hdev program bitstream -d $IDX -p '$W'/cyt_top.bit --hotplug 1 --remote 0 > program.log 2>&1; echo "hdev rc $?"; grep -E "ERROR|End of startup" program.log
        '"$HWEND"'
        [ "$(cat $D/device)" = 0x913f ] || { echo "card not back as 913f: $(cat $D/device)"; exit 1; }
        sudo -n /sbin/insmod '$W'/loom_coyote.ko ip_addr=0x$IPX mac_addr=$MAC; echo "insmod rc $?"; sleep 3
        echo '$PAGES' | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null
        echo "1 GiB pages: $(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages)"
        echo "$(head -1 /sys/kernel/loom_sysfs_0/cyt_attr_ip), x$(cat $D/current_link_width), BAR4 $(sed -n 5p $D/resource)"
        [ -w /dev/loom_fpga_0_v0 ] && [ "$(cat $D/current_link_width)" = 16 ] && [ "$(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages)" -ge 8 ] && echo UP_OK' > "$OUT/up_$h.log"
    sed "s/^/   $h: /" "$OUT/up_$h.log"; grep -q '^UP_OK' "$OUT/up_$h.log"
}
up() { local a b; up_one $A & a=$!; up_one $B & b=$!; wait $a; a=$?; wait $b; b=$?; [ $a = 0 ] && [ $b = 0 ] || { echo "UP FAILED"; return 1; }; }

stats() { for h in $A $B; do echo "   $h: $(on $h 'grep -E "^(ROCE|PSN|Retrans|STRM)" /sys/kernel/loom_sysfs_0/cyt_attr_nstats | tr "\n" " "')"; done; }
RUN="cd $W && export LD_LIBRARY_PATH=$W && taskset -c \$(cat /sys/bus/pci/drivers/loom_coyote/0000:*/local_cpulist) stdbuf -oL timeout"
pair() {   # pair <name> <pass text> <server command (on A)> <client command (on B), @ = A's name>
    local n=$1 ok=$2 s=$3 c=$4 sp; PORT=$((PORT + 4))
    in_time 900 || { echo "TEST STOPPED: less than 15 min left"; return 1; }
    T=200 on $A "$RUN 180 $s --port $PORT" > "$OUT/$n.server.log" & sp=$!
    sleep 4; T=190 on $B "$RUN 170 ${c//@/$AIP} --port $PORT" > "$OUT/$n.client.log"; wait $sp
    if grep -q "$ok" "$OUT/$n.client.log"; then say "$n: PASS"; else say "$n: FAILED"; tail -n 8 "$OUT/$n.server.log"; tail -n 8 "$OUT/$n.client.log"; stats; return 1; fi
}
tests() {
    AIP=$(getent ahostsv4 $A.inf.ethz.ch | awk 'NR==1 {print $1}')
    [ -n "$AIP" ] || AIP=$(sed -nE 's/^host ip: ([0-9.]+).*/\1/p' "$OUT/check_$A.log"); echo "server $A = $AIP"; stats
    for h in $A $B; do
        T=140 on $h "$RUN 120 ./uwin_probe 1048576 256" > "$OUT/3_uwin_probe_$h.log"
        say "3_uwin_probe $h: $(grep -E 'bulk|PASS|FAIL' "$OUT/3_uwin_probe_$h.log" | tr '\n' ' ' | cut -c1-200)"
        grep -q PASS "$OUT/3_uwin_probe_$h.log" || { echo "TEST FAILED: uwin_probe on $h"; tail -n 5 "$OUT/3_uwin_probe_$h.log"; return 1; }
    done
    for sz in 0 64 4096; do
        pair L_pingpong_$sz 'UWIN PINGPONG PASS' "./uwin_pingpong --server --size $sz --rounds 4100" "./uwin_pingpong --client @ --size $sz --rounds 4100" || return 1
        echo "   $(grep -E '^one-way' "$OUT/L_pingpong_$sz.client.log" | cut -c1-160)"
    done
    pair B_bytes 'LOOM BYTES PASS' "./loom_bytes --mem" "./loom_bytes --probe @" || return 1
    pair W_bigwin 'LOOM BIGWIN PASS' "./loom_bigwin --mem" "./loom_bigwin --probe @" || return 1
    echo "   $(grep -E '^bigwin:' "$OUT/W_bigwin.client.log" | cut -c1-200)"
    pair G_get_bench 'GET BENCH PASS' "./get_bench --server --window 128" "./get_bench --client @ --window 128" || return 1
    grep -E '8 B load|16384 B:|threads:' "$OUT/G_get_bench.client.log" | cut -c1-160; stats
    echo "TEST PASS"
}

# owner 2026-12-15: whatever exists only on HACC is copied to clara and checked before anything is removed there
pull() {   # everything in $W that is not a stage file of the same content, and the kernel log since our driver loaded
    local h=$1 d=$OUT/from_hacc/$1 f sum; mkdir -p "$d"
    on $h "[ -d $W ] && cd $W && find . -type f ! -path './.Xil/*' -exec md5sum {} + ; echo LISTED" > "$d/files.md5"
    grep -q '^LISTED' "$d/files.md5" || { echo "PULL FAILED $h: no file list"; return 1; }
    ont $h 'sudo -n /usr/bin/dmesg | sed -n "/Loading Coyote/,\$p"' | gzip > "$d/dmesg.txt.gz"
    while read -r sum f; do
        [ "$sum" = LISTED ] && continue; f=${f#./}
        [ -f "$STAGE/$f" ] && [ "$(md5sum < "$STAGE/$f" | cut -d' ' -f1)" = "$sum" ] && continue
        mkdir -p "$d/$(dirname "$f")"; scp -q -o BatchMode=yes "$h:$W/$f" "$d/$f" 2> /dev/null < /dev/null
        [ "$(md5sum < "$d/$f" | cut -d' ' -f1)" = "$sum" ] || { echo "PULL FAILED $h: $f"; return 1; }
        echo "   $h: pulled $f"
    done < "$d/files.md5"
}

down_one() {
    local h=$1 keep=0
    pull $h || keep=1     # the card is still put back; the files stay on the server
    T=440 ont $h "$(card $h)"' export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh
        lsmod | grep -q "^loom_coyote " && { sudo -n /sbin/rmmod loom_coyote; echo "rmmod rc $?"; }
        if [ "$(cat $D/device)" != 0x505c ]; then '"$HW"' timeout 280 hdev program revert -d $IDX --remote 0 > /tmp/hunnibhavi_revert.log 2>&1; echo "revert rc $?"; grep -E "ERROR|End of startup" /tmp/hunnibhavi_revert.log; '"$HWEND"' sleep 5; fi
        [ -f '$W'/pages_before ] && cat '$W'/pages_before | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null
        echo "card $(cat $D/device) driver $(basename $(readlink -f $D/driver)), 1 GiB pages $(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages)"
        [ "$(cat $D/device)" = 0x505c ] && ! lsmod | grep -q "^loom_coyote " && { [ '$keep' = 1 ] && echo "files KEPT in '$W' (pull failed)" || rm -rf '$W' /tmp/hunnibhavi_revert.log; echo DOWN_OK; }' > "$OUT/down_$h.log"
    sed "s/^/   $h: /" "$OUT/down_$h.log"; grep -q '^DOWN_OK' "$OUT/down_$h.log"
}
down() { local a b; down_one $A & a=$!; down_one $B & b=$!; wait $a; a=$?; wait $b; b=$?; [ $a = 0 ] && [ $b = 0 ] || { echo "DOWN FAILED: a card is NOT back on its default shell"; return 1; }; }

guard() { in_time 900 || { echo "$1 NOT STARTED: less than 15 min to END $END"; return 1; }; }
R=0
case $CMD in
    check) check || R=1 ;;
    up)    guard up && up || R=1 ;;
    test)  guard test && tests || R=1 ;;
    down)  down || R=1 ;;
    all)   if check && guard up; then { up && tests; } || R=1; down || R=1; else R=1; fi ;;
    *)     echo "unknown command $CMD"; R=2 ;;
esac
say "$([ $R = 0 ] && echo "PAIR $CMD DONE" || echo "PAIR $CMD FAILED") ($OUT)"; exit $R
