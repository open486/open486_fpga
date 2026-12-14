# Core 3 study: an 8-stage in-order pipeline

Status: study, started 6 Dec 2026. No code yet. Decision (6 Dec): after the store-then-load work (LDSPEC, T59d / T59e)
the next large step is a core built around a longer pipeline, so that loads, stores and memory-operand ALU operations
run one per cycle. Core 2 stays the shipping core until core 3 passes everything core 2 does (the same way core 2
replaced core 1, docs/CORE2_DESIGN.md).

Outside ideas: TetriumSX (an integer-only i486SX-class core, 69 MHz on MiSTer, 3DBench 108 against our ~54) is used for
**ideas only - no code**, by its published description. Nothing in this study depends on its source.

## 1. Why: what core 2's shape costs

Core 2 is F, D1, D2, A, X, W with the memory pipe (`cpu_mpipe`, P1 accept / P2 check) beside A..W, not in line:

```
F   fetch, BTB (ways A / B / RET), queue
D1  length and prefixes; D2: decode -> micro-op or microcode entry
A   register read, address add (segment + base + index*scale + disp), limit check, load request into the memory pipe
X   ALU / shifter / branch resolve; load data arrives here (or X waits: x_ldw)
W   register / flag write, store request into the memory pipe (at commit), faults, retire
```

Cycles today (cpu_bench pm, steady loops, 6 Dec, T59c): `mov r,[m]` 1.5, `mov [m],r` 2.5, `add r,[m]` 2.3,
`add [m],r` 4.1, `push/pop` 2.3, `jmp short` 5.0, `div r32` 73; register ALU 0.7-1.2. The MP3 decoder benchmark (Winamp's
Huffman code) spends about a third of its cycles in memory operations above one cycle each (docs/MEMPIPE.md).

The structural problem: a load's address is computed, checked and sent to memory in **one** stage (A), and whether A
(and therefore D and fetch) may advance depends on that work's results in the same cycle. Every attempt at one load or
store per cycle put a computed value in front of a stage's advance:

| attempt | path that failed |
|---|---|
| C3r2 / C7 load data to X in its arrival cycle | read data -> X's operand mux (-0.48 ns), read_done in a_rdy (-1.36 ns) |
| E4t early load | address adder -> overlap compare -> A ready (-2.1 ns) |
| C12 store buffer | decode / W -> TLB (-0.74 ns at 50 MHz; never on the board) |
| T55 (55.6 MHz) | adder -> ovl -> a_adv -> d_take -> D / fetch (~1 ns): the compare was taken out, costing MP3 +2.4 % |
| T59 (58.8 MHz) | TLB state -> dcache write data, forwarding -> a_lin -> ovl -> TLB request, REP MOVSB decision ... |
| LDSPEC (T59d) | puts the T55 compare back as a flag + refetch: meets 58.8 MHz by 1 ps |

Each fix moved the critical path one step. The chip is 97 % full by slices, so congestion adds routing delay on top.

## 2. The idea: give each step its own stage

```
F    fetch block (16 bytes) from the icache; BTB / return stack / direction predictor -> next fetch address
D1   instruction boundaries, prefixes, queue alignment (today's length decoder)
D2   decode -> one micro-op, or a microcode entry (the sequencer runs here, one micro-op a cycle)
A1   register read (+ forwarding), segment base, base + index*scale + displacement (carry-save, 3 inputs)
A2   final address add (linear), limit check; dcache set read and TLB set read start (memory pipe P1)
M    tag / page compare (P2), load data out and aligned; store-queue check on registered addresses
E    ALU / shifter / mul-div start / branch resolve, with the loaded operand (load-op in one pass)
W    register / flag write, store into the store queue (posted), faults and interrupts (precise), retire
```

What changes against core 2:

- **Address, memory, execute are three stages.** A load's data is ready at the end of M, so an ALU op with a memory
  operand (`add r,[m]`) or a plain load issues every cycle. A read-modify-write (`add [m],r`) is one pass too: the load
  in M, the ALU in E, the store queued in W.
- **No stage's advance depends on a value computed in the same cycle.** This is the rule that core 2 could not follow.
  Hazards are decided from registers: the load-store overlap check runs in M on the registered linear address against
  the store queue's registered addresses; a miss or a conflict found in M becomes a **registered** hold for the next
  cycle, with a one-entry skid register at the stage boundaries that must keep moving (or a replay - see 4.2).
- **Stores leave W at once** into a small store queue (4-8 entries) that drains into the memory pipe in order. W never
  waits for the memory pipe's accept. The queue forwards to loads (exact address and size match) and makes a load wait
  on a partial overlap.
- **Price:** a mispredicted branch resolves in E, 6 stages after F: about 7-8 cycles against core 2's ~4-5. A load
  whose result is the **address** of the next instruction (pointer chasing) waits ~2 cycles (address-generation
  interlock, as on a Pentium). Both are paid only on those events; the gain is on every memory operation.

## 3. Budget

### Area (T59d, post-route, 6 Dec 2026)

| block | LUTs | FFs | BRAM36 / 18 |
|---|---|---|---|
| whole design | 53,302 (84 %) | 23,954 (19 %) | 103 / 24 of 135 BRAM36 |
| core 2 itself (decode, microcode, pipeline, BTB) | 12,315 | 5,619 | 0 / 0 |
| memory unit (`mem`: mpipe 3,659, dcache 2,025, TLB 1,362, icache 1,058, glue 1,665) | 9,758 | 1,643 | 16 / 8 |
| FPU (`fpu_inst`: fpipe 4,855, arith core 4,083, control 5,898) | 14,821 | 3,935 | 1 / 1 |
| mul / div + I/O | 1,373 | 363 | 0 / 0 |

- The integer CPU (core 2 + memory unit + mul/div + I/O) is **~23.4k LUTs**, about the size TetriumSX reports for its
  whole CPU on the same chip (25.3-25.7k LUTs with caches and TLBs). An 8-stage integer core in the same envelope is
  plausible.
- **Flip-flops are cheap:** 19 % used. Pipeline registers (~8 stages x ~150 bits) cost ~1,200 FFs.
- **Slices are not:** 97 %. Core 3 must come in at or below core 2's LUTs (12.3k) plus what it removes from the memory
  unit; it is built *instead of* core 2 (a build option), never beside it in one bitstream.
- **Block RAM:** ~20 BRAM36 free - enough for a direction predictor (one 18 Kb RAM: 8K two-bit counters) and a larger
  BTB, if wanted.

### Clock

| target | VCO 1000 MHz divider | note |
|---|---|---|
| 58.8 MHz | /17 | today; core 3 must at least match it |
| 66.7 MHz | /15 | first target |
| 71.4 MHz | /14 | stretch |

The CPU is not the only thing at the clock. The FPU (its T59 paths: rounding, FXTRACT normaliser, class caches), the
peripherals (2D blitter, VGA, SB16, SD, NE2000) and the DDR3 bridge all run on it and were tuned for 58.8. Two choices:

1. Everything at one clock: core 3 and the FPU and peripherals must all close at 66.7.
2. **CPU clock domain**: core 3, FPU and caches on their own clock; the peripheral bus stays at 58.8 (or lower) behind
   the bus slice that already exists (`avm_slice2`), and the DDR3 bridge is already asynchronous. Costs a clock crossing on
   I/O and uncached accesses (VGA window, ports) - measurable, probably small next to the gain.

**Measured (6 Dec, T59d post-route):** endpoints with under 2.0 ns of slack at 58.8 MHz - those a 66.7 MHz clock
would fail as placed - by unit:

| unit | endpoints | worst slack at 66.7 |
|---|---|---|
| core 2 | 2,352 | -2.00 |
| dcache | 769 | -1.91 |
| FPU | 528 | -1.99 |
| memory pipe | 229 | -1.83 |
| TLB | 101 | -1.90 |
| memory unit glue (prefetch queue, bus registers, write queue) | ~300 | -1.86 |
| SD / IDE (`hdd_inst`) | 211 | -1.65 |
| SB16 (`sb`) | 76 | -1.68 |
| debug monitor | 182 | -1.15 |
| peripherals (PIT, PIC, DMA ...) | 9 | -1.22 |
| bus slice / 2D blitter / arbiter | 166 | -0.73 / -0.53 / -0.10 |

Caveat: Vivado stops improving a path once it meets the clock, so many of these would close with the tighter target
alone (T59a, the T55c design at 58.8, failed 1,198 endpoints by up to 0.96 ns; two rounds fixed it). Still, the
picture is clear: **at 66.7 MHz the FPU, the caches / TLB / memory pipe and several peripherals all need work, not
just the core.** Core 3 fixes only the core's share.

Recommendation: a **CPU clock domain** (option 2) - core 3, FPU, caches, TLB and memory pipe on the fast clock; SD,
SB16, the debug monitor and the other peripherals stay at 58.8 behind the bus slice. The FPU and the memory unit then
need their own timing rounds at 66.7 (as T59 did at 58.8), which can start before core 3 exists.

## 4. Design points to settle

### 4.1 Stall and hold

The classic 8-stage trap is a "hold everything" signal reaching all stages in one cycle. Rules:
- holds come from registered conditions only (M's miss / conflict, E's multi-cycle ops (mul/div, FPU wait, microcode
  serialisation), the store queue full);
- a hold applies the cycle **after** its cause, with skid registers where a stage must accept one more micro-op;
- F and D1/D2 decouple through the instruction queue (as today), so fetch never sees the back-end's hold in the same cycle.

### 4.2 Misses: hold or replay

- **Hold:** M's miss holds M and everything behind (registered, one skid). Simple; the miss cost is the refill.
- **Replay:** the missing load and everything younger are flushed and re-issued from D2 when the line arrives (a
  refetch, like LDSPEC). No hold network at all; costs a refetch per miss (~8 cycles on top of the refill, ~40+).
  Study measures both; hold with a registered skid is the default.

### 4.3 Store queue and the dcache

- 4-8 entries, filled at W, drained one per cycle into the memory pipe (today's `cpu_mpipe` store path: TLB verdict
  at accept, line merge in P2).
- A store's permission and page fault must be known **at W** (precise exceptions): the TLB check moves into M for
  stores (the mpipe's store look-ahead, `mp_la`, already does this a stage early today).
- Loads check the queue in M on registered addresses: exact match -> forward, partial overlap -> hold until drained,
  else go. (The same 11:2 page-offset rule as today catches every alias.)
- Self-modifying code: a store into fetched code still refetches after itself (as `w_smcr`).
- VGA window stores keep their order with VGA loads (planar latches).

### 4.4 Branches

- F: today's BTB (ways A / B for direct / indirect, RET way + return stack) predicts the next fetch block.
- New: a **direction predictor** (gshare or gselect, 2-bit counters in one block RAM) for conditional jumps. With an
  ~8-cycle mispredict it is needed; core 2 predicts backward taken / forward not taken plus the BTB.
- Resolve in E; redirect F; flush F..E. D2 still redirects direct JMP / CALL it sees without a BTB entry (cheap, 2-3
  cycles).

### 4.5 Microcode, complex instructions, FPU

- **Reuse:** cpu_decode (both instances), core 2's micro-op tables (the `u_*` cases in cpu_core2.v - to be moved into
  their own module first, in core 2, so both cores share them), the protection unit rules, cpu_alu, cpu_muldiv, the
  FPU and its interface (ESC issue, `fpu.v` as today), cpu_tlb, both caches, cpu_mpipe, the REP MOVSB run engine.
- Serialising instructions (segment loads in protected mode, CR writes, IRET, task switches, INT) drain the pipe as
  today; they are rare in the loops that matter.
- Divide: done in core 2 (6 Dec): width steps, two quotient bits a cycle - `div r32` 73 -> 25 cycles (486: 40).

### 4.6 What core 3 removes from the memory unit

Core 2's load path keeps per-stage bookkeeping (x_ldw / w_ldw, a_rdiss, a_cfwd, the early-load paths, LDSPEC). With
the load in line (M), these go. The memory pipe's slow-path fallback and the TLB walker stay.

### 4.7 The address-register wait (measured - section 6)

The largest single loss in core 2 on the MP3 decoder is not the load itself but an **address that needs a register
the previous instruction is still writing**: 19 % of instructions wait (175,694 of 922,763), 13.4 % of all cycles. In
core 3 the address is computed in A1/A2, three stages before E - so without help each of these would cost 2-3 cycles
instead of ~1. By producer:

| producer | share | core 3 answer |
|---|---|---|
| PUSH / POP / CALL / RET changing ESP | 50 % | a **stack engine** in D2: ESP's offset tracked at decode, PUSH / POP addresses from it, a sync micro-op when something else reads ESP (core 2 had one, `C6_STKENG`, removed 5 Dec 2026 after a Windows bug - its lessons carry over) |
| ALU / LEA / MOV updating a pointer (`add esi,4`, `inc edi`, `lea`) | 29 % | **early ALU in A2**: register-only add / sub / inc / dec / mov / lea run there too (a second small adder), their register result forwarded to A1 next cycle; flags still come from E |
| a load producing a pointer | 21 % | unavoidable with M before E: ~2 cycles each (core 2: ~1). The cost of the design, ~2.5 % on this code |

These two (stack engine, early ALU) are part of core 3's first design, not later additions: without them the deeper
pipeline loses on exactly the code it is meant to speed up.

### 4.8 Out of order?

Measured against z86 (nand2mario, Dec 2026: an out-of-order x86 with an 80-bit x87 on FPGA): its small variant
(1 decode / 2 issue) needs **94.5k LUTs**, the full 3-wide one **183.6k** - on Zynq UltraScale+ parts; our whole chip
has 63.4k. Its numbers: 3DBench 66 / Doom 37 fps (small, 100 MHz), 100 / 58 (full, 100 MHz). For comparison, in-order
cores in the same table: z486 XL 65 / 38.5 at 100 MHz, TetriumSX 100 / 37.5 at 69 MHz (MiSTer, no FPU).

Out of order does not fit this chip. What core 3 takes from it is the cheap part, a **scoreboard**: a load miss, a
divide or an FPU operation runs on while independent instructions continue, and only a consumer of its result waits.
Pentium-style **dual issue** (two in-order pipes, simple pairs) stays a possible later extension if core 3 comes in
under its area budget.

## 5. What it should buy

Projection for the MP3 decoder from section 6's measurement (core 2: 1,445,307 cycles, CPI 1.57):

| change | cycles |
|---|---|
| A's load issue waits gone (loads flow through M) | -153k |
| X / W waits for load data gone | -50k |
| D's redirect bubble for predicted jumps gone (BTB at F; ~80 % of 52k) | -42k |
| ESP waits gone (stack engine; 88.8k events) | -98k |
| pointer waits from ALU ops (early ALU): about as now | 0 |
| pointer waits from loads: ~1 more cycle each (36.7k) | +37k |
| mispredicts: ~4 more cycles each (7.5k) | +30k |
| **total** | **~1,169k: -19 %, CPI ~1.27** |

- So on memory-heavy integer code **~15-20 % fewer cycles** per clock.
- Mispredicts: with ~15-20 % branches and ~5-10 % mispredicted (with a direction predictor), the 3-4 extra cycles
  each cost ~2-6 %.
- FPU-bound code (cpu_bench fpu: 95 % of cycles W waiting for the FPU) gains nothing from core 3 per clock - only
  from the clock or from FPU work.
- Clock: 58.8 -> 66.7 MHz is +13 %.
- Together: roughly **+25-35 %** on games and decoders (Doom, 3DBench, Winamp) over T59. TetriumSX's Doom per clock
  (0.62 fps/MHz against our 0.56) and 3DBench per clock (1.57 against ~0.92) say the per-clock part is real; how much
  of it we get depends on things the study must measure (section 6).

## 6. Measurements (core 2, 6 Dec 2026)

Cycle accounting in simulation (T59 tree + LDSPEC + divider): each cycle W commits a micro-op, or W stalls, or a
bubble reaches W; bubbles are charged to the stage that made them.

| | MP3 decoder | cpu_bench pm | cpu_bench fpu |
|---|---|---|---|
| cycles / instructions | 1,445,307 / 922,763 (CPI 1.57) | 331,979 / 88,839 (microcode-heavy) | 167,814 / 4,784 |
| A: waiting to issue a load | 153,164 (10.6 %) | 87,833 (26 %) | 774 |
| A: address register not ready | 194,264 (13.4 %) | 3,316 | 6 |
| A: other register not ready | 20,919 | 6,392 | 43 |
| X / W: load data | 49,850 | 1,175 | 151 |
| X: mul / div | 0 | 8,002 | 0 |
| W: FPU | 0 | 0 | 159,399 (95 %) |
| D: after a redirect / fetch empty | 52,154 / 29,144 | 6,938 / 16,626 | 96 / 728 |
| conditional jumps (taken) | 32,635 (70 %) | 2,740 (75 %) | 220 |
| mispredicted (not-taken / taken refetch) | 3,531 / 4,007 | 1,001 / 75 | 11 / 4 |
| D-redirected jumps | 54,635 | 4,981 | 221 |

Branches are ~10 % of the decoder's instructions and core 2 mispredicts ~0.8 % of instructions - at ~8 cycles each
in core 3 that is ~4 % of cycles, the price the study expected.

Still to measure:

1. The same accounting on a **Windows** slice and on **game** code (Doom's renderer, 3DBench) - the decoder is one
   workload.
2. What a **gshare** predictor would save over core 2's rules (simulate it beside core 2).
3. A **3DBench** run in simulation (DOS, real mode): where it differs from the MP3 decoder (division, VGA stores, short
   jumps).

## 7. Plan (after the study is agreed)

| # | step | done when |
|---|---|---|
| S0 | this study + section 6's measurements | numbers in sections 3 and 5 |
| S1 | in core 2: micro-op tables and decode into their own module (shared); radix-4 divider | core 2 lockstep / FPU / benchmarks unchanged |
| S2 | core 3 skeleton (`CORE3` option): F..W, register / immediate integer micro-ops, forwarding, BTB | directed real-mode test in lockstep |
| S3 | memory: loads in M, store queue, forwarding, holds | memory directed tests; cpu_bench load / store at 1 cycle |
| S4 | microcode and all real-mode instructions; then protected mode, paging, exceptions, V86, tasks (core 2's chunks C3-C5, reusing its tables) | the full lockstep regression (88 programs) |
| S5 | FPU, SMC, interrupts; direction predictor | FPU regression, x87irq, smc; BIOS boots in simulation |
| S6 | board build at 58.8, then 66.7 | Windows, CrystalMark, TOPBENCH, Doom, Quake, Winamp |

Core 2 took 18 Nov - 1 Dec 2026 from skeleton to the only core, with fewer tools than now. Core 3 reuses the
decoder, the microcode, the memory unit, the FPU and the whole verification suite, so the new part is the pipeline
itself: about 2-3 weeks of sessions, with core 2 shipping meanwhile.

## 8. Risks

- **Area**: 97 % slices. If core 3 needs more than core 2, something must give (candidates: the 2D blitter's
  rarely-used paths, debug monitor, OPL3) - to be decided with the user, not assumed.
- **Forwarding network** in E (ALU result to the next micro-op's E in one cycle, plus M's load data) becomes a new
  critical path; it is the usual limit of in-order cores and must be designed with it in mind.
- **x86 corner cases** that core 2's lockstep work found one by one (SMC inside REP, orphan reads with interrupts,
  page faults in RMW, TF, the STI shadow): the regression suite catches them, but each costs time.
- **The clock gain may stop at the FPU or peripherals**, not the CPU (section 3).
- **3DBench** may be bound by things other than the pipeline (VGA writes, division).

## 9. Decisions (user, 6 Dec 2026)

1. **Clock:** the CPU may run on its own (divided / separate) clock if that helps timing - the CPU clock domain of
   section 3 is allowed.
2. **Area:** if core 3 runs short, the **debug monitor** (`dbgmon`, 329 LUTs / 835 FFs) and the **NE2000** (`net`,
   655 LUTs / 758 FFs / 4 BRAM36) may be dropped.

## 10. How core 3 is built: evolved from core 2 (6 Dec 2026)

Section 7's S2 (a new skeleton that grows to the full instruction set) would run only register code for weeks: core 2's
back end is one block in which A / X / W control, protected mode, events and task switches are interwoven. Instead core
3 starts as a copy of core 2 and changes shape one step at a time; **every step passes the whole lockstep regression**
(88 directed + 45 random programs), the FPU regression and the benchmarks before the next starts, so core 3 runs
everything core 2 runs at every point. Core 2 stays the shipping core; `define CORE3` selects core 3
(`hw/rtl/cpu/core3/cpu_core3.v`, same ports and testbench hooks).

| step | change | done when |
|---|---|---|
| S1 | core 2's micro-op generator in its own file (`core2/c2_uops.vh`), shared by both cores | done 6 Dec: core 2 lockstep unchanged (87 MATCH + the known `c2_orph_irq`, master's set) |
| E0 | `cpu_core3.v` = core 2, `CORE3` option in `pc_soc.v`, `pc_soc.f` | lockstep with `CORE3` identical |
| E1 | **M stage**: A -> M -> X. Every load issues from A and its data is in M's register when the micro-op enters X; X never waits on a load in flight (core 2's x_ldw / w_ldw, early-load, LDSPEC paths go) | lockstep; load-op 1 / cycle in cpu_bench |
| E2 | **store queue**: W posts stores (4 entries) and never waits for the memory pipe; loads check the queue in M on registered addresses (forward / wait) | lockstep, smc; store 1 / cycle |
| E3 | **A1 / A2**: register read + forwarding + carry-save in A1, final add + limit + TLB / cache set read start in A2 | lockstep; timing slack of the address path |
| E4 | **stack engine** in D2 (ESP offset at decode; sync micro-op) - the lessons of `C6_STKENG` | lockstep, Windows boot in simulation |
| E5 | **early ALU** in A2 for register-only add / sub / inc / dec / mov / lea, forwarded to A1 | lockstep; MP3 cycles |
| E6 | **direction predictor** (gshare, block RAM) | lockstep; branch counts against the sim model |
| E7 | holds from registers only, skid registers; the remaining same-cycle advance terms out | timing report: no stage-advance path in the top 100 |
| E8 | board builds: 58.8 MHz, then 66.7 / 71.4 MHz in a CPU clock domain (decided 6 Dec) | Windows, CrystalMark, TOPBENCH, Doom, Quake, Winamp on the board |

Dropping the debug monitor and the NE2000 is allowed if area runs short (section 9).

### 10.1 E1 in detail: the M stage

Core 2's A does three things in one stage: the address (and its register wait), the load request and wait, and the
register operand read with forwarding; A -> X then sets X's operand registers class by class. E1 splits it:

- **A (address)**: the effective / linear address (a_lin, a_lin_c as now), the address-register wait (a_ea_haz, now
  also against a write pending in M), the limit / fault checks, the load request (a_ld_go) - and A leaves for M as
  soon as its request is taken (or it has no load). Older stores: a load also waits for a store in M (as for X / W).
- **M (memory)**: holds the micro-op until its load's data (or fault) has arrived (m_ld_ok, m_pf), registered. The
  register operand read and forwarding happen here - today's a_src_haz / fx_ / fw_ logic, unchanged but for the micro-op
  in M - and the M -> X transfer is today's A -> X block (x_ar / x_br / x_c by class, reading m_* fields, the loaded
  value from m_ld). Reading the registers a stage later is also fresher: fewer waits.
- **Removed**: a_rdiss leaving A, a_ldnow / a_ldearly / p_ldearly(_d), x_ldw / x_ldpass / w_ldw / x_ldd, LDSPEC's
  table (lsw, a_nosp - not in master anyway), the A-stage read_done ownership (a_own). A load's data is in a register
  before X; X and W never wait on memory reads.
- **Kept for now** (later steps): W's store path and the memory pipe as they are (E2), the D-side advance copy
  (a_adv_d) - now simply "A is free or leaves", store-to-load forwarding (a_fwd / a_cfwd move to M, against W's store).
- Cost: one more stage between the address and X - a pointer written by an ALU op waits a cycle more (E5's early ALU
  takes that back); a load-use waits nothing more (the data is in M's register).

**Done 7 Dec 2026** (both: lockstep 87 MATCH + the known `c2_orph_irq`, as core 2):
- **E1a**: core 2's load shortcuts off in core 3 (a_ldnow / a_ldearly = 0): a load waits in A for its data; x_ldw,
  x_ldpass, w_ldw are never set.
- **E1b**: the stage **G** between D and A (`g_*`). G computes a plain load's address (AM_EA / AM_STK, registers with
  no forwarding) and issues its read when nothing older can conflict; A finds the read in flight or done. G is
  opportunistic - anything it does not issue, A handles as before. G issues 20-70 % of the loads in the directed tests.
  Two lessons from bring-up: (1) every field D sets must move through G (a fused RET's predicted target, `a_ptgt`, was
  still written from D - a wrong return was accepted); (2) G must not issue behind an older control transfer that may
  redirect (jumps, calls, LOOP, REP end, INTO, fused RET, D-predicted ops): a wrong-path read starts a page walk that
  sets an Accessed bit the program never caused (the TLB's empty-pipeline retry is not wired, core 2's A speculates
  only one micro-op deep). A later step can lift (2) with a TLB-hit-only rule for speculative reads.
- **E1c**: G may also issue behind a control transfer in X / W (not in A). The TLB's retry rule is wired for core 3
  (`pipeline_after_read_empty` = no read issued behind a control transfer still in flight, and no orphaned slow read):
  a walk that must set an Accessed / Dirty bit waits until those are resolved; an orphaned slow read that the TLB
  sends back for a retry ends unseen (`cpu_memory` + `cpu_mpipe` `o_orph`; only with the retry rule wired - core 2
  never sees a read retry).
- **E1d**: core 2's C7b / C7c path back (a load leaves A once its read is issued - registered a_rdiss - its data into
  x_ldd, X waits on the registered x_ldw); C13's pass-through stays off. Cycles: integer / memory / FPU as core 2
  (402,533 / 401,740 / 223,402), MP3 +4.9 % (1,612,776): G issues only 3.7 % of MP3's loads (stores in the pipe,
  pointer registers just written) and adds a stage to D redirects and mispredicts.

**The goal is the clock** (user, 7 Dec): core 3 is judged first by timing - post-route WNS and which kinds of paths
fail - and only second by cycles, which must not get notably worse. First timing builds: C3a (55.6 MHz) and C3b
(60 MHz) of E1d, against core 2's T55c (+0.009 ns) and F60 (-2.805 ns).
- **E1e**: core 3 rebased on master d7df65d (T59: decoder prefix scan, event table, LDSPEC, two-bit divider); the
  LDSPEC store-wait bit is looked up as the load enters G and carried to A (g_nosp). Lockstep 88 MATCH + c2_orph_irq.
  Like-for-like (same script): core 2 master pm 387,534 / MP3 1,500,862; core 3 pm 387,685 / MP3 1,612,776 (+7.5 %).
- **Where MP3's 7.5 % goes** (sim counters): not stores (loads wait on a store in A 4 cycles in all), not redirects
  (same counts in both cores) - A is held 114k cycles more: a load issued from A leaves A a cycle after its issue
  (core 2's C13 pass-through is off - a same-cycle path). G issued 30 % of the loads; what held the rest in G
  (cycles): base / index written by an older micro-op 286k (153k of them by the one in A), an older load in A not yet
  issued 92k, a store in the pipe 78k, behind a control transfer in A 17k.
- **E1f**: W's final values (w_res / w_res2, registered) forwarded into G's base and index, as A's base already was.
  MP3 1,604,801 (-0.5 %), G issues 118k loads. The rest of the base / index case is the producer still in A or X:
  the load's address is known one stage later than G needs it - the AGI cost of the deeper pipe. The planned answer
  is E5 (early ALU: pointer steps computed early) rather than forwarding X's ALU output into G (a same-cycle path).
- **First timing builds** (old base, E1d): C3a 55.6 MHz WNS -0.702 ns (T55c, same base: +0.009). Worst paths are
  core 2's - fetch queue -> instruction length -> d_disp / fp_pop (21-24 levels), W store -> dcache address, TLB
  state -> dcache data - 80 % routing, 96.4 % slices (+1.1k LUTs for G). C3c: E1e at 58.8 MHz vs T59f3.
- **Timing at 58.8 MHz** (T59f3, core 2: +0.006 ns): C3c (E1e) -0.717 ns - worst path register -> A's adder -> the
  LDSPEC overlap compare -> a_ld_go -> the read-address select (A's or G's) -> dcache index. **E1g**: the select by
  a_unis (registers: A holds a load not yet issued, when G may not issue) - C3d -0.561 (AltSpreadLogic_high), C3e
  -0.251 (default placer). Left on top: fetch queue -> instruction length -> qr_disp; the micro-op generator (u_cls)
  -> D's predicted-jump redirect -> pf_eip; TLB state -> dcache write data. Slices 98 %.
- **E2a**: (1) G registers the linear address of every plain memory micro-op whose base / index are ready (stores,
  read-modify-writes, loads it did not issue): A reads / passes stores on from a register, not from its adder. (2) G
  issues a load past older stores in A / X / W whose addresses are registered and outside the VGA window (a planar
  read moves the latches a write-mode-1 store uses); the first micro-op of an instruction only, not one the store-wait
  table (LDSPEC's) marks. In the load's first cycle in A every store it passed is in X or W: the overlap compare on
  registers (a_rplc) marks it, and W refetches its instruction without committing it (replay); the table learns. No
  read issues behind an unchecked or replaying load (its value may have made the address) - not the TLB retry rule,
  which could hold back that load's own walk. MP3 1,564,827 (-2.5 %; 40k loads past stores, no replays), pm 387,692.
  Test c3_e2a_replay.S (724 passes / 24 replays; with the table's learning off 7,701 / 7,001 - all MATCH).
- **E2a timing at 58.8 MHz:** C3f (default placer) **WNS +0.002 ns - meets timing**; C3g (AltSpreadLogic_high) -0.046.
  Bitstream: fpga/build/ck_C3f/arty_pc.bit (not tried on the board). The evolved core 3 ends here, level with
  core 2's T59f3 (+0.006) in clock, with no headroom towards 75 MHz; core 3 continues as the spec'd pipeline
  (docs/CORE3_PIPELINE.md).
- **C3f on the board (JTAG, 7 Dec):** TOPBENCH 214, 3DBench 55.5. Core 2 at the same clock (T59f3): TOPBENCH 221 - C3f is 3 % below it.
