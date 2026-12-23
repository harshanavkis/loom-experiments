# 2026-12-23 10:46-10:47 CET, hacc-gpu-u55c-01: RCCL over the server's network card in its best settings (nic/nic_floor.sh RCCL_ONLY=1; no U55C used)
Why: the network card's numbers beside Loom's (20261223_0747_fastwr2, rccl_net*) were taken with GPUDirect off (copies through host memory) and with one channel and 1 MiB buffers, the
settings Loom needs. Not the card's best way. Here 3 runs each, alternating, every value checked, 84 of 84 cases right:
- direct1ch: GPUDirect through dma-buf (NCCL_NET_GDR_LEVEL=SYS NCCL_DMABUF_ENABLE=1), one channel; directdef: the same with RCCL's own number of channels
- copy1ch: through host memory (NCCL_NET_GDR_LEVEL=LOC), one channel; copydef: the same with RCCL's own number of channels
Table: table_nic.txt (pack_cmds/table_nic.py). Both GPUs use the same card, so the data turns around inside it: 14.1 GB/s for one send is more than its 100 G port carries (12.5).
