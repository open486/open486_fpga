# Where the cycles go: PROFILE_WHY

A diagnostic build option (with `PROFILE` and a one-clock build, `SYS75` ... `SYS100`). Every ~2 ms the debug monitor's
profiler sends the running instruction's linear address **and why the core's last stage did or did not commit in that
cycle**: `%aaaaaaaacc`. Nothing in it feeds the core.

`c3_why.v` gives every cycle one code. A stage that lets a bubble into the next one tags it with its reason; the tag moves on
with the bubble and the cycle is charged when it reaches W. A stalled W is charged to its own reason. The codes are listed in
`tools/whyprof.py`.

## Use

1. Build: `BUILD=release DEFINES="SYS90 CORE3 FPU3N UART_KBD ... PROFILE PROFILE_WHY"`; load it over JTAG (`program.tcl`; the
   flash keeps the normal build).
2. `tools/whycap.py quake2.raw` on the PC with the USB cable, before starting the program; Ctrl+C at the end.
3. `tools/whyprof.py quake2.raw [--range LO-HI]`: the table, cycles per instruction and the reasons by 4 KB page.

About 500 samples a second: a 60 s run gives ~30,000 samples, so a 10 % share is known to about +-0.3 %.

Reading it: the shares say what the oldest work was waiting for, not what would be gained by removing one reason (the next
one may take its place). "FPU queue full" is time in x87 arithmetic; it includes waiting for one x87 result in the next.

## Checks (22 Dec 2026)

- sim/cpu_bench pm / mem / fpu, whole-SoC simulation, SYS90 release defines: all 63 POST times identical with and without the
  option.
- `+whyhist` prints an exact histogram of every cycle at each port 80h write. The blocks show what they are written to do
  (`div r32` 88 % divider, `RAM load, new line` 92 % data cache miss, `LFB load` 79 % uncached read, `in al` 86 % port I/O).
- The samples decoded from the simulated UART agree with the exact histogram: worst difference 1.7 sigma in 18 comparisons.

## Quake II demo on the board, Windows 95 OSR2 (22 Dec 2026, ck_WHY2: SYS90, WNS +0.002)

`Q2BENCH` (docs/NULLGLIDE.md), 5.2 / 6.2 / 7.9 fps as with the normal build. Recording: core3-work/runs/whyprof/q2_why2.raw.

| share of all cycles | software | null Voodoo, realistic | null Voodoo, counting |
|---|---|---|---|
| work (a commit) | 35.8 % | 32.6 % | 33.4 % |
| data cache misses, page walks | 22.2 % | 13.2 % | 15.5 % |
| mispredicted jumps | 9.0 % | 16.5 % | 17.4 % |
| x87 (of it: a load waits for an x87 store) | 14.5 % (9.5) | 14.4 % (9.3) | 14.8 % (8.7) |
| code fetch | 5.2 % | 5.5 % | 6.3 % |
| decoder / microcode | 3.4 % | 11.0 % (mostly our DLL) | 5.6 % |
| everything else | 9.9 % | 6.8 % | 7.0 % |
| cycles an instruction | 2.92 | 3.23 | 3.15 |

- Integer divide / multiply, the store queue, I/O and a full FPU queue hardly matter.
- 13-14 % of the time is in the VMM / VxDs, at 9-10 cycles an instruction: the timer interrupt runs at about 1,000 a second
  during the game (heartbeat IQ ~1,166, vector 50h). Not yet shown: how much of the 14 % that rate causes.
- Mispredictions cost more than expected: the next section.

## The fetch hold after stores (23 Dec 2026)

- **Seen:** in the recording some mispredicted jumps cost 45-60 cycles, not ~8 (3dfxgl.dll, a `jne` after a run of `fstp`).
- **Cause (c3_mem.v):** `cfilt` (256 bits, hashed code pages) is cleared only by INVD / WBINVD. Every committed store that hit it
  set `smc_hold`: no fetching until all stores were written, x87 ones included. That Windows fills the filter is inferred from
  the recording, not read from the board. The benchmarks start with it empty and never showed this.
- **Loss on the board:** at least 6-7 % of all cycles in the null Voodoo runs, about 1 % in software (waits beyond 10 cycles a restart).
- **Fix:** `pend` holds only the 64-byte blocks (page offset bits 11:6) of stores not yet written and invalidated; `smc_hold` stays
  for the restart after a store into fetched code. A fetch goes before an invalidation while at most 2 are queued. A store into
  the line invalidated last queues no second invalidation (`lq_v`).
- **Simulated, cycles with the filter full against the old design with it empty:** old call / ret x1.44, `rep stosd` x1.83,
  x87 stores + random jump x1.34; new within 5 % on these. With the filter empty nothing got slower.
- **Checks:** lockstep reg_par, 183 of 185 MATCH (the known c2_orph_irq, ms_lss_tf) in each of: plain; C3_CFILT_FULL (new,
  simulation only: the filter starts full); C3_CFILT_FULL C3_JITTER C3_BTB_STRESS; C3_JITTER. With `pend` never set, 8 more fail.
- **The predictor itself** (20 M jumps each of Quake and Doom from QEMU, replayed in a model): 13.3 % / 4.7 % of the
  conditional jumps wrong. 4K counters instead of 256 would save about 2 mispredictions per 1,000 instructions in Quake: not worth it.

**On the board (23 Dec 2026):** ck_HOLDB (both the fetch-hold and the x87 store fix; SYS90, WNS +0.005 / WHS +0.016, placer directive
ExtraNetDelay_high) is in flash with BIOS v0.2.3. Windows 95 runs; CrystalMark Retro CPU 39 / 39 (36 / 36 on ck_DD3a, docs/PERFORMANCE.md).
Q2BENCH still to be run.

## Pointer calls, whole lines, fetch-ahead (23 Dec 2026, ck_LINEA)

- **Pointer calls** (`call [mem]`, c3_decode / c3_exec / c3_commit): the microcoded CALLM was left out of the jump predictor and the
  return stack, so the call and its return were both mispredicted every time. Now predicted as a direct call: 28 -> 7 cycles
  for a call and its return (cpu_bench_call). Test: tools/lockstep/directed/c3z_callm.S.
- **Whole lines at once** (`line_v` / `line_d`, ddr3_bridge -> c3_mem): the bridge has all 16 bytes one cycle before the first beat;
  c3_mem takes them then instead of collecting four beats. 4 cycles less for each L1 miss, code and data. vga_mem_mux's `a_own`
  keeps the VGA's reads out.
- **Fetch-ahead** (ddr3_bridge, parameter PF): after an L2 miss, and after the first use of the line fetched ahead last, the next
  line of the same 4 KB page is read into the L2 as well, one at a time. A write to it on its way drops it; a read of it takes
  it over. cpu_bench_lat: DDR misses in order 86,375 -> 46,648 cycles, L2 hits unchanged. Modelled before (Quake / Doom
  traces): about 3 % / under 1 %.
- **Checks:** lockstep reg_par, 184 of 186 MATCH (the known c2_orph_irq, ms_lss_tf) in each of four variants, three of them now with
  L2_CACHE L2_256K - **the regression had always run with the L2 off**. sim/bridge_l2 (random reads, writes and runs in order; IB, SEED,
  PF settable): 9 runs PASS; without the drop on a write, or without the same-cycle tag rule (w2_conf), it fails.
- **Board:** ck_LINEA (WNS +0.012 / WHS +0.056, ExtraTimingOpt, DBGMON_LITE) in flash with BIOS v0.2.3; Windows 95 stable so far;
  CrystalMark CPU 39 -> 49, TOPBENCH 425.
- **Not taken** (modelled or measured): L2 2-way or L1D 32 KB (little gain), L2 512 KB (block RAM); interrupts cost 0.4 % at 1,165 a second.
  Open: a segment register load takes ~24 cycles (486: 9), ~14 of them the decoder waiting (cpu_bench_seg).
