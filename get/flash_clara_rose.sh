#!/usr/bin/env bash
# Flash clara's and rose's U280s with one image (run on clara), each with its
# identity checked: clara via the repo's program_u280.sh (+ the udev reload
# if the identity is wrong), rose via flash_u280.sh over ssh.
#   flash_clara_rose.sh <image.bit>
set -u
BIT=$1
C=/scratch/harshanavkis/loom-proj/Coyote
ssh -n rose.dos.cit.tum.de "bash ~/loom-experiments/get/flash_u280.sh $BIT" > /tmp/flash_rose.$$ 2>&1 & rp=$!
(cd $C && scripts/fpga/program_u280.sh $BIT > /tmp/flash_clara.$$ 2>&1)
IP=$(sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_ip | grep -o -E '[0-9a-f]{8}' | head -1)
if [ "$IP" != 0a000002 ]; then
    sudo rmmod coyote_driver
    (cd $C && sudo bash setup_coyote.sh > /dev/null 2>&1)
    IP=$(sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_ip | grep -o -E '[0-9a-f]{8}' | head -1)
fi
wait $rp
grep -E 'PROGRAMMED|driver|WRONG' /tmp/flash_rose.$$ | sed 's/^/rose: /'
grep -E 'PROGRAMMED' /tmp/flash_clara.$$ | sed 's/^/clara: /'
echo "clara: FPGA IP $IP"
rm -f /tmp/flash_rose.$$ /tmp/flash_clara.$$
[ "$IP" = 0a000002 ] && ! grep -q WRONG /dev/null
