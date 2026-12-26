#!/usr/bin/env bash
# gpu_pair_run.sh without the small pings after programming and with driver options of its own for each card, DRVOPT_A (a1, GPU 0) and DRVOPT_B (81, GPU 1); made from it by a script, 2026-12-26, for the test of announce_ms; call it with BYTES=0
# GPU <-> GPU over the network inside hacc-gpu-u55c-01: GPU 1 - U55C 81:00.0 - HACC's switch - U55C a1:00.0 - GPU 0.
# One driver per card (2026-12-17, owner's idea; one driver for both crashed on 12-16: its buffer tables do not name the card): loom_coyote.ko slot=0000:a1:00.0
# (/dev/loom_fpga_0_*) and loom_coyoteb.ko slot=0000:81:00.0 (/dev/loom_fpgab_0_*), each with its card's IP and MAC; from hacc-two (driver INST=, Makefile).
#   END=HH:MM bash gpu_pair_run.sh        (tmux; only this server booked; always restores both cards)      WINS="16 32 ..." = one run per ack window, STAGE, OUT
#   DRV= the driver folder (built for the server's kernel: hacc-two-k6.8.0-163; hacc-two-rdma-k6.8.0-163 also exports the command page for GPU-initiated RDMA)
#   Since 2026-12-23: PACK on (PACK=0 leaves it off), libloom_rccl.so with its defaults (uncached window, no flusher), RCCL and PyTorch as they are. The way before (patched RCCL,
#   cached window, flusher): RCCL_ENV="$OLDWAY" and fenced_rccl
set -uo pipefail
G=hacc-gpu-u55c-01; END=${END:?END=HH:MM}; GST=${GST:-/scratch/harshanavkis/loom-proj/hacc-gpu-stage}; ST=${STAGE:-/scratch/harshanavkis/loom-proj/hacc-stage-fastwr1}; DRV=${DRV:-/scratch/harshanavkis/loom-proj/hacc-two-k6.8.0-163}; W=/tmp/hunnibhavi_loom
OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_gpu_pair}; mkdir -p "$OUT"; say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
clean() { tr -d '\r' | sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' | grep -vE '^\||^\+-|Ubuntu 22.04 \(x86_64\)|^Connection to .* closed|^$'; }
# LOOM_LAND_CTL=keep: Loom's programs would set LAND_CTL to 12 where it is 0; here only this script and the .cmds files set it
on()  { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 $G "export LOOM_LAND_CTL=keep; $1" 2>&1 | clean; }
ont() { timeout --foreground "${T:-60}" ssh -tt -o BatchMode=yes -o ConnectTimeout=20 $G "$1" 2>&1 < /dev/null | clean; }
# our own programming server, connected to until it answers (loom_pair.sh, HW)
HW='setsid nohup hw_server -s tcp::3121 > /dev/null 2>&1 < /dev/null & sleep 4; echo "open_hw_manager; foreach i {1 2 3 4} { if {![catch {connect_hw_server -url localhost:3121 -allow_non_jtag}]} { puts \"HW_READY try \$i\"; break }; after 6000 }" > /tmp/hunnibhavi_hw.tcl; timeout 100 vivado -mode batch -nolog -nojournal -source /tmp/hunnibhavi_hw.tcl 2>&1 | grep -E "^HW_READY"; rm -f /tmp/hunnibhavi_hw.tcl;'
HWEND='pkill -u $(id -u) -x hw_server;'
left=$(( $(TZ=Europe/Zurich date -d "$END" +%s) - $(date +%s) )); [ $left -gt 780 ] || { echo "PAIR RUN NOT STARTED: $left s to $END"; exit 1; }
[ "$(on 'cat /sys/bus/pci/devices/0000:{a1,81}:00.0/{vendor,device} | sort -u | tr -d "\n"; lsmod | grep -c ^loom_coyote')" = "0x10ee0x505c0" ] || { echo "PAIR RUN NOT STARTED: the cards are not both on their default shell"; on 'for b in a1 81; do echo "$b $(cat /sys/bus/pci/devices/0000:$b:00.0/{vendor,device} | tr "\n" " ")"; done'; exit 1; }
down() {
    say "down"; for f in program_1.log program_2.log; do scp -q -o BatchMode=yes $G:$W/$f "$OUT/" 2> /dev/null; done; ont 'sudo -n dmesg | sed -n "/Loading Coyote/,\$p"' | gzip > "$OUT/dmesg.txt.gz"
    T=500 ont 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; for m in loom_coyoteb loom_coyote; do lsmod | grep -q "^$m " && { sudo -n /sbin/rmmod $m; echo "rmmod $m rc $?"; }; done; '"$HW"'
        for d in 1 2; do b=$([ $d = 1 ] && echo a1 || echo 81); [ "$(cat /sys/bus/pci/devices/0000:$b:00.0/device)" = 0x505c ] || { timeout 200 hdev program revert -d $d --remote 0 > /tmp/hunnibhavi_revert.log 2>&1; echo "revert $d rc $?"; sleep 4; }; done; '"$HWEND"'
        echo 0 | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null; rm -rf '$W' /tmp/hunnibhavi_revert.log ~/.Xilinx ~/.Xil
        for b in a1 81; do echo "$b: $(cat /sys/bus/pci/devices/0000:$b:00.0/device) $(basename $(readlink /sys/bus/pci/devices/0000:$b:00.0/driver))"; done; echo "modules $(lsmod | grep -c ^loom_coyote)"; echo "Oops/BUG $(sudo -n dmesg | grep -cE "Oops|BUG:|kernel BUG")"' | tee "$OUT/down.log"
    [ "$(grep -c '0x505c xclmgmt' "$OUT/down.log")" = 2 ] && grep -q 'modules 0' "$OUT/down.log" && echo "SERVER RESTORED" || echo "SERVER NOT RESTORED"; say "PAIR RUN END ($OUT)"; }
trap down EXIT
on "mkdir -p $W && chmod 700 $W" > /dev/null; scp -q -o BatchMode=yes $ST/{cyt_top.bit,uwin_pingpong} $DRV/*.ko $GST/{loom_bytes_v,uwin_pingpong_v,gpu_pp,gpu_sdma,gpu_sdma_peer,gpu_net_peer,csrs,libcoyote.so} $G:$W/ 2> /dev/null || { echo "PAIR RUN FAILED: copy"; exit 1; }
say "program both cards"
T=500 ont 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; cd '$W'; '"$HW"' for d in 1 2; do timeout 200 hdev program bitstream -d $d -p '$W'/cyt_top.bit --hotplug 1 --remote 0 > program_$d.log 2>&1; echo "program $d rc $?"; done; '"$HWEND"'
    for b in a1 81; do D=/sys/bus/pci/devices/0000:$b:00.0; echo "$b: $(cat $D/device) x$(cat $D/current_link_width) BAR4 $(sed -n 5p $D/resource)"; [ "$(cat $D/vendor)$(cat $D/device)" = 0x10ee0x913f ] && read -r _ e _ < <(sed -n 5p $D/resource) && [ $((e)) -gt 0 ] || { echo CARD_BAD; exit 1; }; done
    sudo -n /sbin/insmod '$W'/loom_coyote.ko slot=0000:a1:00.0 ip_addr=0x0AFD4A70 mac_addr=000A350F5D60 '"${DRVOPT:-} ${DRVOPT_A:-}"'; echo "insmod a rc $?"; sudo -n /sbin/insmod '$W'/loom_coyoteb.ko slot=0000:81:00.0 ip_addr=0x0AFD4A72 mac_addr=000A350F5218 '"${DRVOPT:-} ${DRVOPT_B:-}"'; echo "insmod b rc $?"; sleep 3
    H=/sys/kernel/mm/hugepages/hugepages-1048576kB; echo $(( $(cat $H/nr_hugepages) - $(cat $H/free_hugepages) + 16 )) | sudo -n /usr/bin/tee $H/nr_hugepages > /dev/null; echo "1 GiB pages: $(cat $H/free_hugepages) free of $(cat $H/nr_hugepages)"
    for b in a1 81; do echo "$b: driver $(basename $(readlink /sys/bus/pci/devices/0000:$b:00.0/driver))"; done; for s in loom_sysfs_0 loom_sysfsb_0; do echo "$s $(head -1 /sys/kernel/$s/cyt_attr_ip)"; done; ls /dev/loom_fpga*_v0; echo UP_DONE' | tee "$OUT/up.log"
grep -q UP_DONE "$OUT/up.log" && grep -q 'a1: driver loom_coyote$' "$OUT/up.log" && grep -q '81: driver loom_coyoteb$' "$OUT/up.log" || { echo "PAIR RUN FAILED: up"; exit 1; }
say "NO small pings (gpu_pair_ann.sh)"; [ 0 = 1 ] && on 'for k in 1 2; do for i in 112 114; do ping -c 5 -i 0.2 -W 1 -s 56 10.253.74.$i | grep packets; done; done'
st() { on 'for i in loom_sysfs_0 loom_sysfsb_0; do echo "   $i: $(tr -s " " < /sys/kernel/$i/cyt_attr_nstats | grep -E "^(ROCE|PSN|Retr|STRM)" | tr "\n" " ")"; done; echo "   Oops/BUG $(sudo -n dmesg 2>/dev/null | grep -cE "Oops|BUG:|kernel BUG")"'; }
L="cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout"; PORT=${PORT:-19400}
# A CPU load from a window whose link is dead never gets its answer and can take the whole host down (hacc-gpu-u55c-01, 2026-12-17 10:38): no loads before
# a CPU ping-pong (stores only) between the two cards has passed. uwin_pingpong takes its card from LOOM_DEV like loom_bytes
warm=0; [ "${BYTES:-0}" -gt 0 ] && for k in 1 2 3 4; do PORT=$((PORT + 10)); T=40 on "cd $W && LOOM_DEV=loom_fpga LD_LIBRARY_PATH=$W timeout 30 ./uwin_pingpong_v --server --port $PORT --size 64 --rounds 2100" > "$OUT/prime_$k.server.log" & sp=$!
    sleep 4; T=40 on "cd $W && LOOM_DEV=loom_fpgab LD_LIBRARY_PATH=$W timeout 25 ./uwin_pingpong_v --client 127.0.0.1 --port $PORT --size 64 --rounds 2100" > "$OUT/prime_$k.client.log"; wait $sp; grep -q 'UWIN PINGPONG PASS' "$OUT/prime_$k.client.log" && { warm=1; break; }; on 'for i in 112 114; do ping -c 5 -i 0.2 -W 1 -s 56 10.253.74.$i | grep packets; done'; done
[ "${BYTES:-0}" -gt 0 ] && { [ $warm = 1 ] && echo "link checked" || { echo "LINK DEAD: no loads, byte test skipped"; BYTES=0; }; }
# PACK (CSR 248: many small runs of lines in one packet), read back: an image without it reads 0. Only behind a passed link check, so never on the RDMA image (BYTES=0), which has no Loom registers
pack() { local d r; for d in loom_fpga loom_fpgab; do on "cd $W && LOOM_DEV=$d LD_LIBRARY_PATH=$W timeout 10 ./csrs 248=$1" > /dev/null; done
    r=$(for d in loom_fpga loom_fpgab; do on "cd $W && LOOM_DEV=$d LD_LIBRARY_PATH=$W timeout 10 ./csrs 248" | awk '$1 == 248 {print $NF}'; done | tr '\n' ' '); [ "$r" = "$1 $1 " ] && echo "PACK $1 on both cards" || { echo "PACK NOT SET: read back '$r'"; return 1; }; }
[ $warm = 1 ] && pack "${PACK:-1}"
# LAND_CTL (CSR 256): 12 = no counter writes into host memory for received and sent packets, the default since 2026-12-24 (LAND=<n> sets another value, LAND=0 = as before); an image without it reads 0
[ $warm = 1 ] && { for d in loom_fpga loom_fpgab; do on "cd $W && LOOM_DEV=$d LD_LIBRARY_PATH=$W timeout 10 ./csrs 256=${LAND:-12}" > /dev/null; done
    echo "LAND_CTL on the cards: $(for d in loom_fpga loom_fpgab; do on "cd $W && LOOM_DEV=$d LD_LIBRARY_PATH=$W timeout 10 ./csrs 256" | awk '$1 == 256 {print $NF}'; done | tr '\n' ' ')(wanted ${LAND:-12}; 0 = this image has none)"; }
# BYTES=n: n times the byte test (loom_bytes, CPU stores and loads) in each direction between the two cards: the --mem side's card answers the loads
for k in $(seq ${BYTES:-0}); do for pr in "loom_fpga loom_fpgab" "loom_fpgab loom_fpga"; do set -- $pr; PORT=$((PORT + 10))
    T=50 on "cd $W && LOOM_DEV=$1 LD_LIBRARY_PATH=$W timeout 40 ./loom_bytes_v --mem --port $PORT" > "$OUT/bytes_$1_$k.server.log" & sp=$!; sleep 3; T=45 on "cd $W && LOOM_DEV=$2 LD_LIBRARY_PATH=$W timeout 35 ./loom_bytes_v --probe 127.0.0.1 --port $PORT --rounds ${ROUNDS:-0}" > "$OUT/bytes_$1_$k.client.log"; wait $sp
    echo "answering card $1 run $k: $(grep -E ' B: [0-9]+ of' "$OUT/bytes_$1_$k.client.log" | tr -s ' ' | tr '\n' ';') $(grep -E 'U1 STORES|LOOM BYTES|^random loads|^long reads' "$OUT/bytes_$1_$k.client.log" | cut -c1-60 | tr '\n' ' ')"; done; done
# DIAG=n: n times what limits a GPU's reads, for each GPU and card (no network). READS=n: n times GPU 0 reads through its card, the switch and the other card: the
# host's memory, then GPU 1's; and GPU 1 reads GPU 0's. The answering card needs an image that reads right (the default one, w38hdr1g2, does)
for k in $(seq ${DIAG:-0}); do for dv in loom_fpga loom_fpgab; do for g in 0 1; do say "diag GPU $g, $dv, run $k"; T=100 on "cd $W && LOOM_DEV=$dv GPU=$g LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 90 ./gpu_sdma diag; echo rc \$?" > "$OUT/diag_${dv}_gpu${g}_$k.log"
    grep -E '^(ok   diag|FAIL|GPU SDMA FAIL|rc [1-9])' "$OUT/diag_${dv}_gpu${g}_$k.log" | cut -c1-230; done; done; st; done
for k in $(seq ${READS:-0}); do for t in "host loom_fpga 0 loom_fpgab 1 gpu_net_peer read" "gpu loom_fpga 0 loom_fpgab 1 gpu_sdma_peer readgpu" "gpu loom_fpgab 1 loom_fpga 0 gpu_sdma_peer readgpu"; do set -- $t; PORT=$((PORT + 10))
    say "GPU $3 ($2) reads $([ $1 = host ] && echo "host memory" || echo "GPU $5's memory") behind $4, run $k"; T=165 on "cd $W && LOOM_DEV=$4 GPU=$5 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 155 ./$6 $PORT; echo rc \$?" > "$OUT/read_$1_peer_by$3_$k.log" & sp=$!; sleep 5
    T=150 on "cd $W && LOOM_DEV=$2 GPU=$3 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 140 ./gpu_sdma $7 127.0.0.1 $PORT; echo rc \$?" > "$OUT/read_$1_by$3_$k.log"; wait $sp
    grep -E '^(ok   read|     --|FAIL|GPU SDMA|rc [1-9])' "$OUT/read_$1_by$3_$k.log" | cut -c1-200; grep -E '^FAIL|TIMEOUT|^rc [1-9]' "$OUT/read_$1_peer_by$3_$k.log"; st; done; done
# SDMA=n: n times gpu_sdma pair in each direction: one GPU starts its copy engine itself, the data lands in the other GPU's memory
for k in $(seq ${SDMA:-0}); do for pr in "loom_fpga 0 loom_fpgab 1" "loom_fpgab 1 loom_fpga 0"; do set -- $pr; PORT=$((PORT + 10)); say "GPU $2 ($1) -> network -> GPU $4 ($3) by the copy engine, started by GPU $2, run $k"
    T=165 on "cd $W && LOOM_DEV=$3 GPU=$4 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 155 ./gpu_sdma_peer $PORT; echo rc \$?" > "$OUT/sdma_peer_gpu$4_$k.log" & sp=$!; sleep 5
    T=150 on "cd $W && LOOM_DEV=$1 GPU=$2 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 140 ./gpu_sdma pair 127.0.0.1 $PORT; echo rc \$?" > "$OUT/sdma_from_gpu$2_$k.log"; wait $sp
    grep -E '^(ok  .*(pair|net)|FAIL|GPU SDMA|rc [1-9])' "$OUT/sdma_from_gpu$2_$k.log" | cut -c1-215; grep -E '^FAIL|TIMEOUT|PEER DONE|^rc [1-9]' "$OUT/sdma_peer_gpu$4_$k.log"; st; done; done
# MANY=n: n times many threads of GPU 0 share one copy queue, into and from GPU 1's memory (gpu_sdma manygpu)
for k in $(seq ${MANY:-0}); do PORT=$((PORT + 10)); say "many threads of GPU 0 <-> GPU 1's memory, run $k"
    T=165 on "cd $W && LOOM_DEV=loom_fpgab GPU=1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 155 ./gpu_sdma_peer $PORT; echo rc \$?" > "$OUT/many_peer_$k.log" & sp=$!; sleep 5
    T=150 on "cd $W && LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 140 ./gpu_sdma manygpu 127.0.0.1 $PORT; echo rc \$?" > "$OUT/many_$k.log"; wait $sp
    grep -E '^(ok   many|FAIL|GPU SDMA|rc [1-9])' "$OUT/many_$k.log" | cut -c1-260; grep -E '^FAIL|TIMEOUT|^rc [1-9]' "$OUT/many_peer_$k.log"; st; done
# XCHG=n: n times both GPUs write into each other's memory at the same time (gpu_sdma xchg)
for k in $(seq ${XCHG:-0}); do PORT=$((PORT + 10)); say "GPU 0 <-> GPU 1, both ways at once, run $k"
    T=125 on "cd $W && LOOM_DEV=loom_fpgab GPU=1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 115 ./gpu_sdma xchg server $PORT; echo rc \$?" > "$OUT/xchg_gpu1_$k.log" & sp=$!; sleep 5
    T=110 on "cd $W && LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 100 ./gpu_sdma xchg 127.0.0.1 $PORT; echo rc \$?" > "$OUT/xchg_gpu0_$k.log"; wait $sp
    for g in 0 1; do grep -E '^(ok   xchg|FAIL|GPU SDMA|rc [1-9])' "$OUT/xchg_gpu${g}_$k.log" | cut -c1-200 | sed "s/^/GPU $g: /"; done; st; done
# RCCL=n: unchanged RCCL between the two GPUs, n times each: "as_is" = its own shared memory path (the direct link between the GPUs), "loom" = the same path, but libloom_rccl.so
# makes the other GPU's memory Loom's window, "net" = today's way to a remote GPU (RCCL's network path, the server's network card). First gpu_flags: does a plain flag store get out?
# RCCL_MAX = largest size, RCCL_ENV = more settings, RCCL_WHAT = which of the three. A Loom run passes only if the window was mapped uncached (or RCCL_ENV asks for the cached one)
OLDWAY="LOOM_RCCL_MAP=cached LOOM_RCCL_FLUSH=barrier"; fenced_rccl() { scp -q -o BatchMode=yes $GST/fence/librccl.so.1 $G:$W/; }      # the patched RCCL (rccl_gfx9_fence.patch): needed with the cached window only
uncached() { [[ "${RCCL_ENV:-}" == *LOOM_RCCL_MAP=cached* ]] || [ "$(grep -l 'window mapped with MTYPE_UC' "$@" 2> /dev/null | wc -l)" = $# ] || { echo "   the window was NOT mapped uncached"; return 1; }; }
RENV="HSA_FORCE_FINE_GRAIN_PCIE=1 NCCL_SOCKET_IFNAME=lo NCCL_SHM_DISABLE=1 NCCL_P2P_READ_ENABLE=0 NCCL_MAX_NCHANNELS=1 NCCL_MAX_P2P_NCHANNELS=1 NCCL_BUFFSIZE=1048576 NCCL_PROTO=^LL128 NCCL_DEBUG=INFO NCCL_DEBUG_SUBSYS=INIT,P2P,NET"
rccl() { # rccl <name> <largest size> <settings> <settings of rank 0> <settings of rank 1>
    PORT=$((PORT + 10)); say "RCCL $1, up to $2 B"; local r v
    T=190 on "cd $W && timeout 180 env $RENV $3 ${4:-} LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib ./rccl_check 0 127.0.0.1 $PORT $2; echo rc \$?" > "$OUT/rccl_$1.rank0.log" & local sp=$!; sleep 1
    T=190 on "cd $W && timeout 180 env $RENV $3 ${5:-} LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib ./rccl_check 1 127.0.0.1 $PORT $2; echo rc \$?" > "$OUT/rccl_$1.rank1.log"; wait $sp
    for r in 0 1; do v=$(grep -oE 'via (P2P|SHM|NET)[^ ]*' "$OUT/rccl_$1.rank$r.log" | sort | uniq -c | tr -s ' ' | tr '\n' ';'); echo "   rank $r: paths RCCL took:$v $(grep -E '^RCCL CHECK' "$OUT/rccl_$1.rank$r.log")"; grep -E '^(FAIL|LOOM-RCCL|ok   through|rc [1-9])' "$OUT/rccl_$1.rank$r.log" | cut -c1-210 | head -14 | sed 's/^/      /'; done; st
    ont 'sudo -n dmesg | tail -n 60' | grep -iE 'amdgpu.*(fault|reset|hang|timeout|error)|kernel BUG|Oops' | tail -n 4; grep -q 'PASS' "$OUT/rccl_$1.rank0.log" && grep -q 'RCCL CHECK PASS' "$OUT/rccl_$1.rank1.log"
}
loom_rccl() { rccl "$1" "$2" "LD_PRELOAD=$W/libloom_rccl.so LOOM_RCCL_PORT=$((PORT + 5000)) NCCL_IB_DISABLE=1 ${RCCL_ENV:-}" "LOOM_DEV=loom_fpga LOOM_RCCL_PEER=server" "LOOM_DEV=loom_fpgab LOOM_RCCL_PEER=127.0.0.1" &&
    ! grep -hE 'via (SHM|NET)|via P2P/(direct|CUMEM|indirect)' "$OUT/rccl_$1".rank?.log | head -2 | grep . && [ "$(grep -lE '^ok   through Loom' "$OUT/rccl_$1".rank?.log | wc -l)" = 2 ] && uncached "$OUT/rccl_$1".rank?.log && echo "RCCL OVER LOOM PASS ($1)" || { echo "RCCL OVER LOOM FAIL ($1)"; return 1; }; }
if [ "${RCCL:-0}" -gt 0 ]; then scp -q -o BatchMode=yes $GST/{gpu_flags,rccl_check,libloom_rccl.so} $G:$W/ 2> /dev/null || echo "copy failed"
    for x in "0 loom_fpga" "1 loom_fpgab"; do set -- $x; say "plain flag stores of GPU $1 into $2"; T=60 on "cd $W && LOOM_DEV=$2 GPU=$1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 50 ./gpu_flags" > "$OUT/flags_gpu$1.log"; grep -E '^(ok   flag|info|FAIL|GPU FLAGS)' "$OUT/flags_gpu$1.log"; done; fi
for k in $(seq ${RCCL:-0}); do for w in ${RCCL_WHAT:-as_is loom net}; do case $w in
    as_is) rccl as_is_$k ${RCCL_MAX:-67108864} NCCL_IB_DISABLE=1 ;;
    loom)  [ $k -gt 1 ] || loom_rccl loom_small 4096 && loom_rccl loom_$k ${RCCL_MAX:-67108864} ;;
    net)   rccl net_$k ${RCCL_MAX:-67108864} "NCCL_P2P_DISABLE=1 NCCL_IB_HCA=mlx5_0 NCCL_IB_GID_INDEX=3" ;; esac; done; done
# TORCH=n: unchanged PyTorch trains a small model on both GPUs (rccl/torch_check.py). It comes from /pub/scratch (hacc/torch/install.sh) with its own RCCL 2.21.5 and its own HIP. First the
# references: "both" (one GPU works out both halves, no RCCL at all) and "as_is" twice (RCCL's direct link between the GPUs), then n times "loom". Every run's records must be identical to "both"
TD=/pub/scratch/hunnibhavi/loom-torch; TL=$TD/venv/lib/python3.10/site-packages/torch/lib; TS=${TORCH_STEPS:-200}
torch_ready() { # the program, and PyTorch's own HIP and HSA runtime under the names the add-on asks for: with HACC's ROCm in the path the process would hold two HIPs (torch/check_binding.sh)
    scp -q -o BatchMode=yes /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/gpu/rccl/torch_check.py $GST/{libloom_rccl.so,gpu_allreduce} $G:$W/ 2> /dev/null || { echo "copy failed"; return 1; }
    say "PyTorch from shared scratch"; T=300 on "mkdir -p $W/one; ln -sfn $TL/libamdhip64.so $W/one/libamdhip64.so.6; ln -sfn $TL/libhsa-runtime64.so $W/one/libhsa-runtime64.so.1
        ln -sfn $TL/librocm_smi64.so $W/one/librocm_smi64.so.7; ln -sfn $TL/librocprofiler-register.so $W/one/librocprofiler-register.so.0; ln -sfn $W/libcoyote.so $W/one/libcoyote.so
        $TD/venv/bin/python -c 'import torch; print(\"PyTorch\", torch.__version__, \"sees\", torch.cuda.device_count(), \"GPUs, RCCL\", torch.cuda.nccl.version())'" | tee "$OUT/torch_ready.log"; grep -q 'sees 2 GPUs' "$OUT/torch_ready.log"; }
torch_same() { # torch_same <name>: are its records the same, bit for bit, as those of "both"?
    local r a b bad=0; for r in 0 1; do a="$OUT/rec_both.rank$r"; b="$OUT/rec_$1.rank$r"; if [ -s "$a" ] && [ "$(wc -l < "$a")" = $((TS + 1)) ] && cmp -s "$a" "$b"; then echo "   rank $r: identical to the reference in all $TS steps"; else bad=1
        echo "   rank $r: NOT IDENTICAL; first different line (step, loss, gradients, weights), reference | this run: $(paste -d'|' "$a" "$b" 2> /dev/null | awk -F'|' '$1 != $2 { print; exit }')"; fi; done; return $bad; }
torch_pair() { # torch_pair <name> <settings> <settings of rank 0> <settings of rank 1>
    PORT=$((PORT + 10)); say "PyTorch $1, two GPUs, $TS steps"; local r v p=()
    for r in 0 1; do T=250 on "cd $W && timeout 240 env $RENV $2 $([ $r = 0 ] && echo "${3:-}" || echo "${4:-}") $TD/venv/bin/python torch_check.py $r 127.0.0.1 $PORT rec_$1.rank$r $TS 2>&1; echo rc \$?" > "$OUT/torch_$1.rank$r.log" & p+=($!); done; wait "${p[@]}"
    scp -q -o BatchMode=yes "$G:$W/rec_$1.rank*" "$OUT/" 2> /dev/null
    for r in 0 1; do v=$(grep -oE 'via (P2P|SHM|NET)[^ ]*' "$OUT/torch_$1.rank$r.log" | sort | uniq -c | tr -s ' ' | tr '\n' ';'); echo "   rank $r: paths RCCL took:$v"
        grep -E '^(FAIL|LOOM-RCCL|ok  |TORCH CHECK|rc [1-9])|Error|WARN' "$OUT/torch_$1.rank$r.log" | cut -c1-210 | head -14 | sed 's/^/      /'; done
    st; ont 'sudo -n dmesg | tail -n 60' | grep -iE 'amdgpu.*(fault|reset|hang|timeout|error)|kernel BUG|Oops' | tail -n 4
    torch_same "$1" && [ "$(grep -l '^TORCH CHECK DONE' "$OUT/torch_$1".rank?.log | wc -l)" = 2 ]; }
torch_both() { say "PyTorch reference, one GPU, no RCCL, $TS steps"; T=250 on "cd $W && timeout 240 $TD/venv/bin/python torch_check.py both - - rec_both $TS 2>&1; echo rc \$?" > "$OUT/torch_both.log"
    scp -q -o BatchMode=yes "$G:$W/rec_both.rank*" "$OUT/" 2> /dev/null; grep -E '^(ok  |FAIL|TORCH CHECK|rc [1-9])|Error' "$OUT/torch_both.log" | cut -c1-210 | sed 's/^/      /'; }
torch_loom() { torch_pair "$1" "LD_PRELOAD=$W/libloom_rccl.so LD_LIBRARY_PATH=$W:$W/one:$TL LOOM_RCCL_PORT=$((PORT + 5000)) NCCL_IB_DISABLE=1 ${RCCL_ENV:-}" "LOOM_DEV=loom_fpga LOOM_RCCL_PEER=server" "LOOM_DEV=loom_fpgab LOOM_RCCL_PEER=127.0.0.1" &&
    ! grep -hE 'via (SHM|NET)|via P2P/(direct|CUMEM|indirect)' "$OUT/torch_$1".rank?.log | head -2 | grep . && [ "$(grep -lE '^ok   through Loom' "$OUT/torch_$1".rank?.log | wc -l)" = 2 ] && uncached "$OUT/torch_$1".rank?.log && echo "PYTORCH OVER LOOM PASS ($1)" || { echo "PYTORCH OVER LOOM FAIL ($1)"; return 1; }; }
torch_all() { # torch_all <repeats over Loom>
    local k; torch_ready || { echo "PYTORCH NOT READY"; return 1; }; torch_both; for k in 1 2; do torch_pair as_is_$k NCCL_IB_DISABLE=1 || echo "   the reference runs differ among themselves: without Loom too, so the records decide nothing yet"; done
    for k in $(seq "$1"); do torch_loom loom_$k; done; echo "PYTORCH OVER LOOM: $(grep -l '^TORCH CHECK DONE' "$OUT"/torch_loom_*.rank0.log 2> /dev/null | wc -l) of $1 runs finished"; }
[ "${TORCH:-0}" -gt 0 ] && torch_all "$TORCH"
# The DDP hook (2026-12-18): torch_check.py TORCH_HOOK=loom sums every gradient bucket with the add-on's loom_ddp_sum (gpu_allreduce's method: copy engine started by the GPU,
# flag behind the data) instead of RCCL's all-reduce; NOT TESTED with the uncached window, so it keeps the old way: the fenced RCCL over Loom (libloom_rccl.so, pause HOOK_GAP us) does the rest: the whole run goes through Loom, no network card.
# PASS = as torch_loom (records identical to "both", only RCCL's same-server path, at least the gradients' bytes through Loom) + both GPUs' checksums of every sum equal
torch_hook() { RCCL_ENV="$OLDWAY LD_PRELOAD=$W/libloom_rccl.so:$W/librccl.so.1 LOOM_FLUSH_GAP=${HOOK_GAP:-100} TORCH_HOOK=loom ${HOOK_ENV:-}" torch_loom "$1" &&
    [ "$(grep -lE '^ok   every gradient sum' "$OUT/torch_$1".rank?.log | wc -l)" = 2 ] &&
    { grep -h '^LOOM-DDP: bucket' "$OUT/torch_$1.rank0.log" | sed 's/^/      /'; echo "PYTORCH HOOK OVER LOOM PASS ($1)"; } || { echo "PYTORCH HOOK OVER LOOM FAIL ($1)"; return 1; }; }
# ar <name> [env]: gpu_allreduce once (every sum checked by the GPUs; BIG=0: up to 8 MiB), GPU 1 / card 81 server
ar() { local n=$1; shift; PORT=$((PORT + 10)); say "gpu_allreduce $n $*"
    T=200 on "cd $W && env $* LOOM_DEV=loom_fpgab GPU=1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 190 ./gpu_allreduce server $PORT; echo rc \$?" > "$OUT/ar_$n.gpu1.log" & local sp=$!; sleep 4
    T=195 on "cd $W && env $* LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 185 ./gpu_allreduce 127.0.0.1 $PORT; echo rc \$?" > "$OUT/ar_$n.gpu0.log"; wait $sp
    grep -E '^(FAIL|ok   gpu \(any)' "$OUT/ar_$n.gpu0.log" | cut -c1-160 | sed 's/^/      /'; st; grep -q 'GPU ALLREDUCE PASS' "$OUT/ar_$n.gpu0.log" && grep -q 'GPU ALLREDUCE PASS' "$OUT/ar_$n.gpu1.log"; }
# torch_hook_all <hook runs>: 200 steps each, all compared with "both": RCCL over the network card (today's way, the reference for speed), RCCL over Loom (fenced RCCL, pause
# 100 us), RCCL over Loom with the hook doing the gradient sums; the hook <hook runs> times (stops at the first failure: a failed hook run may have frozen the cards)
torch_hook_all() { local k n=0; torch_ready && fenced_rccl || { echo "PYTORCH NOT READY"; return 1; }; ar check || { echo "GPU ALLREDUCE FAILED: no hook runs"; return 1; }
    torch_both; torch_pair net_1 "NCCL_P2P_DISABLE=1 NCCL_IB_HCA=mlx5_0 NCCL_IB_GID_INDEX=3"
    RCCL_ENV="$OLDWAY LD_PRELOAD=$W/libloom_rccl.so:$W/librccl.so.1 LOOM_FLUSH_GAP=100" torch_loom loom100_1
    for k in $(seq "$1"); do [ -f "$OUT/stop" ] && break; torch_hook hook_$k && n=$((n + 1)) || break; done
    echo "PYTORCH HOOK OVER LOOM: $n of $1 runs passed; ms a step (rank 0, rank 1):"; for k in net_1 loom100_1 $(seq -f 'hook_%g' "$1"); do [ -f "$OUT/torch_$k.rank0.log" ] &&
        echo "   $k: $(grep -hE 'it learns' "$OUT/torch_$k".rank?.log | grep -oE 'p50 [0-9.]+ ms' | tr '\n' ' ')"; done; }
[ "${HOOK:-0}" -gt 0 ] && torch_hook_all "$HOOK"
# RDMA=n (2026-12-18): the BASELINE, GPU-initiated RDMA on Coyote's own RDMA. Needs the perf_rdma image (STAGE= its folder with cyt_top.bit and uwin_pingpong),
# DRV=.../hacc-two-rdma (exports the command page) and BYTES=0 WINS= (that image has no Loom window). gpu_rdma probe once, then n times lat and stream;
# GPU 1 / card 81 answers. Loom's counterparts on the Loom image: WINS (gpu_pp, the GPU's stores) and SDMA (gpu_sdma pair, the copy engine)
rdma_run() { # rdma_run <mode> <name>
    PORT=$((PORT + 10)); say "GPU-initiated RDMA: $1 ($2)"
    T=200 on "cd $W && LOOM_DEV=loom_fpgab GPU=1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 190 ./gpu_rdma $1 server $PORT; echo rc \$?" > "$OUT/rdma_$2.gpu1.log" & local sp=$!; sleep 4
    T=195 on "cd $W && LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 185 ./gpu_rdma $1 127.0.0.1 $PORT; echo rc \$?" > "$OUT/rdma_$2.gpu0.log"; wait $sp
    local g; for g in 0 1; do grep -E '^(ok  |FAIL|GPU RDMA|rc [1-9])' "$OUT/rdma_$2.gpu$g.log" | cut -c1-230 | sed "s/^/   GPU $g: /"; done; st
    grep -q 'GPU RDMA .* PASS' "$OUT/rdma_$2.gpu0.log" && grep -q 'GPU RDMA .* PASS' "$OUT/rdma_$2.gpu1.log"; }
if [ "${RDMA:-0}" -gt 0 ]; then scp -q -o BatchMode=yes $GST/gpu_rdma $G:$W/ 2> /dev/null || echo "copy failed"
    rdma_run probe probe && for k in $(seq "$RDMA"); do rdma_run lat lat_$k && rdma_run stream stream_$k && rdma_run moe moe_$k || break; done; fi
# MOE=n (2026-12-18): MoE dispatch + combine over Loom (gpu_moe, the Loom image), n times; the RDMA side is gpu_rdma moe in RDMA=n above
moe_run() { # moe_run <name>
    PORT=$((PORT + 10)); say "MoE over Loom ($1)"
    T=240 on "cd $W && LOOM_DEV=loom_fpgab GPU=1 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 230 ./gpu_moe server $PORT; echo rc \$?" > "$OUT/moe_$1.gpu1.log" & local sp=$!; sleep 4
    T=235 on "cd $W && LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 225 ./gpu_moe 127.0.0.1 $PORT; echo rc \$?" > "$OUT/moe_$1.gpu0.log"; wait $sp
    local g; for g in 0 1; do grep -E '^(ok  |FAIL|GPU MOE|rc [1-9])' "$OUT/moe_$1.gpu$g.log" | cut -c1-230 | sed "s/^/   GPU $g: /"; done; st
    grep -q 'GPU MOE PASS' "$OUT/moe_$1.gpu0.log" && grep -q 'GPU MOE PASS' "$OUT/moe_$1.gpu1.log"; }
if [ "${MOE:-0}" -gt 0 ]; then scp -q -o BatchMode=yes $GST/gpu_moe $G:$W/ 2> /dev/null || echo "copy failed"; for k in $(seq "$MOE"); do moe_run loom_$k || break; done; fi
# STORE=n (2026-12-20, README 3.15): n times gpu_store: GPU 0's own stores through card a1's rdma window -> switch -> card 81 -> host memory, every
# word checked, ingress counters per case (bytes per packet). STORE_ENV = its settings (STORE_MAPS kfd|io|uc, STORE_KINDS, STORE_WAVES, STORE_WIDTHS, STORE_MIB)
store_run() { # store_run <name> [settings]
    PORT=$((PORT + 10)); say "GPU stores through Loom ($1) $2"
    T=300 on "cd $W && env $2 LOOM_DEV=loom_fpgab LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 290 ./gpu_store server $PORT; echo rc \$?" > "$OUT/store_$1.card81.log" & local sp=$!; sleep 4
    T=295 on "cd $W && env $2 LOOM_DEV=loom_fpga GPU=0 LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 285 ./gpu_store 127.0.0.1 $PORT; echo rc \$?" > "$OUT/store_$1.gpu0.log"; wait $sp
    grep -E '^(ok  |no  |info|FAIL|GPU STORE|rc [1-9])' "$OUT/store_$1.gpu0.log" | cut -c1-330; grep -E '^(info MMU|FAIL|GPU STORE|rc [1-9])' "$OUT/store_$1.card81.log" | sed 's/^/   card 81: /'; st
    ont 'sudo -n dmesg | tail -n 60' | grep -iE 'amdgpu.*(fault|reset|hang|timeout|error)|kernel BUG|Oops' | tail -n 4; grep -q 'GPU STORE PASS' "$OUT/store_$1.gpu0.log"; }
if [ "${STORE:-0}" -gt 0 ]; then scp -q -o BatchMode=yes $GST/gpu_store $G:$W/ 2> /dev/null || echo "copy failed"; for k in $(seq "$STORE"); do store_run run_$k "${STORE_ENV:-}" || break; done; fi
n=0; for win in ${WINS-16 16 16}; do n=$((n + 1)); say "GPU 0 (card a1) <-> GPU 1 (card 81), run $n, ack window $win"
    T=95 on "$L 85 env TXWIN=$win ./gpu_pp loom_fpgab:0 1 server $PORT; echo rc \$?" > "$OUT/server_$n.log" & sp=$!; sleep 5; T=90 on "$L 80 env TXWIN=$win ./gpu_pp loom_fpga:0 0 127.0.0.1 $PORT; echo rc \$?" > "$OUT/client_$n.log"; wait $sp
    grep -E '^(ok|FAIL|GPU PP|rc)' "$OUT/client_$n.log"; grep -E '^FAIL|GPU PP|^rc' "$OUT/server_$n.log"; st; PORT=$((PORT + 10)); done
# HOLD=m: keep both cards up until m min before END; every file $OUT/*.cmds that appears is run once (same functions: on, st, say), $OUT/release ends it
if [ "${HOLD:-0}" -gt 0 ]; then say "cards held"; while [ $(( $(TZ=Europe/Zurich date -d "$END" +%s) - $(date +%s) )) -gt $((HOLD * 60)) ] && [ ! -f "$OUT/release" ]; do
    for f in "$OUT"/*.cmds; do [ -f "$f" ] || continue; mv "$f" "$f.run"; say "commands $(basename "$f")"; source "$f.run"; say "commands $(basename "$f") END"; done; sleep 1; done; fi
