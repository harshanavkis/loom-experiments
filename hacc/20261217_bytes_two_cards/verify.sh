# after the recovery reboot: when the owner has logged in, is the server clean?
O=$HOME/loom-experiments/hacc/20261217_bytes_two_cards; G=hacc-gpu-u55c-01
while ! timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=8 $G true 2> /dev/null; do [ $(TZ=Europe/Zurich date +%H%M) -gt 1120 ] && { echo "VERIFY: no login"; exit 1; }; sleep 2; done
timeout 60 ssh -n -o BatchMode=yes $G 'rm -rf /tmp/hunnibhavi* ~/.Xil ~/.Xilinx; for b in a1 81; do d=/sys/bus/pci/devices/0000:$b:00.0; echo "CARD $b $(cat $d/vendor) $(cat $d/device) x$(cat $d/current_link_width) $(basename $(readlink $d/driver))"; done; echo "modules $(lsmod | grep -cE "^loom|coyote") pages $(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages) $(uptime -p)"' 2> /dev/null | grep -E '^CARD|^modules'
echo "VERIFY END $(TZ=Europe/Zurich date +%T)"
