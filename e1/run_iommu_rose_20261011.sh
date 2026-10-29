#!/usr/bin/env bash
# ROSE ONLY (amy refuses identity: EINVAL, see run_iommu_pt_20261011.log). 2026-10-11: are the U280's peer-to-peer reads of V80 memory (3.7 GB/s, host memory 12) held back by IOMMU
# translation? Both cards' IOMMU groups are DMA-FQ (translated) on amy and rose, and the V80's window is mapped for
# the U280 in 4 KiB pages (p2p_attach_dma_buf: n_pages 4098 for 16 MiB) while host buffers are 2 MiB huge pages.
# RDMA image on both U280s (V80s untouched), then reads (landing_client --src-v80 1 -> land_server into the peer's
# host memory, 64 MiB in 1 MiB writes, 3 runs) with the groups translated, then identity (iommu_mode.sh: drivers
# unloaded, group type set, drivers reloaded, no reprogramming), then translated again and the standard images.
#   bash ~/loom-experiments/e1/run_iommu_pt_20261011.sh     (on clara, in tmux) -> e1/<time>_iommu/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
M=/home/harshanavkis/loom-experiments/e1/iommu_mode.sh
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_iommu_rose; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && break
    done
    grep -E '^SETUP|FAILED|not starting' $OUT/setup_$2.log; [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21) UIP=([amy]=0a000001 [rose]=0a000003) \
           MAC=([amy]=000A350E24D6 [rose]=000A350E24E6) V80=([amy]=0000:81:00.0 [rose]=0000:c1:00.0)
mode() {   # mode <identity|DMA-FQ>: rose only (the reader of rose's V80 is rose's U280)
    on rose "bash $M $1 $STAGE ${UIP[rose]} ${MAC[rose]} ${V80[rose]}" 2>&1 | tee -a $OUT/mode_$1.log
    [ "$(grep -c '^IOMMU MODE OK' $OUT/mode_$1.log)" = 1 ]
}
PORT=21400
read_test() {   # read_test <tag> <src host> <dst host> <v80|host>
    PORT=$((PORT + 2)); local L=$OUT/$1_$2_$4_to_$3_host cflags=""
    [ $4 = v80 ] && cflags="--src-v80 1"
    on $3 "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT" > $L.server.log 2>&1 & local sp=$!
    sleep 20
    on $2 "cd $T && sudo timeout 100 $N ./landing_client ${IP[$3]} --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
    wait $sp
    echo "read $1: $2 $4 -> $3 host: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
}
md5sum $T/land_server $T/landing_client $M | tee $OUT/binaries.md5
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "setup to RDMA failed"; exit 1; }
STAGE=$(grep -oE 'staged in [^ ]+' $OUT/setup_rdma.log | head -1 | cut -d' ' -f3); echo "driver stage: $STAGE"
for h in amy rose; do echo "$h groups: $(on $h "for d in 0000:e1:00.0 ${V80[$h]}; do echo -n \"\$d \$(cat /sys/bus/pci/devices/\$d/iommu_group/type) \"; done")"; done
echo "== $(date +%T) translated (DMA-FQ)"
read_test translated rose amy v80
read_test translated rose amy host
echo "== $(date +%T) identity"
if mode identity; then
    read_test identity rose amy v80
    read_test identity rose amy host
else
    echo "switch to identity failed: see mode_identity.log"
fi
echo "== $(date +%T) back to translated, then the standard images"
mode DMA-FQ || echo "switch back to DMA-FQ failed: see mode_DMA-FQ.log (a reboot restores the default)"
setup $U280_LOOM back
echo "iommu_rose: done $(date -Is) $OUT"
