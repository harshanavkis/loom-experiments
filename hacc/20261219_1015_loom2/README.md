# 2026-12-19 10:14-10:21 CET: Loom image, fresh programming after the freeze: gpu_moe (copy-per-token and pack) x2 with MMU counters
- 0 wrong, no retransmissions, no drain; page faults (126) +2 per gpu_moe run (6 -> 8 -> 10): a fault under full two-way load can trigger the freeze.
- pack 32/128/512 tokens 65-75 / 159-181 / 471-485 us (gather 6.6-13.8 us); copy-per-token 73-81 / 203-229 / 641-656 us.
