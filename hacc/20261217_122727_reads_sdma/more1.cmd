# the same program with plain stores for the commands: do small copies and latencies get faster?
image gpu2 $OLD $HDR
for k in 1 2; do gpu sdma2_local_$k "./gpu_sdma local"; done
for k in 1 2 3; do gpu sdma2_net_$k "./gpu_sdma net @"; done
