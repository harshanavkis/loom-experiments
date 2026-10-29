unset XILINX_VIVADO XILINX_HLS XILINX_VITIS XILINX_SDX XILINX_PATH MYVIVADO MYXILINX RDI_BINROOT RDI_APPROOT RDI_BASEROOT RDI_INSTALLROOT RDI_INSTALLVER RDI_BASELINE RDI_PATCHROOT RDI_SHARED_DATA HDI_APPROOT _RDI_SETENV_RUN
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | awk -v root=/share/xilinx '$0 !~ ("^" root "/")' | paste -sd: -)"; export PATH
source /share/xilinx/2025.1/Vivado/.settings64-Vivado.sh >/dev/null 2>&1
source /share/xilinx/2025.1/Vitis/.settings64-Vitis.sh >/dev/null 2>&1
export XILINX_LOCAL_USER_DATA=no
export LD_LIBRARY_PATH=/nix/store/49ma9vimj6wlsbrhqsra6g6fzvsj6shh-ncurses-6.6/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
