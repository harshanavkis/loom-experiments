# 2026-12-18 15:05 CET, hacc-gpu-u55c-01: are RCCL's GPU buffers physically contiguous? (per-export translation instead of the TLB, DESIGN.md 38)
Driver with one print per dma-buf import (Coyote 6d0a53cf, built into /scratch/harshanavkis/loom-proj/hacc-two-dbg, loaded over the standard one in the hold).
- a_contig: "send both ways" 4 B-1 KiB; b_rings: all-reduce only. dmabuf.txt, dmabuf_rings.txt = the import lines.
- 11 of RCCL's 12 2 MiB buffers seen (the rest pushed out of dmesg by the driver's debug lines: one per TLB entry and page fault): EVERY one is a single
  sg entry, one run of 512 consecutive 4 KiB bus pages, starting 2 MiB-aligned (MI210 VRAM through amdgpu's dma-buf, IOMMU off). Neighbouring exports
  were even adjacent (29fdbe00000, 29fdc000000, 29fdc200000).
- So one base address per 2 MiB of an export would translate every landing of these runs, with no TLB and no miss.
- Side note: the HACC driver build logs every TLB entry and page fault to dmesg (dbg_info on): 512 lines per import.
