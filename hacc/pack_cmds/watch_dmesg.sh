#!/usr/bin/env bash
# Follows the kernel log of hacc-gpu-u55c-01 and keeps everything that is not one of the driver's page messages: at every release the driver prints a line a memory page, 10,000 lines in 20 ms, which push errors out of the ring buffer before
# a look at it (st, dmesg.txt.gz) can see them.   watch_dmesg.sh <file>    (tmux; read only; ends with the server's login or by tmux kill-session)
ssh -tt -o BatchMode=yes -o ServerAliveInterval=30 hacc-gpu-u55c-01 "sudo -n dmesg -w | grep --line-buffered -avE '(vfpga|tlb|fault|user_pages|release|attach|_ops|_gup|_hw|_isr|notify)[a-z_]*\\(\\):|loom dmabuf'" < /dev/null 2> /dev/null | tr -d '\r' > "${1:?file}"
