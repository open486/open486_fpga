# CPU performance: measurements and the plan

The CPU is core 2 (docs/CORE2_DESIGN.md; on the board since 19 Nov 2026); ao486 and core 1 were removed on 1 Dec 2026
(docs/AO486_REMOVAL.md). The measurements below are history and name the CPU they ran on: checkpoints B-G are ao486
(G: ao486's core with parts of our memory unit), H / "our core" before 19 Nov 2026 is core 1, C2* / C3* builds are
core 2. The `OWN_*` build defines and ao486's patches named here no longer exist.

## How it was measured

`sim/cpu_bench/gen.py` builds a ROM of unrolled loops (16 copies of the body, 20
iterations, all in the caches); `sim/cpu_bench/report.py` turns the POST-code cycle stamps
of the system simulation into cycles per instruction:

    cd sim/cpu_bench && python3 gen.py cpu_bench.S names.txt
    cd ../pc_soc && make verilator ROM=cpu_smoke ROM_SRC=../cpu_bench/cpu_bench.S > log
    python3 ../cpu_bench/report.py log ../cpu_bench/names.txt

`sim/fpu_bench` does the same for x87 instructions.

**Use the protected-mode bench** (`gen.py cpu_bench_pm.S names.txt pm`): the blocks run in
32-bit protected mode with flat segments, as Windows 95's 32-bit code does. The real-mode
bench (the table below) gives every 32-bit instruction a `0x66` operand-size prefix, and
ao486 spent one decode cycle per prefix byte: about +1 cycle on every simple instruction
that is not in Win32 code.

## Protected-mode results (16 Nov 2026, on ao486, after patches 0021-0023)

| Instruction | ao486 (32-bit PM) | 486 |
|---|---|---|
| `mov r,r` / 4 independent `add`s | 1.0 | 1 |
| `cmp` + `jcc` not taken | 1.5 | 1 / 1 |
| `add eax,ebx` repeated (dependent) | 2.7 | 1 |
| `inc` / `nop` (`xchg eax,eax`) repeated | 2.5 / 2.6 | 1 |
| `mov` dependent chain / `lea` chain | 2.8 / 3.5 | 1 |
| `mov eax,[abs]` | 4.8 (6.7 before 0023) | 1 |
| `add eax,[abs]` | 5.7 | 2 |
| `mov [abs],eax` | 3.5 | 1 |
| `push` / `pop` | 4.8 each | 1 / 4 |
| `jmp short` / `call`, `ret`, `jmp` | 7.0 / 9.1 each | 3 / 3-5 |

What this shows:
- **No flags interlock**: independent flag-writing `add`s run at 1 cycle, like `mov`.
  (Item 3 of the plan below is void: the real-mode 1.9 was the prefix.)
- **Dependencies are the big cost**: an instruction that uses the previous instruction's
  result waits for that one's write stage, +1.5-1.8 cycles (no forwarding). That is the
  main lever for Win32 code now (item 4, forwarding).
- **ao486 patch 0023** (`read_mutex.v`): the moffs forms (`mov eax,[abs]` / `mov [abs],eax`,
  opcodes A0-A3) have no ModR/M byte, but the address-dependency check decoded the first
  address byte as one, so the load waited for an unrelated register (EAX when the address's
  low byte is 0x00). 6.7 -> 4.8 cycles here; in real code a random false wait on globals.

## CrystalMark Retro 2.1.0 on the board (Windows 95 OSR2, 640x480 16 bit, 128 MB)

| Score | D (branch prediction) | E (+ posted stores, moffs fix), two runs | G (+ our TLB / dcache fast hit / icache / memory unit), 640x480 |
|---|---|---|---|
| All | 5 | 5, 5 | 5 |
| CPU Single / Multi | 9 / 9 | 9 / 9, 9 / 9 | **10 / 10** |
| Disk: Seq. read / Rand. read / Seq. write / Rand. write | 14 / 5 / 4 / 4 | 16 / 9 / 4 / 3, 15 / 10 / 4 / 3 | 14 / 5 / 4 / 3 |
| 2D: Text / Square / Circle / Image | 1 / 54 / 21 / 10 | 1 / 57 / 23 / 10, 1 / 56 / 23 / 10 | 1 / **71** / 24 / **14** |
| 3D: Title / Break / WireFrame / Polygon | 31 / 49 / 1 / 1 | **62** / **63** / 1 / 1, 62 / 62 / 1 / 1 | **65** / **65** / 1 / 1 |

G (17 Nov 2026): 2D Square +27 %, Image +40 %, 3D +5 %, CPU 9 -> 10 against E. Disk random
read varies 5-10 between runs (cache state).

G at 1024x768 16 bit: All 5, CPU 9 / 9, Disk 15 / 8 / 4 / 3, 2D 1 / 62 / 26 / 13,
3D 18 / 15 / 1 / 1. The 3D scenes scale with the window (2.56x the pixels: Title 65 -> 18,
Break 65 -> 15, i.e. fill-rate bound - CPU stores into the framebuffer); 2D barely moves
(fixed-size shapes).

E: 3D Title doubled, Break +29 %, disk random read 5 -> 9 (store-heavy code: posted stores);
CPU Single/Multi too coarse to move (integer scores).

(Single runs; the low scores are tiny integers, so a change of 1 is within the rounding.)

## Results (16 Nov 2026, on ao486, cache hits; Intel 486 figures from its manual)

| Instruction | ao486 | 486 |
|---|---|---|
| `mov r,r` (independent) | 1.4 | 1 |
| `add` on independent registers | 1.9 | 1 |
| `add r,r` (dependent chain) | 2.3 | 1 |
| `mov` dependent chain (eax<-ebx, ebx<-eax) | 2.7 | 1 |
| `lea eax,[eax+1]` (dependent address) | 3.6 | 1 |
| `nop` (decoded as `xchg eax,eax`) | 2.2 | 1 |
| `mov r,[m]` (load) | 4.5 | 1 |
| `mov [m],r` (store) | 3.9 | 1 |
| `jmp short` (taken) | 9.6 | 3 |
| `call` / `ret` / `jmp` | 12.1 each | 3 / 5 / 3 |
| `push` / `pop` | 5.7 each | 1 / 4 |
| `rep movsd` | 10.3 per dword | 3 |
| `rep stosd` | 4.3 per dword | 4 |
| `imul` / `mul` r32 | 4.4 | 13-42 |
| `div` r32 | 41 | 40 |

Under Windows the heartbeat shows 20-38 % of all cycles waiting for DDR3 read data (cache
misses) with the L2 off.

## Where the cycles go (ao486, 16 Nov 2026)

1. **No result forwarding.** `pipeline/read_mutex.v`: each instruction marks the registers
   (and EFLAGS, memory) it will write (`rd_req_*` -> `exe_mutex` / `wr_mutex`); the read
   stage waits until an in-flight writer of anything it reads has finished. A dependent
   instruction therefore waits for the previous one's write stage: about +1.3 cycles
   (mov chain 2.7 vs 1.4).
2. **Flags.** Independent flag-writing ALU instructions still cost 1.9 vs 1.4 for `mov`:
   apparently a flags interlock between consecutive flag writers (to be confirmed: which
   commands set `rd_req_eflags` / wait on `rd_mutex_busy_eflags`).
3. **Taken branches** restart the prefetch and decode: 9.6 cycles for `jmp short`.
4. **Loads / stores** go through the read / write stages and the data-cache hit path:
   4.5 / 3.9 cycles.

## Plan, in order of payoff per risk (for ao486, 16-17 Nov 2026)

1. **L2 cache** - done (checkpoints B / C, `docs/CHECKPOINTS.md`): attacks the 20-38 %
   memory wait directly, no CPU change.
2. **Branches redirected at decode** - done (ao486 patch 0021, checkpoint D): `jmp rel`,
   `call rel` and backward `jcc` are predicted taken and prefetch restarts at the target
   the cycle after decode; the write stage restarts it only on a misprediction.
   `jmp short` 9.6 -> 6.6 cycles, `call/ret` 12.1 -> 9.8. (JMP / CALL still flush the
   micro / read / execute stages at write: that is what ends their microcode sequence; the
   target instruction is already waiting in decode.)
3. ~~Flags interlock~~ - does not exist (the protected-mode bench: independent `add`s run
   at 1 cycle). The cost was the real-mode bench's operand-size prefixes. A cheaper prefix
   decode (prefix + opcode in one cycle) would help 16-bit code that uses 32-bit registers.
4. **Forwarding** from the execute result to the next instruction's execute operands for
   plain register ALU operands (not address calculation): the biggest win (~1 cycle per
   dependent instruction) and the riskiest - it touches the operand selection of every
   microcoded command, pipeline flushes and exceptions.
5. **Load / store hit path.** Traced (16 Nov 2026, cache hits): a load takes 5 serial cycles
   (wait for the older instruction - the active mutex -, TLB request, TLB -> dcache, dcache
   hit, read_done -> execute); a store 4 in the write stage (TLB, dcache request, dcache,
   done) with the next instruction waiting.
   - **Posted stores** - done (ao486 patch 0022, checkpoint E): the TLB reports a store done
     the cycle after it hands it to the dcache (registered; the same-cycle version was 5 %
     faster but missed timing by 0.98 ns). 32-bit PM bench: `mov [m],r` 4.2 -> 3.5,
     `push/pop` 5.8 -> 5.3, `rep movsd` 10.3 -> 9.3 / dword, `rep stosd` 4.3 -> 3.3; the
     whole bench 10 % fewer cycles.
   - **Our TLB + dcache** (checkpoint F): no write-allocate, no write-backs; loads 4.9 -> 4.7,
     stores 3.5 -> 3.2 (32-bit PM bench).
   - **Fast dcache hit** (patch 0026, checkpoint G): the TLB pre-reads the dcache set with the
     untranslated index (addr[11:4] is in the page offset) when it accepts a read; the
     translated request hits in the same cycle. Loads 4.7 -> 3.7, `add r,[m]` 5.5 -> 4.6,
     `add [m],r` 7.7 -> 6.7, `push/pop` 5.2 -> 4.7, `rep movsd` 9.2 -> 8.2 / dword; the bench
     387k -> 363k cycles. (The "load mutex" item turned out not to exist: see the PM results.)

Each step: the CPU tests in simulation (`sim/cpu_smoke` - removed with ao486 -, the FPU regression, a BIOS +
FreeDOS boot), `sim/cpu_bench` before / after, then a checkpoint bitstream for the board.

G + `OWN_MEMORY` (ao486's core with our whole memory unit: prefetcher, bus master, write
queue), 640x480, 17 Nov 2026: All 4, CPU 7 / 7, Disk 14 / 9 / 3 / 3, 2D 1 / 54 / 20 / 10, 3D 55 /
55 / 1 / 1 - correct (boots, runs) but ~25-30 % slower than G (CPU 10, 2D Square 71, 3D 65):
our prefetcher / bus master / write queue are slower than ao486's memory pipeline around our
TLB and caches. To look at before our core's performance work (core 1 and core 2 use this memory unit).

## Board results, 20-21 Nov 2026 (core 2, clean DOS TOPBENCH; CrystalMark 640x480x16, web server stopped)

| build | TOPBENCH | CrystalMark All | CPU single / multi | Disk SR / RR / SW / RW | 2D Text / Square / Circle / Image | 3D Title / Break / Wire / Poly |
|---|---|---|---|---|---|---|
| C2xa (committed da9a753) | 123 | - | 7 | - | Square 53 | - |
| C2y2 (return stack, 2 redirects, Jcc predictor) | 124 | 5 | 8 / 8 | 13 / 9 / 4 / 4 | 1 / 59 / 23 / 11 | 55 / 55 / 1 / 1 |
| C3a2 (+ loads past stores, fast stores, 2-micro-op MOVS, write-done fix; framebuffer uncached in L1; blitter present, old driver) | **131** | 5 | 8 / 8 | 13 / 9 / 4 / 4 | 1 / 54 / 23 / 12 | 56 / 56 / 1 / 1 |

3D screen savers: 2-3 frames per second on C2y2.

## Board results, 23-24 Nov 2026 (C3s builds; same Windows install, 640x480x16)

The CPU 12 -> 10 and disk random read 19 -> 1 drop (task #38 / #37) was bisected over the C3s builds: every build gives 12 / 12 and RR 19 after a fresh boot; the low scores came after a full CrystalMark run (2D and 3D run first) in that Windows session - something left behind by the 2D / 3D tests slows the CPU and disk afterwards. **Cause (heartbeat IQ, 24 Nov): the timer interrupt goes from 18.2 Hz to ~1000 Hz** (IQ ~70 -> ~1110 per second, vector 50h) from the 2D / 3D tests on and stays there after CrystalMark is closed - a `timeBeginPeriod(1)` that Windows 95 never undoes. ~1000 extra interrupts per second cost ~17 % CPU (~8,000 cycles per tick). Benchmark rule: CPU and disk only from a fresh boot (or before 2D / 3D). "-" = not run.

| build | changes over the previous row | TOPBENCH | CPU single / multi | Disk SR / RR / SW / RW | 2D Text / Square / Circle / Image | 3D Title / Break / Wire / Poly |
|---|---|---|---|---|---|---|
| C3s2 | HLT fix, task 32, C9 indirect prediction, d_evw (+ logo BIOS) | 173 | 12 / 12 (23 and 24 Nov) | - | - | - |
| C3s2k | C3s2 + stack engine (Windows config invalid) | 173 | - | - | - | - |
| C3s3 | + gamepad (game port 201h, pad keys) | - | 12 / 12 | 59 / 19 / 40 / 11 | - | - |
| C3s4 | + LEDs for a pad, pad on either port, USB diagnostics 204h-207h | - | 12 / 12 | 61 / 19 / 44 / 11 | - | - |
| C3s5 | + cpu_io: 200h-207h reach the bus | - | 12 / 12 | 61 / 19 / 44 / 11 | - | - |
| C3s6 (1st, full suite) | + #34 fast prefetch restart, pad reports committed whole | 173-174 | **10 / 10** (then twice more, CPU only, in the same Windows session) | 54 / **1** / 42 / 11 | 1 / 75 / 31 / 15 | 63 / 63 / 1 / 1 |
| C3s6 (2nd, fresh boot, CPU + disk only) | | - | 12 / 12 | 61 / 19 / 43 / 10 | - | - |
| C3s6 (3rd, full suite after the 2nd) | | - | 10 / 10 (also after closing and reopening CrystalMark) | 36 / 38 / 22 / 12 | 1 / 77 / 32 / 16 | 63 / 63 / 1 / 1 |
| C3t1 (24 Nov: video clocks, SD 25 MHz, settings flash; clean driver, new BIOS) | 640x480x16, unless noted | - | - | 64 / 19 / 44 / 12 | - | 63 / 63 / 1 / 1 (**1024x768: 13 / 13 / 1 / 1** - the 3D scenes scale with the window: compare only at the same resolution) |

| C4c (2 Dec: pipelined x87 phases 2-4, d5bda96 without the fast FST; JTAG) | full suite, **CrystalMark All 8** | - | 13 / 13 | 61 / 18 / 43 / 11 | 1 / 66 / 28 / 14 | 67 / 68 / 1 / 1 |
| C4e (3 Dec: + fast FST, m32 at the start, FPU result forwarding, a3d33b9; timing -2 ps, JTAG) | | - | 13 / 13 | 61 / 18 / 42 / 11 | 1 / 66 / 28 / 14 | **70 / 70** / 1 / 1 |
| C4i (3 Dec: + memory pipeline M2, one-step RET, VGA latch fixes, 4f0c850; the board build, JTAG) | | 181 | 15 / 15 | 62 / 19 / 45 / 12 | 1 / 70 / 29 / 17 | 72 / 72 / 1 / 1 |
| D3 (4 Dec: C4i with LiteDRAM in place of the MIG - DDR3_LITE, docs/DDR3.md; JTAG) | DDR3 controller (C4i = All 9 too: the gain over C4e is C4i's) | **184** | **15 / 15** | 62 / 19 / **46 / 12** | 1 / **71 / 30 / 17** | **72 / 72** / 1 / 1 |
| E1 (4 Dec: D3 + the memory pipe, MEMPIPE MEMPIPE_PORT with step 3, docs/MEMPIPE.md; JTAG) | Winamp 48 kHz without skips; TOPBENCH -1 % against D3, Disk SW 46 -> 42 (to look at) | 181 / 182 | 15 / 15 | **65 / 20** / 42 / 12 | 1 / 71 / 30 / 17 | **73 / 73** / 1 / 1 |
| E2 (4 Dec: E1 + the pipe's fast read-modify-write and store forwarding; JTAG) | TOPBENCH only (MemTest 92, MemEA 30, Opcodes 35, VidMem 113-116, 3D 28-29 us) | 185 | - | - | - | - |
| E3b (5 Dec: E2 + slow loads straight to the old read port, 4b65cd1, ExtraTimingOpt placement; JTAG) | full suite, CrystalMark Retro 2.1.0 All 9 | **187** | 15 / 15 | 62 / 20 / **47** / 12 | 1 / **75 / 31 / 18** | 73 / 73 / 1 / 1 |
| F1 (5 Dec: E6b + `opt_design -resynth_area`, -1,131 LUTs; JTAG) | full suite, CrystalMark Retro 2.1.0 All 9 (the 2D test once took a #GP in GDI.EXE, then passed repeatedly - see KNOWN_ISSUES) | **191** | 15 / 15 | 62 / 20 / 47 / 12 | 1 / 72 / 32 / 18 | 73 / 74 / 1 / 1 |
| G2 (5 Dec: area work - 53,946 LUTs after routing, -3,787 vs E6b; JTAG) | Windows and DOS fine; Doom `-timedemo demo3` 3863 gametics in 4858 realtics (G1: 4859) | **191** | | | | |
| G9 (5-6 Dec: G6 + page-flip fix, H3 8-bit DAC read-back, items 5-7: 52,116 LUTs after routing; JTAG) | full suite, CrystalMark Retro 2.1.0 All 9 | - | 15 / 15 | 59 / 19 / 47 / 12 | 1 / 70 / 32 / 17 | **74 / 74** / 1 / 1 |
| G10 (6 Dec: G9 + FPU items 1 and 2, 51,811 LUTs after routing; JTAG) | full suite; Quake `timedemo demo1` 7.6 fps (as G6) | - | 15 / 15 | 61 / 19 / 45 / 12 | 1 / 71 / 31 / 17 | 73 / 74 / 1 / 1 |
| **T55c** (6 Dec: G10 at **55.6 MHz** - `DEFINES=SYS55`, the 55 MHz path cuts; WNS +0.009 ns, WHS +0.051 ns, 51,658 LUTs; flash) | Doom `-timedemo demo3` 3863 gametics in **4340** realtics (31.2 fps, G2 4858: +11.9 %); Phil's Computer Lab Doom 25.2 -> **28.15 fps**, Quake 7.6 -> **8.4 fps**; music and network fine (download 260 KB/s) | **209** | **17 / 17** | **69 / 21 / 49** / 11 | 1 / **81 / 35 / 20** | **76 / 76** / 1 / 1 |

## CrystalMark Retro 2.1.0, core 3 (640x480x16, 128 MB)

Compare only rows of the same Windows: Windows 98 SE and Windows 95 OSR2 score differently on the same board (2D
Image 60 vs 34 at 90 MHz) - the OS's own drawing and timer paths, not the hardware.

| date | build (clock) | Windows | All | CPU single / multi | Disk SR / RR / SW / RW | 2D Text / Square / Circle / Image | 3D Title / Break / Wire / Poly |
|---|---|---|---|---|---|---|---|
| 9 Dec | C3k1 (80 MHz) | 95 OSR2 | - | 32 / 32 | 87 / 1 / 58 / 13 (RR: the test ran behind the VGA splash) | 1 / 99 / 44 / 29 | 86 / 86 / - / - |
| 9 Dec | C3k2 (80 MHz, driver reinstalled) | 95 OSR2 | 15 | 32 / 32 | 93 / 27 / 62 / 14 | 1 / 103 / 46 / 30 | 86 / 86 / - / - |
| 10 Dec | c90 build (90 MHz, the first 90 MHz run) | 95 OSR2 | 16 | 36 / 36 | 105 / 30 / 62 / 14 | 1 / 113 / 52 / 33 | 88 / 88 / 1 / 1 |
| 11 Dec | ck_T85c (90 MHz) | 98 SE | 18 | 37 / 37 | 104 / 33 / 86 / 24 | 2 / 144 / 63 / 60 | 94 / 94 / 1 / 1 |
| 14 Dec | ck_DD3a (90 MHz, not a fresh boot; DirectDraw D3 hardware, 16 MB video memory, CD audio; driver with DirectDraw D1-D5) | 95 OSR2 | 15 | 32 / 32 | 99 / 27 / 63 / 14 | **2 / 125 / 52 / 33** | 88 / 88 / 1 / 1 |
| 14 Dec | ck_DD3a (90 MHz, fresh boot; driver with system-memory blits) | 95 OSR2 | 16 | 36 / 36 | 102 / 29 / 58 / 14 | 2 / 115 / 50 / 34 | 88 / 88 / 1 / 1 |
| 14 Dec | ck_DD3a (same session, 2D only, after DDTEST) | 95 OSR2 | - | - | - | 2 / 124 / 50 / 34 | - |
| 23 Dec | ck_HOLDB (90 MHz, stores no longer stop all fetching, x87 store fix; **1024x768x16**) | 95 OSR2 | **17** | **39 / 39** | 103 / 29 / 71 / 14 | 2 / 124 / 54 / 33 | 75 / 76 / 1 / 1 |
| 23 Dec | ck_CALLA (90 MHz: ck_HOLDB + predicted pointer calls only; CPU test only) | 95 OSR2 | - | **49** | - | - | - |
| 23 Dec | ck_LINEA (90 MHz: ck_HOLDB + predicted pointer calls, whole cache lines at once, L2 fetch-ahead; **1024x768x16**) | 95 OSR2 | **19** | **49 / 49** | 104 / 32 / 73 / 15 | 2 / 126 / 56 / 40 | 78 / 78 / 1 / 1 |
| 24 Dec | ck_M100U (**100 MHz**, the first 100 MHz run; ck_CALLA's CPU + data segment limit check, no whole-line reads; no Sound Blaster / network card; **1024x768x16**) | 95 OSR2 | **21** | **55 / 55** | 116 / 35 / 68 / 17 | 2 / 167 / 61 / 45 | 82 / 82 / 1 / 1 |
| 26 Dec | ck_M100A3 (**100 MHz**, ck_M100U + **Sound Blaster and network card**; no CD audio; **1024x768x16**) | 95 OSR2 | **20** | **54 / 54** | 114 / 33 / 67 / 15 | 2 / 148 / 64 / 41 | 80 / 80 / 1 / 1 |
| 26 Dec | ck_M100B4 (**100 MHz**, ck_M100A3 + CPU and DDR3 controller on **one clock** (DDR1CLK), L2 double-read fix; **1024x768x16**) | 95 OSR2 | **20** | **54 / 54** | 116 / 34 / 68 / 15 | 2 / 147 / 56 / 41 | 80 / 80 / 1 / 1 |
| 26 Dec | ck_M100B4, second run, **640x480x16** | 95 OSR2 | **21** | **55 / 55** | 117 / 33 / 72 / 15 | 2 / 157 / 64 / 44 | 92 / 92 / 1 / 1 |
| 26 Dec | ck_M100B4, 2D test alone run again, **1024x768x16** | 95 OSR2 | – | – | – | 2 / 133 / 59 / 41 | – |
| 26 Dec | ck_M100L2 (**100 MHz**, ck_M100B4 + CD audio, floppy drive and controller, new SD card reader; BIOS 0.2.5; **1024x768x16**) | 95 OSR2 | **20** | **54 / 54** | 116 / 32 / 82 / 15 | 2 / 132 / 60 / 41 | 80 / 80 / 1 / 1 |

ck_DD3a from a fresh boot matches the first 90 MHz Windows 95 run (10 Dec): CPU 36 / 36, All 16, the rest within
run-to-run noise (Square 113 / 115 / 124 / 125, Image 33 / 34). The earlier 32 / 32 run came after other programs had left
Windows' 1 kHz timer on (~11 % here, see above) - no regression. Run CrystalMark first after boot.

ck_HOLDB against ck_DD3a (fresh boot): CPU 36 -> 39 (+8 %) at the same clock, from the fetch-hold fix (docs/CPI_PROFILE.md).
The run was at 1024x768, the others at 640x480: do not compare its 2D and 3D columns (75 against 88 for 3D is not known to
be a regression) or its All with the rows above; a 640x480 run is still to be made.

ck_LINEA against ck_HOLDB (both 1024x768x16): All 17 -> 19, CPU 39 -> 49 (+26 %), 2D Image 33 -> 40 (+21 %), 3D 75 / 76 -> 78 / 78,
the rest within a few points, at the same clock. Three changes came in together; ck_CALLA separates them.

ck_CALLA (ck_HOLDB + the predicted pointer calls, without the two memory changes): CPU 49, as ck_LINEA, so the whole CPU
gain is the pointer calls'. The DOS games gain from the memory changes (whole cache lines at once, L2 fetch-ahead), ck_CALLA ->
ck_LINEA: PC Player 19.5 -> 21.4 (+9.7 %), Quake 14.7 -> 15.7 (+6.8 %), Doom 46.59 -> 48.53 (+4.2 %), 3DBench 87.7 -> 89.2
(+1.7 %). ck_LINEA had two blue screens and one freeze under Windows 95 (cause not known yet); ck_CALLA had none in 8 restarts.

ck_M100U against ck_LINEA (both 1024x768x16), 90 -> 100 MHz (+11 %): CPU 49 -> 55 (+12 %), All 19 -> 21, disk sequential read
104 -> 116 (+12 %; the SD clock is the CPU clock / 4, 22.5 -> 25 MHz), 2D Square 126 -> 167, Image 40 -> 45, 3D 78 -> 82 (+5 %);
sequential write is lower, 73 -> 68. One run each. Not only the clock differs: ck_M100U reads cache lines a word at a time (as
ck_CALLA), has the limit check and the 100 MHz pipeline changes, and leaves out the Sound Blaster and the network card.

ck_M100A3 (ck_M100U with the Sound Blaster and the network card back) against ck_M100U: All 21 -> 20, CPU 55 -> 54, 2D Square
167 -> 148, Image 45 -> 41, 3D 82 -> 80; one run each, the cause of the small loss not looked into. DOS programs against ck_LINEA
(90 MHz, the best before): TOPBENCH 425 -> 470 (+10.6 %), 3DBench 89.2 -> 95.5 (+7.1 %), PC Player 21.4 -> 22.5 (+5.1 %), Doom 48.53 ->
49.96 (+2.9 %), Quake 15.7 -> 16.8 (+7.0 %) - without ck_LINEA's whole cache lines at once, which are off at 100 MHz.

ck_M100B4 (one clock for the CPU and the DDR3 controller, a DDR3 read ~6 clocks shorter, no line read twice) against ck_M100A3:
PC Player 22.5 -> 22.8 (+1.3 %), Quake 16.8 -> 17.0 (+1.2 %), Doom 49.96 -> 50.36 (+0.8 %), TOPBENCH 470 -> 471 and 3DBench 95.5 ->
95.6 (the same); CrystalMark the same but for 2D Circle, 64 -> 56, and 59 in a second run at 1024x768 (Square 147, then 133: 2D varies by
about 10 % from run to run, so no clear change). One run each. As simulated: DDR3-bound loops -4
to -13 % clocks, game-style rendering -0.3 %.

## Quake (DOS) on the board

| Date | Build | Mode | `timedemo demo1` |
|---|---|---|---|
| 6 Dec 2026 | G10 (G9 + FPU items 1 and 2; JTAG) | 320x200 | **7.6 fps** (360x480 also runs fine) |
| 6 Dec 2026 | the build before G9 (from flash: G6) | 320x200 | 7.6 fps - the same: G7-G10's area work (FPU items included) costs no speed, as the simulations' identical cycle counts said |
| 6 Dec 2026 | T55c (55.6 MHz; Phil's Computer Lab suite) | 320x200 | **8.4 fps** (+10.5 % - the clock's 11 %, nearly all of it) |
| 11 Dec 2026 | ck_T85c (90 MHz; Phil's Computer Lab suite) | 320x200 | **14.5 fps** |
| 14 Dec 2026 | ck_DD3a (90 MHz; DirectDraw hardware, 16 MB video memory, CD audio) | 320x200 | 14.5 fps - the same |
| 23 Dec 2026 | ck_HOLDB (90 MHz; stores no longer stop all fetching, x87 store fix) | 320x200 | **14.7 fps** (+1.4 %) |
| 23 Dec 2026 | ck_CALLA (90 MHz; ck_HOLDB + predicted pointer calls only) | 320x200 | **14.7 fps** (as ck_HOLDB) |
| 23 Dec 2026 | ck_LINEA (90 MHz; + predicted pointer calls, whole cache lines at once, L2 fetch-ahead) | 320x200 | **15.7 fps** (+6.8 %) |
| 26 Dec 2026 | ck_M100A3 (**100 MHz**; Sound Blaster + network card; no whole-line reads) | 320x200 | **16.8 fps** (+7.0 % over ck_LINEA) |
| 26 Dec 2026 | ck_M100B4 (**100 MHz**; + CPU and DDR3 controller on one clock, L2 double-read fix) | 320x200 | **17.0 fps** (+1.2 %) |
| 26 Dec 2026 | ck_M100B4 | **640x480** | **4.7 fps** |

## Core 2: optimizations to come back to (20 Nov 2026)

In progress / planned, in order: branch costs (return-address stack, 2 redirects in flight, Jcc predictor - done in
simulation, C2y), then load overlap (an A/M split), store-to-load forwarding, `rep stosd` at 2 cycles; maybe a
clock-speed + FPU-shrink project (also frees room for the 2D accelerator).

**Write path (parked, to review if we want to squeeze more).** The L1 dcache is write-through, no write-allocate;
stores are posted into a 4-entry in-order write buffer (`link_writeburst`) and drain to the L2. Costs today (MEMBENCH,
board): store 2.0 (same line) / 4.7 (new line), `rep stosd` 3.1 per dword, DDR3 load miss ~35. Estimates, not measured:

| change | helps | rough gain |
|---|---|---|
| load misses bypass queued writes (no address overlap) - today the bus serves the whole buffer first and the dcache counts as busy until it is empty | mixed store / miss code: Windows, GDI, compilers | ~2-5 % overall |
| store-to-load forwarding from the buffer / W | stack frames, locals, `[bp+n]` | ~1-3 % |
| merging write buffer (same-line writes as one burst) | `rep stosd` / `rep movsd`, framebuffer fills | 0-2 % CPU, maybe 10-20 % on 2D fill / copy |
| write-back dcache | all store traffic | ~5-10 % store-heavy; big job, reopens DMA snooping |

All three of the first rows together: TOPBENCH 123 -> perhaps 128-133. First step if we pick it up: count, in the
Windows-boot simulation, the cycles loads spend waiting behind queued writes, to rank these with a real number.

## The "G 10 / 71 / 65" CrystalMark run is not reproducible (20 Nov 2026)

The CrystalMark numbers recorded for G on 17 Nov (CPU 10, 2D 1 / 71 / 24 / 14, 3D 65 / 65; the user's photo at
16:06) do not come back on any build from that day, with either BIOS: D (Bochs BIOS) 2D 1 / 37 / 15 / 7, 3D 45 / 46;
F (Bochs BIOS) 1 / 51 / 18 / 9, 50 / 51; G (ours) CPU 7, 1 / 54 / 19 / 10, 53 / 55. TOPBENCH is unchanged since then
(G 119 both days; E 113, F 111 today). The debug UART traffic, the A20 writes (port 92h bursts only at DOS
boot / exit) and the driver logs (mode changes only) cost nothing measurable. So the difference is outside the
hardware and the BIOS - most likely the Windows install as it was then (drivers installed or changed since: the
mini-VDD, display driver revisions, network, sound). Not bisected; today's numbers are the baseline.

## MEMBENCH on the board (DOS, tools/membench)

`MEMBENCH.COM` (tools/membench/gen.py): 32-bit protected-mode loops timed with PIT channel 2, cycles per
unit at 50 MHz, fastest of 3, loop overhead subtracted; each test with the screen in text mode and with
ASVGA 640x480x16 on (the scanout reading DDR3). Plain DOS only. Board runs, 20 Nov 2026 (text mode;
640x480x16 gave the same within 0.2 everywhere - the scanout costs the CPU nothing measurable):

| test | core 2 C2u | core 2 C2w | **G** (ao486 core + memory pipeline) | simulation (C2u) |
|---|---|---|---|---|
| LFB store | 5.6 | 4.7 | 7.4 | 5.9 |
| LFB rep stosd (per dword) | 6.0 | **3.1** | 3.0 | 6.3 |
| LFB load | 13.3 | 12.5 | 13.3 | 14.2 |
| RAM load, new line (DDR3) | 35.7 | 35.1 | 35.7 | 37.0 |
| RAM load, same line | 3.8 | 3.8 | 3.8 | 3.7 |
| RAM store, new line / same line | 5.6 / 2.0 | 4.7 / 2.0 | 7.5 / 2.9 | 5.6 / - |
| RAM rep stosd | 6.0 | 3.1 | 3.0 | - |
| RAM rep movsd / RAM->LFB rep movsd | 17.2 / 17.1 | 16.2 / 16.2 | 15.2 / 15.1 | 17.9 / - |
| code 2 KB block / 16 KB block (add r,r) | 1.0 / 0.9 | 1.0 / 0.9 | 2.9 / 2.8 | - |

The board matches the simulation; code beyond the L1 streams at full speed. **G is no faster than core 2 on any of
these** (core 2 is faster on stores, 4.7 vs 7.4, and on simple code, 1.0 vs 2.9 cycles per add) - yet G scored CPU 10 /
2D 71 against core 2's 7 / 53. So the gap is in something these loops do not cover (taken branches / prefetch
restarts, code and data together, I/O, real-mode prefixes...). TOPBENCH on G (20 Nov 2026, today's BIOSes): 119.

## TOPBENCH (DOS)

| Checkpoint | Score |
|---|---|
| E (posted stores) | 103 |
| G (our memory unit, fast dcache hit) | **119** (+16 %, 17 Nov 2026) |
| H2-noFPU + DEBUG_SNAP (**our own core**, core 1, sequential, no FPU) | 104 (18 Nov 2026; MS-DOS mode) |
| H + FPU (core 1), **pipelining steps** (decode overlap, folded finish, direct ALU operands, code translation kept across jumps, early branch restart; `H_fpu_pipe.bit`) | **115** (18 Nov 2026) |
| + memory unit FAST_READ (loads a cycle faster; `H_fpu_mem1_HmA.bit`) | **125** (18 Nov 2026; a 486DX2-50 on TOPBENCH's list) |
| **Core 2** (staged pipeline, before the C6 speed work; `C2r_nmfix.bit`, DEBUG_SNAP) | **113** (19 Nov 2026) |
| Core 2 + C6: timing headroom, REP string fast path, AGU forwarding, wider fast-length table (`C2w_repfast.bit`) | **115** (20 Nov 2026) |
| Core 2 + C6: loads requested in the address cycle, stack engine, ESP forwarding (`C2x_loads_stack.bit`) | **123** (20 Nov 2026, **clean DOS** - Shift+F5) |
| D (ao486 + branch prediction), today, clean DOS, Bochs BIOS | 108 (20 Nov 2026) |
| Core 2 C2xa = C2x with the stack engine off (the committed default) | **123** (20 Nov 2026, clean DOS) |
| C3s2-C3s6 (23-24 Nov 2026) | 173 |
| C4c (2 Dec 2026, pipelined x87; the PIT exact since C3u0 - the old one ran ~5 % slow, so earlier scores read ~5 % high: 173 / 1.05 = 165) | **165** |
| C4i (3 Dec 2026, memory pipeline M2, one-step RET) | **181** |
| D3 (4 Dec 2026: C4i with LiteDRAM in place of the MIG, docs/DDR3.md; +1.7 % over C4i) | **184** |
| E1 (4 Dec 2026: D3 + the memory pipe, step 2b + 3) | 181 / 182 |
| E2 (4 Dec 2026: E1 + fast read-modify-write, store forwarding in the pipe) | 185 |
| E3b (5 Dec 2026: E2 + slow loads without a check cycle, 4b65cd1) | **187**; **191** in clean DOS (Shift+F5) |
| E4f (5 Dec 2026: E3b + forwarding in A, the task switch's shared TSS adder; release build, no PROFILE / UART_KBD) | **191** (clean DOS; the forward helps protected mode only - real mode unchanged in simulation too) |
| C3k8 (10 Dec 2026, 85 MHz; VGA read buffer + write path) | **401** (3DBench 1.0c 79.8) |
| ck_T85c (11 Dec 2026, 90 MHz) | **425** (3DBench 1.0c 85.8; Doom high detail, Phil's lab, 45.1 fps; PC Player 19.3; subtests not recorded) |
| ck_DD3a (14 Dec 2026, 90 MHz; DirectDraw hardware, 16 MB video memory, CD audio) | 419, 418 (MemTest 38, MemEA 17, Opcodes 14, VidMem 50, 3DGames 15, total 134 us); 3DBench 1.0c **86.1**; Doom high detail, Phil's lab, 44.81 fps; PC Player 19.3; Quake timedemo 14.5 (same as T85c) |
| ck_HOLDB (23 Dec 2026, 90 MHz; stores no longer stop all fetching, x87 store fix) | **424** (3DBench 1.0c **87.7**; Doom high detail, Phil's lab, **46.1 fps**; Quake timedemo **14.7 fps**) |
| ck_CALLA (23 Dec 2026, 90 MHz; ck_HOLDB + predicted pointer calls only) | - (3DBench 1.0c **87.7**; PC Player **19.5 fps**; Doom high detail, Phil's lab, **46.59 fps**; Quake timedemo **14.7 fps**) |
| ck_LINEA (23 Dec 2026, 90 MHz; + predicted pointer calls, whole cache lines at once, L2 fetch-ahead) | **425** (MemTest 38, MemEA 13, Opcodes 12, VidMem 49, 3DGames 14, total 126 us; 3DBench 1.0c **89.2**; PC Player **21.4 fps**; Doom high detail, Phil's lab, **48.53 fps**; Quake timedemo **15.7 fps**) |
| ck_M100A3 (26 Dec 2026, **100 MHz**; Sound Blaster + network card; no whole-line reads) | **470** (subtests not recorded; 3DBench 1.0c **95.5**; PC Player **22.5 fps**; Doom high detail, Phil's lab, **49.96 fps**; Quake timedemo **16.8 fps**) |
| ck_M100B4 (26 Dec 2026, **100 MHz**; + CPU and DDR3 controller on one clock, L2 double-read fix) | **471** (subtests not recorded; 3DBench 1.0c **95.6**; PC Player **22.8 fps**; Doom high detail, Phil's lab, **50.36 fps**; Quake timedemo **17.0 fps**, 640x480 4.7 fps) |

**Method matters (20 Nov 2026):** TOPBENCH numbers before this line were mostly taken in a Windows DOS box with
FrontPage's Personal Web Server running in the background (it cost Windows ~30%, CrystalMark included). From now on:
clean DOS (Shift+F5), web server stopped for Windows runs.

CrystalMark CPU on `H_fpu_mem1_HmA.bit` (core 1): **9 / 9** (= C and unmodified ao486; G 7 / 7).

CrystalMark Retro on **core 2 + C6 (REP fast path, AGU forwarding, headroom)** (`C2w_repfast.bit`, 640x480 16 bit,
20 Nov 2026): All 5; CPU 7 / 7; Disk 14 / 9 / 4 / 4; 2D Text 1 / Square 53 / Circle 21 / Image 10; 3D Title 50 / Break 49 /
WireFrame 1 / Polygon 1. (`rep stosd` halved on MEMBENCH, but 2D barely moved: the 2D tests are not bound by the core's
string speed - fits the G vs OWN_MEMORY gap being elsewhere.)

CrystalMark Retro on **core 2 with the PIC fix** (`C2u_picfix.bit`, 640x480 16 bit, 20 Nov 2026) - **the first
complete run on our own core**: All 4; CPU Single / Multi **7 / 7**; Disk Seq Read 13 / Rand Read 9 / Seq Write 4 /
Rand Write 3; 2D Text 1 / Square 52 / Circle 20 / Image 10; 3D Title 48 / Break 48 / WireFrame 1 / Polygon 1.

CrystalMark Retro on **core 2** (`C2t_x87pf_picdbg.bit`: x87 page-fault fix + PIC_DBG, 640x480 16 bit, 19 Nov 2026):
Disk Seq Read 13 / Rand Read 9 / Seq Write 24 / Rand Write - (stuck), 2D Text 1 / Square 52 / Circle 18 /
Image 10, 3D Title 49 / Break 49 / WireFrame 1 / Polygon 1, CPU Single / Multi - (stuck at 1/6). Both
stalls: the PIC race (IRQ 0 left in service, Windows' time stopped; fixed in pic.v, C2u) - the
benchmarks time themselves and never end.

CrystalMark Retro on `H_fpu_pipe.bit` (core 1, 640x480 16 bit): 2D Text 1 / Square 53 / Circle 19 / Image 11 (G: 1 / 54 / 20 / 10;
our core before pipelining: 1 / 34 / 13 / 8), 3D Title 47 / Break 47 (G 55 / 55; before: 30 / 30). The CPU and disk tests
did not finish in the first runs (the timer interrupt stopped); on a fresh boot of the IRQ_DBG
build the CPU test finished: **CPU Single / Multi 8 / 8** (G: 7 / 7; **unmodified ao486: 9 / 9**,
Disk 14 / 5 / 4 / 4, 2D 1 / 54 / 21 / 10, 3D 31 / 49). The disk test finished too on that boot:
**Disk 17 / 9 / 4 / 3** (G 14 / 9 / 3 / 3). The earlier hangs (timer stopped) came after a stopped
disk test; a fresh boot ran CPU and disk through.

CrystalMark Retro, all on the board at 640x480 16 bit (user's runs, 17-18 Nov 2026):

| | ao486 unmodified | C | **G** | G + OWN_MEMORY | core 1 (pipeline build) |
|---|---|---|---|---|---|
| CPU Single / Multi | 9 / 9 | 9 / 9 | **10 / 10** | 7 / 7 | 8 / 8 (9 / 9 with FAST_READ) |
| Disk SR / RR / SW / RW | 14 / 5 / 4 / 4 | 16 / 9 / 4 / 3 | 14 / 5 / 4 / 3 | 14 / 9 / 3 / 3 | 17 / 9 / 4 / 3 |
| 2D Text / Square / Circle / Image | 1 / 54 / 21 / 10 | 1 / 57 / 23 / 10 | **1 / 71 / 24 / 14** | 1 / 54 / 20 / 10 | 1 / 53 / 19 / 11 |
| 3D Title / Break | 31 / 49 | 62 / 63 | **65 / 65** | 55 / 55 | 47 / 47 |

G is the best: ao486's own memory pipeline (prefetch, bus master) around our TLB / dcache / icache.
Swapping in **our whole memory unit** (`OWN_MEMORY`: our prefetcher, bus master and write queue) costs
G 10 -> 7 CPU and 71 -> 54 2D - and our core (core 1 then, core 2 now) runs on that unit. So the memory-side lever for our core
is cpu_memory.v's prefetcher / bus master / write queue (the path to the L2 / DDR3 and the code
fill), more than the TLB / dcache hit path. (An earlier version of this table called the
G + OWN_MEMORY column "G".) G lost 2 CPU points to unmodified ao486 when our
TLB / caches went in, and our core runs on our whole memory unit (25-30 % slower than ao486's
pipeline around the same caches, see above): the memory side is the other lever, next to the core.

Core 1, sim/cpu_bench (32-bit PM, cycles per instruction), before -> after the pipelining steps (18 Nov 2026): add r,r 4.3 -> 1.6,
mov 2.3 -> 1.6, inc 3.3 -> 1.5, load 6.5 -> 4.6, store 5.4 -> 3.8, push/pop 6.6 -> 4.7, jmp short 9.6 -> 5.7,
call/ret 12.7 -> 8.6, add [m],r 10.8 -> 8.7.

## 55.6 MHz (T55c, 6 Dec 2026)

`DEFINES=SYS55` runs the system clock at 55.6 MHz (CLKOUT1 /18 at VCO 1000 MHz) and everything that counts
time follows it (as SYS60); Ethernet takes its 25 MHz from CLKOUT3 /40 (`SYS_CLK25`). G10 itself at 55.6 MHz
(F55) failed by 0.96 ns on 1,358 paths; three rounds of cuts met it:

| path | cut |
|---|---|
| early load: the address-overlap compares in P's and A's early-load decision | the decision without the compares on the address still being added (a load right behind a store in X goes a cycle later) |
| length decoder -> fetch EIP | the fetch EIP kept as base + pending length (q_bs + q_pl), added from registers |
| length decoder -> second immediate | ENTER / far JMP / far CALL have no ModR/M: imm2 found from the opcode position |
| ENTER loop limits | registered from d_imm2 |
| TLB linear-address select | one select after the state decision |
| FPU write-back data, FXTRACT exponent | the pre-G10 write select; both exponent candidates in parallel |
| DDR3 bridge write-combine overlap | compare against a registered line - 1 |
| video/CPU memory mux grant | without the CPU side's late request: after a video turn the CPU side has the next one; an unused turn passes back a cycle later |

Cycle cost: the pm, mem and fpu benchmarks are cycle-identical; the MP3 decoder +2.7 % cycles (early loads
behind stores). On the board every benchmark gained 10-18 % (the table above): the games got the clock's 11 %
nearly whole.
