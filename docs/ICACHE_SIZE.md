# Instruction cache size: 16 / 32 / 64 KB

Measured 25 Nov 2026 in simulation (`sim/sysbios`, quick boot, Windows 95 image, one run per size, stopped at 1e9
cycles). Nothing has been synthesized. Tasks #18 and #42. The cache is `hw/rtl/cpu/cpu_icache.v` (4 ways, 16-byte lines,
256 sets now); the sizes were made by adding index bits with `tools/icache_resize.py <cpu_icache.v> <8|9|10>`.

| | 16 KB (now) | 32 KB | 64 KB |
|---|---|---|---|
| code reads up to 540 M cycles | 4.97 M | 2.94 M (-41 %) | 1.41 M (-72 %) |
| bus cycles on code reads up to 540 M | 55.8 M | 37.1 M | 21.0 M |
| instructions, windows ending 180 M to 500 M | 66.3 M | 68.0 M (+2.6 %) | 70.1 M (+5.7 %) |
| idle loop reached, about (cycles) | 540 M | 530 M | 520 M |

- The gain is small because most of the code reads saved were L2 hits. X (port I/O, mul, div) takes about 30 % of the
  Windows boot and is not affected by the cache.
- Limits: boot only, no CrystalMark; the instruction counts include waiting loops, and the runs drift apart, so the
  percentages are approximate. "Idle" is inferred from the steady rate (3.18 cycles per instruction); the final picture
  was not checked. The logs end in `RESULT: FAIL` because of the cycle limit.
- Cost (estimate): 32 KB perhaps no extra block RAM (the RAMs are 512 deep, half used); 64 KB about 10 more of the 21
  free. Timing is the risk: C3t1 closed at +0.005 ns.

Related (#42, 16 KB counters): overlapping reads are worth at most ~2 %, next-line prefetch at most ~3 %.

Recommendation: try 32 KB when a build is due anyway and keep it only if timing closes; 64 KB only if 32 KB closes
easily; the pipelined bus (#42) is not worth building.
