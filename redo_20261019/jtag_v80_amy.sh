#!/usr/bin/env bash
# 2026-10-19: JTAG-program amy's V80 with /home/harshanavkis/coyote-bitstreams/loom-ce-rawin/cyt_top.pdi, no PCI remove/rescan (the card is off the bus); then warm reboot (documented)
pkill -u harshanavkis -x hw_server; sudo pkill -x hw_server; sleep 1
xilinx-shell -c "source /home/harshanavkis/loom-experiments/redo_20261019/vivado2025_env.sh; cd /home/harshanavkis/loom-experiments/redo_20261019 && vivado -mode batch -nolog -nojournal -notrace -source /home/harshanavkis/loom-experiments/redo_20261019/program_loom_v80.tcl -tclargs /home/harshanavkis/coyote-bitstreams/loom-ce-rawin/cyt_top.pdi 'xcv80*'" 2>&1 | grep -E 'SELECTED|PROGRAMMED|ERROR|hw_target'
pkill -u harshanavkis -x hw_server
