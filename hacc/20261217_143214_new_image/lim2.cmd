# is the answering server slow because it is idle? the same test with 0, 1, 8 busy cores there (each loop ends by itself)
for h in $P $G; do scp -q -o BatchMode=yes $GST/{gpu_sdma,gpu_net_peer} $h:$W/ 2> /dev/null || { say "copy to $h failed"; exit 1; }; done
busy() { T=60 on $P "for i in \$(seq $1); do timeout 40 sh -c 'while :; do :; done' & done; wait" > /dev/null & sleep 2; }
for k in 1 2; do
    gpu idle_$k "./gpu_sdma readlim @"
    busy 1; gpu busy1_$k "./gpu_sdma readlim @"; wait
    busy 8; gpu busy8_$k "./gpu_sdma readlim @"; wait
done
