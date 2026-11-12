#!/usr/bin/env bash
# run_membwmt_20261101.sh (2026-11-01, owner "do whatever you want, fix this problem"): every host's simultaneous DMA send +
# land caps at ~21-22 GB/s and clara (node 1: 5 of 8 memory channels) sends only ~10 GB/s while it lands: is node-1 memory
# bandwidth the limit? membwmt (T threads x 256 MiB memcpy, aggregate) on node 1 of amy, rose, clara (cores 24-47) and node 0
# of clara (cores 0-23), T = 4, 8, 16, 10 rounds. No cards used. -> membw/<time>_mt.log
X=/home/harshanavkis/loom-experiments; M=$X/membw/membwmt
NU=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
OUT=$X/membw/$(date -u +%Y%m%d_%H%M)_mt.log
md5sum $M | tee $OUT
for h in amy rose; do rsync -a $M $h.dos.cit.tum.de:$M; done
for h in clara amy rose; do
    for n in 1 0; do
        [ $n = 0 ] && [ $h != clara ] && continue
        c=$([ $n = 1 ] && echo 24-47 || echo 0-23)
        for t in 4 8 16; do
            echo "$h node $n cores $c: $(timeout 300 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$NU -C $c -m $n $M $t 268435456 10" 2>&1)" | tee -a $OUT
        done
    done
    echo "$h load: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "uptime; grep -E 'Node 1 (MemFree|FilePages)' /sys/devices/system/node/node1/meminfo | tr -s ' ' | tr '\n' ' '")" | tee -a $OUT
done
echo "MEMBWMT DONE $(date -u +%T) $OUT"
