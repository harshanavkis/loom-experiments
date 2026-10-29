#!/usr/bin/env bash
# Where do RDMA's retransmissions go? (owner 2026-10-20 evening: nstats allowed, clara's U280 reset 18:53)
# Fresh RDMA setup (V80 none), ARP scan of 10.0.0.1-10 and a capture on rose's E810 (VLAN 100, 10.0.0.250) during ONE
# bidir_rdma 16 MiB both ways (--reps 11 --gap-ms 50 --wait 1 --ack 1), nstats on amy+rose before and after.
#   tmux new-session -d -s rprobe "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_probe_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_probe.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
E810=/home/harshanavkis/loom-experiments/e810/e810_link.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rprobe; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { timeout ${3:-60} ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 40 amy rose || { echo "PROBE FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do on $h "sudo pkill -KILL -f '^./bidir_rdma '" 30; done
    on rose "sudo pkill -INT -f 'tcpdump -i .* -w /tmp/rprobe' ; sleep 2; bash $E810 down" 90
    for h in $ALL; do on $h "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "PROBE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do on $h "$BENV on" >> $OUT/bench_env.log; done
for h in $ALL; do
    r=$(on $h "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages" 600)
    echo "hugepages $h: $r"; [ "$r" = 768000 ] || { echo "PROBE FAILED: huge pages on $h"; exit 1; }
done
nst() { for h in $ALL; do echo "== nstats $h $1 $(date -u +%T)"; on $h "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" 30 | sed 's/\x1b\[[0-9;]*m//g' | grep -E ':' ; done | tee -a $OUT/nstats.log; }
echo "== $(date -u +%T) RDMA setup"
$C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA none amy rose > $OUT/setup_rdma.log 2>&1
grep -E '^SETUP|FAILED' $OUT/setup_rdma.log
[ "$(grep -c '^SETUP OK' $OUT/setup_rdma.log)" = 2 ] || { echo "PROBE FAILED: setup"; exit 1; }
nst before
echo "== $(date -u +%T) E810 up on rose, ARP scan, capture"
on rose "bash $E810 up 10.0.0.250/24" 120 | tail -1 | tee $OUT/e810.log
NET=$(awk '/^E810 UP/ {print $3}' $OUT/e810.log); [ -n "$NET" ] || { echo "PROBE FAILED: E810"; exit 1; }
for i in 1 2 3; do echo "10.0.0.$i: $(on rose "sudo timeout 6 arping -I $NET -c 3 -w 4 10.0.0.$i 2>&1 | grep -oiE '\[[0-9a-f:]{17}\]' | sort | uniq -c | tr '\n' ' '" 20)"; done | tee $OUT/arp.log
on rose "sudo rm -f /tmp/rprobe.pcap; sudo nohup tcpdump -i $NET -nn -e -s 128 -w /tmp/rprobe.pcap 'not arp or arp' > /tmp/rprobe.tcpdump.log 2>&1 &" 20
sleep 3
echo "== $(date -u +%T) B16"
a="--size $S --msg $S --reps 11 --gap-ms 50 --wait 1 --ack 1 --port 38500"
on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./bidir_rdma --server $a --send 1 --peer-sends 1" 310 > $OUT/B16.r0.log 2>&1 & sp=$!
sleep 4
on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N ./bidir_rdma --client 131.159.102.20 $a --send 1 --peer-sends 1" 300 > $OUT/B16.r1.log 2>&1
wait $sp
for f in r0 r1; do echo "$f: $(grep -cE '^ok' $OUT/B16.$f.log) ok, $(grep -cE '^FAIL' $OUT/B16.$f.log) FAIL; completions us $(sed -nE 's/^.*out run [0-9]+: .* completions ([0-9.]+) us.*/\1/p' $OUT/B16.$f.log | tr '\n' ' ')"; done
nst after
sleep 2
on rose "sudo pkill -INT -f 'tcpdump -i .* -w /tmp/rprobe'; sleep 2; cat /tmp/rprobe.tcpdump.log; sudo tcpdump -nn -e -r /tmp/rprobe.pcap 2>/dev/null | awk '{print \$2, \$3, \$4}' | sort | uniq -c | sort -rn | head -20" 120 | tee $OUT/capture.log
on rose "sudo cp /tmp/rprobe.pcap /tmp/rprobe_keep.pcap" 20
echo "PROBE DONE $(date -Is) $OUT"
