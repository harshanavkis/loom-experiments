#!/usr/bin/env bash
# 2026-10-11: AMD PTDMA (amy's CPU DMA engines) as Loom's copy engine with host DRAM as the source: ptdma_bw (flag
# mode, one engine) copies amy's host DRAM into window 1 of amy's U280 user data window, then an 8 B flag into window
# 2; Loom lands both in rose's host memory (uwin_ptdma --server checks every word after each flag). Per size (1, 16,
# 64 MiB; 64 MiB + the flag page fit the 128 MiB uwin): PTDMA, then the same copy with CPU stores (uwin_ptdma --cpu).
#   amy:  uwin_ptdma --client programs the windows like uwin_pingpong, prints uwin offset 0's physical address
#         (U280 BAR4 + 0x0800_0000) and the insmod line; this script checks that address against amy's sysfs on
#         its own, runs the insmod (sudo), then touches /tmp/uwin_ptdma_done so the client tears down.
#   rose: uwin_ptdma --server: export, flags 1..5, check, arrival rate on rose's clock (flag to flag).
#   PTDMA rate = amy's clock, first prep to the flag descriptor's completion (ptdma_bw SUMMARY).
#   Standard images first and last (setup_loom_hosts.sh $U280_LOOM -: V80s not reprogrammed). Owner approved
#   loading ptdma_bw. If a DMA does not finish (STAYING LOADED), the script stops at once and leaves everything as is.
#   bash ~/loom-experiments/e1/run_uwin_ptdma_20261011.sh      (on clara, in tmux) -> e1/<time>_uwin_ptdma/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
# 2026-10-12: U280_IMG (env) = the U280 image under test (default the standard); the standard one is restored at the end
U280_IMG=${U280_IMG:-$U280_LOOM}
SW=$C/examples/loom_switch/sw/build
K=/home/harshanavkis/loom-experiments/ptdma_bw/ptdma_bw.ko
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
ROSE_IP=131.159.102.21; U280=0000:e1:00.0; DONE=/tmp/uwin_ptdma_done; IT=10
SIZES="67108864"; MODES="ptdma"; CHUNKS=${CHUNKS:-"4194304 1048576 65536 7168"}   # CHUNKS (env) to pick chunk sizes
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_uwin_ptdma_chunks_$(basename $(dirname $(dirname $(dirname $U280_IMG)))); mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim ${HOG_MIN:-60} amy rose || exit 1   # 2026-10-15: exclusive hosts (hosthog)
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # setup <name> <u280.bit> [v80.pdi]: that U280 image on both, V80s only reloaded unless a V80 image is given
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $2 ${3:--} amy rose > $OUT/setup_$1.log 2>&1
        [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && break
    done
    grep -E '^SETUP|FAILED|not starting' $OUT/setup_$1.log; [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ]
}

# ---- before touching the cards: binaries, amy's kernel, its PTDMA engines ----
for h in amy rose; do
    rsync -a $SW/uwin_ptdma $h.dos.cit.tum.de:$SW/ && rsync -a $SW/coyote/libcoyote.so $h.dos.cit.tum.de:$SW/coyote/ \
        || { echo "rsync to $h failed"; exit 1; }
done
md5sum $K $SW/uwin_ptdma $SW/coyote/libcoyote.so | tee $OUT/binaries.md5
for h in amy rose; do
    [ "$(on $h "md5sum $SW/uwin_ptdma $SW/coyote/libcoyote.so" | cut -c1-32 | tr '\n' ' ')" = \
      "$(sed -n '2,3p' $OUT/binaries.md5 | cut -c1-32 | tr '\n' ' ')" ] || { echo "binaries on $h differ from clara's"; exit 1; }
done
VM=$(modinfo -F vermagic $K | cut -d' ' -f1); KR=$(on amy "uname -r")
[ "$VM" = "$KR" ] || { echo "ptdma_bw.ko is for $VM, amy runs $KR"; exit 1; }
[ "$(on amy "lsmod | command grep -c '^ptdma_bw '")" = 0 ] || { echo "ptdma_bw is loaded on amy (a stuck run?): rmmod it first"; exit 1; }
ssh -o ConnectTimeout=15 amy.dos.cit.tum.de bash -s > $OUT/amy_ptdma_devices.txt <<'EOF'
for d in /sys/bus/pci/drivers/ptdma/0000:*; do [ -e "$d" ] && echo "$(basename $d) node $(cat $d/numa_node)"; done
EOF
NDEV=$(grep -c ' node 1$' $OUT/amy_ptdma_devices.txt)
echo "amy: kernel $KR, ptdma engines on node 1: $NDEV ($(grep -c . $OUT/amy_ptdma_devices.txt) in all)"
[ "$NDEV" -ge 1 ] || { echo "no PTDMA engine bound to ptdma on amy's node 1 (is the ptdma driver loaded?)"; exit 1; }

echo "== $(date +%T) U280 $U280_IMG, V80s as programmed"
setup start $U280_IMG ${V80_START:--} || { echo "setup failed"; exit 1; }

PORT=22100; SUMMARY=()
for CH in $CHUNKS; do
for mode in $MODES; do
for size in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/${mode}_${size}_chunk$CH; TAG=uwp_$(date +%s)_${mode}_${size}_$CH; cflags=""
    [ $mode = cpu ] && cflags="--cpu"
    BAR4=$(on amy "sed -n 5p /sys/bus/pci/devices/$U280/resource" | cut -d' ' -f1)
    on amy "rm -f $DONE"
    on rose "cd $SW && sudo timeout 600 $N ./uwin_ptdma --server --size $size --iters $IT --port $PORT --first-s 240" > $L.server.log 2>&1 & sp=$!
    sleep 20
    on amy "cd $SW && sudo timeout 540 $N ./uwin_ptdma --client $ROSE_IP --size $size --iters $IT --port $PORT --ko $K --pci $U280 --done $DONE --wait-s 420 $cflags" > $L.client.log 2>&1 & cp=$!
    note=""
    if [ $mode = ptdma ]; then
        for i in $(seq 120); do
            grep -qE '^(INSMOD: |FAIL)' $L.client.log && break; kill -0 $cp 2>/dev/null || break; sleep 1
        done
        line=$(sed -n 's/^INSMOD: //p' $L.client.log | head -1)
        dst=$(echo "$line" | sed -nE 's/.* dst_phys=(0x[0-9a-f]+) .*/\1/p')
        # what the client printed, and the address against amy's sysfs on its own: BAR4 + 0x0800_0000, the uwin
        # (128 MiB) inside the 256 MiB BAR, the data and the flag page inside the uwin
        if ! echo "$line" | grep -qE "^insmod $K dst_phys=0x[0-9a-f]+ size=$size flag_off=$size nchan=1 allow_write=1 numa=1 iters=$IT\$"; then
            note="no valid insmod line from the client ($(grep -m1 FAIL $L.client.log))"
        elif [ -z "$BAR4" ] || (( dst != BAR4 + 0x8000000 || size + 4096 > 0x8000000 )); then
            note="REFUSED: dst_phys $dst is not amy's BAR4 ($BAR4) + 0x8000000"
        else
            T0=$(on amy "cut -d' ' -f1 /proc/uptime")
            on amy "sudo timeout 300 $line chunk=$CH tag=$TAG; echo insmod exit \$?" > $L.insmod 2>&1
            on amy "sudo dmesg | command grep -F 'ptdma_bw: '" | awk -v t="ptdma_bw: start $TAG:" 'index($0, t) {p = 1} p' > $L.dmesg
            ssh -o ConnectTimeout=15 amy.dos.cit.tum.de bash -s > $L.dmesg_window <<EOF
sudo dmesg | awk -v t0=$T0 'match(\$0, /^\[ *[0-9]+\.[0-9]+\]/) { if (substr(\$0, 2, RLENGTH - 2) + 0 >= t0 - 2) print }'
EOF
            grep -v 'ptdma_bw: ' $L.dmesg_window | grep -iE 'ptdma|AMD-Vi|iommu|IO_PAGE_FAULT|AER|pcieport|coyote|error|fail|BUG|WARNING|lockup' > $L.dmesg_other
            if grep -q STAYING $L.dmesg || [ "$(on amy "lsmod | command grep -c '^ptdma_bw '")" != 0 ]; then
                echo "!! $(date +%T) ptdma $size: a DMA did not finish, ptdma_bw STAYS LOADED on amy holding its buffers."
                echo "!! Stopping here: no done file, no teardown, no setup. Look at $L.dmesg / .dmesg_other / .client.log,"
                echo "!! then on amy: sudo rmmod ptdma_bw; touch $DONE (the client tears down); then the standard images."
                sed 's/^/    /' $L.dmesg
                exit 3
            fi
        fi
        on amy "touch $DONE"
    fi
    wait $cp; wait $sp
    v=$(grep -hoE 'UWIN PTDMA (PASS|FAIL)' $L.server.log); [ -n "$v" ] || v="server: no verdict"
    rose=$(grep -oE 'GB/s min [0-9.]+ median [0-9.]+ max [0-9.]+' $L.server.log); rose=${rose#GB/s }
    # how the writes reached the window: bursts by size (1 beat = 64 B), packets, 8 B stores, drops
    ing=$(awk 'BEGIN { split("bursts|bursts 1 beat|bursts 2-4|bursts >4|rdma packets|stores|partial words|bursts dropped|drop: no window|drop: past end|misaligned", a, "|"); for (i in a) w[a[i]] = 1 }
               /^    [a-z]/ { n = $0; sub(/^ +/, "", n); sub(/ +[0-9]+$/, "", n); if (n in w) { printf "%s%s %s", s, n, $NF; s = ", " } }' $L.client.log)
    if [ $mode = ptdma ]; then
        amy=$(grep -oE 'GB/s min [0-9.]+ max [0-9.]+ aggregate [0-9.]+' $L.dmesg 2>/dev/null); amy=${amy#GB/s }
        [ -n "$amy" ] || amy="no SUMMARY ($(grep -hE 'insmod|bad|needs|no free|refusing|error' $L.insmod $L.dmesg 2>/dev/null | head -2 | tr '\n' ' '))"
        other=$(grep -c . $L.dmesg_other 2>/dev/null)
    else
        amy=$(grep -oE 'cpu stores: GB/s .*' $L.client.log); amy=${amy#cpu stores: GB/s }; other=-
    fi
    s="$(printf '%-5s %3d MiB chunk %7d' $mode $((size >> 20)) $CH): amy ${amy:-?} | rose arrival ${rose:-?} | $v | ingress: ${ing:-?} | other dmesg lines: $other${note:+ | $note}"
    echo "$s"; SUMMARY+=("$s")
    grep -E '^(uwin: |PAT check|FAIL)' $L.client.log | sed 's/^/    amy:  /'
    grep -E '^(iter|final check|FAIL|note)' $L.server.log | sed 's/^/    rose: /'
    [ $mode = ptdma ] && grep -hE 'iter [0-9]+:' $L.dmesg 2>/dev/null | sed 's/.*ptdma_bw: /    amy:  /'
    [ -n "$note" ] && [ $mode = ptdma ] && { echo "stopping the PTDMA cases: $note"; break; }
done
done
done

echo "== $(date +%T) back to the standard images"
setup back $U280_LOOM
echo "== summary (GB/s: amy = PTDMA to the flag's completion, or CPU store issue; rose = flag-to-flag arrival)"
printf '%s\n' "${SUMMARY[@]}"
echo "uwin_ptdma_chunks: done $(date -Is) $OUT"
