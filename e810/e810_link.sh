#!/usr/bin/env bash
# Bring THIS host's E810-C up for RoCEv2, or take it down again (2026-10-19, run on the host itself).
#   e810_link.sh up <ip/24>     load ice + irdma, RoCE (not iWARP) on every E810 function, the cabled port up at
#                               MTU 9000 with <ip>; prints "E810 UP <netdev> <rdma dev> <speed> <state>" or "E810 FAILED ..."
#   e810_link.sh down           address off, irdma + ice unloaded (the state before)
# The E810 switch ports (1/0/7 amy, 1/0/8 clara, 1/0/16 rose) have no flow control (~/switch_setup.md): RoCE is lossy
# there; fine without incast (two ranks), the reason to watch retransmissions at three.
set -u
RC=/nix/store/1q3jgc9swnr2z1aahr6cq3l6jh8zx0rl-rdma-core-62.0/bin
fail() { echo "E810 FAILED: $*"; exit 1; }
e810_fns() { lspci -D -d 8086:1592 | cut -d' ' -f1; }
case ${1:-} in
up)
    IP=${2:?ip/24}
    lsmod | grep -q '^ice ' || timeout 60 sudo modprobe ice || fail "modprobe ice"
    sleep 3
    for f in $(e810_fns); do   # RoCEv2 instead of iWARP, per function (devlink, runtime)
        timeout 20 sudo devlink dev param set pci/$f name enable_iwarp value false cmode runtime 2>/dev/null
        timeout 20 sudo devlink dev param set pci/$f name enable_roce value true cmode runtime 2>/dev/null
    done
    lsmod | grep -q '^irdma ' || timeout 60 sudo modprobe irdma || fail "modprobe irdma"
    lsmod | grep -q '^ib_uverbs ' || timeout 60 sudo modprobe ib_uverbs || fail "modprobe ib_uverbs"   # /dev/infiniband (2026-10-20)
    sleep 5
    sudo dmesg | grep -iE "ice.*DDP|ice.*safe mode" | tail -2
    NET=""
    for f in $(e810_fns); do
        for n in $(ls /sys/bus/pci/devices/$f/net 2>/dev/null); do
            sudo ip link set $n up mtu 9000
            sleep 4
            [ "$(cat /sys/class/net/$n/carrier 2>/dev/null)" = 1 ] && { NET=$n; break 2; }
            sudo ip link set $n down
        done
    done
    [ -n "$NET" ] || fail "no E810 port with carrier"
    sudo ip addr flush dev $NET
    sudo ip addr add $IP dev $NET || fail "ip addr $IP"
    # 2026-10-20: rdma-core has no `rdma` tool (iproute2's): the device and its port state from sysfs
    for i in $(seq 20); do RD=$(ls /sys/class/net/$NET/device/infiniband/ 2>/dev/null | head -1); [ -n "$RD" ] && break; sleep 1; done
    [ -n "$RD" ] || fail "no RDMA device on $NET"
    for i in $(seq 30); do grep -q ACTIVE /sys/class/infiniband/$RD/ports/1/state 2>/dev/null && break; sleep 1; done
    TR=$($RC/ibv_devinfo -d $RD | awk '/transport:/ {print $2}')
    [ "$TR" = InfiniBand ] || fail "$RD transport $TR (want RoCE: InfiniBand transport over Ethernet)"
    echo "E810 UP $NET $RD $(cat /sys/class/net/$NET/speed) Mb/s state $(cut -d' ' -f2 /sys/class/infiniband/$RD/ports/1/state) mtu $(cat /sys/class/net/$NET/mtu) $IP"
    ;;
down)
    for f in $(e810_fns); do for n in $(ls /sys/bus/pci/devices/$f/net 2>/dev/null); do sudo ip addr flush dev $n; sudo ip link set $n down; done; done
    lsmod | grep -q '^irdma ' && { timeout 60 sudo rmmod irdma || fail "rmmod irdma"; }
    lsmod | grep -q '^ice ' && { timeout 60 sudo rmmod ice || fail "rmmod ice"; }
    lsmod | grep -q '^ib_uverbs ' && timeout 60 sudo modprobe -r ib_uverbs 2>/dev/null
    echo "E810 DOWN"
    ;;
*) echo "usage: $0 up <ip/24> | down"; exit 2 ;;
esac
