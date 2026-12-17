# waits for the owner's password login (key logins work after it), checks both cards, starts the GPU <-> GPU run
O=$HOME/loom-experiments/hacc/20261217_gpu_pair_2drv; G=hacc-gpu-u55c-01; sleep 60
while ! timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=8 $G true 2> /dev/null; do [ $(TZ=Europe/Zurich date +%H%M) -gt 1042 ] && { echo "AUTO STOPPED: no login by 10:42"; exit 1; }; sleep 3; done
echo "login works $(TZ=Europe/Zurich date +%T)"
for i in $(seq 10); do R=$(timeout 30 ssh -n -o BatchMode=yes $G 'for b in a1 81; do d=/sys/bus/pci/devices/0000:$b:00.0; echo "CARD $b $(cat $d/vendor) $(cat $d/device) x$(cat $d/current_link_width) $(basename $(readlink $d/driver) 2>/dev/null)"; done; uptime -p' 2>&1 | grep -E '^CARD|^up'); [ "$(echo "$R" | grep -cE '0x10ee 0x505c')" = 2 ] && break; sleep 4; done
echo "$R"; [ "$(echo "$R" | grep -cE '0x10ee 0x505c')" = 2 ] || { echo "AUTO STOPPED: not both cards"; exit 1; }
END=11:00 OUT=$O bash $HOME/loom-experiments/hacc/gpu/gpu_pair_run.sh > $O/run.log 2>&1; echo "AUTO END"
