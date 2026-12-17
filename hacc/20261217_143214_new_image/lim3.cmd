# does the reader's own ack window cap its reads?
for h in $P $G; do scp -q -o BatchMode=yes $GST/{gpu_sdma,gpu_net_peer} $h:$W/ 2> /dev/null || { say "copy to $h failed"; exit 1; }; done
for k in 1 2 3; do gpu ownwin_$k "./gpu_sdma readlim @"; done
