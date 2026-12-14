# Core 3 pipeline specification

Status: **draft 3** (7 Dec 2026): target clock **75 MHz**, 8 stages, at most 12 logic levels per stage. Core 3 is a
**new core written to this document**: its own pipeline, stage control, decoder, microcode and datapath. Nothing of
core 2's pipeline is carried over or adapted (user, 7 Dec); only self-contained leaf blocks are reused (section 10). Background and measurements: `docs/CORE3_STUDY.md`. The evolved core 3 (steps E1a-E2a, G stage) stays in
git as the fallback and is not extended further.

## 1. Goals and how they are measured

| goal | measure | core 2 today | target |
|---|---|---|---|
| clock | post-route WNS, CPU clock domain | 58.8 MHz, +0.006 ns, no margin | **75 MHz** (13.33 ns) |
| plain load `mov r32,[m]` | cpu_bench, cycles / instruction | 1.5 | **1** |
| store `mov [m],r32` | cpu_bench | 2.5 | **1** |
| load-op `add r32,[m]` | cpu_bench | 2.3 | **1** |
| read-modify-write `add [m],r32` | cpu_bench | 4.1 | **1-2** |
| `push` / `pop` | cpu_bench | 2.3 | **1** |
| correctness | lockstep regression, FPU regression | 88 MATCH | same |
| other common operations | cpu_bench per-instruction table (`rep_pm.txt`) | - | as few cycles as the stage plan allows |

**The measure is cycles per common operation** (cpu_bench's per-instruction table) **at 75 MHz**, with every path
within 12 logic levels (section 2). Program-level runs (MP3, Doom, 3DBench) are recorded for information, not used as
goal posts (user, 7 Dec). At equal cycles, 75 MHz is 28 % faster than today's 58.8 MHz.

## 2. The timing budget

Measured on this board (Artix-7, 97-98 % of slices): a failing path costs about **0.78 ns per logic level**, ~80 % of
it routing (C3a-C3e, T59 builds: 18-19 ns for 20-24 levels). At 13.33 ns, less clock skew and setup:

- **at most 12 logic levels** between registers on any path in the CPU (a carry chain counts as 1-2 levels per 16
  bits), and **no stage boundary carries a wide select decided late in the cycle**;
- **block RAM outputs** (~2.5 ns clock-to-out) feed at most ~7 levels before a register;
- **fan-out** above ~64 (the clock enables of a stage, flush) comes from a register directly or a replicated one.

These are design rules: every stage below is laid out to them, and each build reports its worst paths by stage.

## 3. The control rule

**Every hold, every stage advance, every commit and every select of a wide data path is decided from registers.**
`hold(k)` is a function of the pipeline registers at the start of the cycle (its own stage and the next), a few LUT
levels deep. No adder output, cache or TLB compare, memory / I/O / FPU `done`, ALU result or micro-op generator
output enters any of them.

- Something found by data in a cycle (cache miss, store-queue overlap, fault, mispredict, a memory port's `done`)
  is written into a register and acts from the next cycle on.
- `hold(k) = own(k) || hold(k+1)`, `own(k)` shallow; the chain is broken in two by the micro-op queue between D2 and
  A1 (section 4), so no hold runs from W to F.
- Forwarding sources are registers only. A value computed in a cycle is never forwarded in the same cycle.

Core 2 broke this rule in many places (read_done, the address adders, the overlap compares, the micro-op generator in
D's advance, W's wait on memory); every timing round since T55 removed one. Core 3 starts without them.

## 4. Stages

```
F    fetch 16 bytes / cycle; BTB / return stack / history -> next fetch address (registered)
P    predecode at icache fill: per byte, "an instruction starts here" + its length class, stored with the line
D1   instruction boundaries from the predecode bits (a shift by a registered count), prefixes, queue
D2   decode: simple instructions -> 1-2 micro-ops directly; others -> microcode ROM entry -> MICRO-OP QUEUE (4 entries)
---- the front end stops on "queue full" (a registered count); the back end never stops the front end directly ----
A1   register read + forwarding; linear address = segment base + base + index*scale + displacement; early ALU
A2   TLB lookup -> physical page (registered); dcache set read starts (index from A1's registered linear address);
     store-queue check on registered addresses (verdict registered)
M    dcache tag compare against A2's registered physical page -> hit, way; load data selected and aligned
E    ALU / shifter / mul-div / flags with the loaded operand; branch resolve; store data
W    commit: registers, flags, faults, events, system state; store -> store queue; slow memory, I/O
```

Stage contents, against the budget:

| stage | work | longest piece |
|---|---|---|
| F | icache read, next-fetch select | BRAM out -> 4-way select -> queue (as today) |
| D1 | instruction start / length from predecode bits | a shift by a registered count (no length decode in the cycle) |
| D2 | decode table / microcode ROM (block RAM, registered) -> queue entry | decode table -> queue register (feeds no advance) |
| A1 | read, forward, address, early ALU | regfile + 2-level forward mux + 4-input add (carry-save + carry chain; 16-bit wrap: a 16-bit add, then the segment base) |
| A2 | TLB set read, page compare, dcache set read, queue check | LUT-RAM read + 4-way 20-bit compare -> registered page / hit |
| M | tag compare, data select / align | BRAM out -> 4 x 20-bit compare -> 4:1 way mux -> byte align (selects from registered offset) |
| E | ALU, flags, branch | operand mux (registered sources) -> 32-bit add / logic / shift -> result + flags register |
| W | commit, write-back | registered conditions -> enables (replicated) |

- **Predecode (P):** instruction length decoding is today's worst front-end path (fetch queue -> length -> displacement
  fields, 20-24 levels). At icache fill, for every byte of the line, the length an instruction **starting at that
  byte** would have (prefixes included; 4 bits; for the code segment's default size) is computed - over a few cycles,
  off the fetch path - and stored with the line. This does not need to know where instructions really start. D1 then
  steps `next = pos + len[pos]`: a 16:1 select by a registered position and a 4-bit add. An instruction running into
  the next line, a size other than the default (66 / 67 prefixes are counted, a CS size change invalidates), is marked
  and decoded the slow way (a cycle or two more). Storage: a way's RAM holds 148 bits (tag + line); three 72-bit-wide
  block RAMs give 216, so the 64 length bits may fit without more BRAM - to be checked in the build. A line written by
  a store (self-modifying code) is invalidated as today.
- **Micro-op queue:** decouples front and back end. D2 writes when not full; A1 reads when it does not hold. The front
  end's stop is the queue's registered count; the back end's hold chain ends at A1.

## 5. Operands and forwarding

- **A1 reads the register file** for the address (base, index) and for the ALU operands.
- **Operand refresh:** each operand register in A2 and M watches W's write (registered) and takes the value when its
  register is written, so an operand read early is current by E.
- **E's operand mux** forwards from W's input register (the previous micro-op's E result, registered): back-to-back
  ALU ops one per cycle.
- **Early ALU (A1):** `mov r,r / r,imm`, `add / sub / inc / dec / and / or / xor` on registers and immediates, `lea`,
  and the ESP step of `push` / `pop` / `call` / `ret` compute their result in A1 into a register. The next micro-op's A1
  forwards from it, so a pointer step followed by a load through that pointer has **no address wait** (`add esi,4` /
  `mov eax,[esi]`; in the MP3 decoder the evolved core 3's G stage waited 286k cycles on a base / index register still
  being computed, 153k of them on the micro-op right ahead). E still does the op (flags) with the same operands. An
  op whose operand is late (a load result, a shift, flags) is not early.
- **Address wait (AGI):** an address register written by a micro-op that is not early waits in A1 until that result is
  in W's input register: 3 cycles after a load whose value is an address (pointer chasing). The price of 8 stages.

## 6. Loads

- **A1** computes the linear address into a register. **A2** reads the TLB set (LUT RAM, linear page bits) and compares
  it: physical page, hit, permission bits into registers; the dcache reads its set (index = linear bits 11:4, from the
  A1 register). **M** compares the four ways' tags with the registered physical page, selects the way, aligns the data
  (byte offset from the registered address) into E's operand register. A load-op uses it in E: `add r,[m]` one per
  cycle; a load followed by an ALU use of its result does not wait.
- **Store-queue check (A2, verdict used in M):** the load's linear address against the queue's entries and the stores
  in M, E and W (older, not yet queued), on page-offset bits (two linear addresses can map one physical page: only the
  offset can say "no overlap"):
  - no overlap: the load goes on;
  - same linear address and size covered, data registered (queue entry or W): forwarded in M;
  - any other overlap, or the store's data not yet registered: the load holds in M until the store is queued /
    drained (the verdict is registered: M holds from the next cycle).
- **Cache miss** (TLB hit, cacheable): side-effect free, so the line fill starts at once, also on a wrong path. The
  load goes to E marked `miss`; E holds (registered) until the data arrives.
- **TLB miss, uncached (VGA window, I/O-like memory), split across a line, alignment check:** the load goes on marked
  `slow`, and **W does the access when the load is the oldest micro-op** (the old read port: TLB walk, uncached read).
  Nothing speculative walks the page tables or reads a device: no retry rule, no orphaned reads, no VGA exception.
- **Faults** are bits carried to W and taken there (precise), as today.

## 7. Stores and the store queue

- A store's address goes through A1 / A2 / M like a load's: A2's TLB gives the physical page and the write verdict
  (`fast` = hit, writable, Dirty set, one line, no alignment fault). Its data comes from E.
- **W commits a fast store into the store queue** (4 entries: physical address, linear address, data, size, dcache hit
  + way from M) and moves on. **W never waits for memory** for a fast store; only on a full queue (registered count).
- A store that is not fast (TLB miss, Dirty bit to set, split, uncached, I/O-like) is done by W through the old write
  port. W's wait is on a **registered** `done` (the port's done captured, W commits the cycle after): one cycle more on
  these rare stores, none on the common path.
- **The queue drains** in order, one entry per cycle when the dcache write port and the write buffer are free: the line
  is updated on a hit (dcache write port, separate from the read port the loads use), the dword goes to the write
  buffer (write-through). A refill of the set / way an entry hit clears that entry's hit bit.
- `push` is a store with the address from A1's early ESP step; `pop` a load plus the ESP step: both one per cycle.
- **Read-modify-write** (`add [m],r`): load in A2 / M, ALU in E, store queued in W - one pass.
- **Self-modifying code:** W's check, as today; I/O and serialising micro-ops wait for the queue to drain.

## 8. Control

- **Prediction** in F / D as today (BTB, return stack, branch history); gshare later (build step 7).
- **Branches resolve in E**; the mispredict is registered and flushes from the next cycle: F..M and the micro-op queue
  are dropped, fetch restarts. About 8 cycles (core 2: ~6, resolved in W).
- **W** commits only on registered conditions: slow memory, I/O and FPU `done` are captured into registers first (one
  cycle on those micro-ops). Its events / faults / refetches flush everything, from a register, as today.
- **Microcode, events, task switches, segment loads:** microcode sequences (section 10a); their memory micro-ops use
  A1 / A2 / M like any other. Events (interrupts, exceptions) enter as a microcode sequence started by W.

## 9. Clock domains

**One 75 MHz domain** (`clk_cpu`, pll_c; build define `SYS75`, user, 8 Dec: "move everything to 75 MHz - one system
clock = clk_cpu - so there is no CPU <-> system crossing at all"):

- core 3 with its L1 caches, TLB and store queue;
- the memory system: the system bus / address decoding (`mem_map`), the DMA arbiters (`avm_dma_arb`), the L2 cache
  and DDR3 bridge (`ddr3_bridge`; user, 7 Dec) - a cache miss goes CPU -> L2 -> DDR3 controller without a slower
  clock in between;
- the PIC (the CPU takes vectors from it directly; no `interrupt_hold` handshake) and the 2D blitter (user, 7 Dec);
- the devices: VGA (its bus side, registers and DDR3 master), Sound Blaster / OPL, IDE / SD, PIT, RTC / CMOS, the
  8042 / PS/2, ISA DMA controllers, NE2000 (bus side), UART, debug monitor / snapshot, ROM / boot config. Everything
  that counts time takes `CLK_HZ` = 75 MHz (PIT 1.193 MHz tick, RTC, UART baud, SB16 sample clock, SD clock and
  timeouts, 8042 pace, OPL timers, key repeat, gameport).

The CPU's I/O and mem_map's device port reach the devices directly (as on core 2); c3_cross and avm_cross are not
built with `SYS75`. Crossings left, all inherent:

- **DDR3 controller** (LiteDRAM's own clock, 81.25 MHz ui_clk from its PLL): the L2 bridge's async FIFOs, as before;
- **pixel clocks** (VGA 25.2 / 28.3 MHz, SVGA 40 / 65 MHz): the renderers' handshakes and the scanout FIFO;
- **USB** (12 MHz) and **Ethernet** (25 MHz MII): their own toggle handshakes / FIFOs;
- **x87 FPU**: its own clock (66.7 MHz), async FIFOs to the CPU (until the FPU redesign).

Without `SYS75` (`SYS59 CORE3`, branch bus75's first step), the devices stay on a 58.8 MHz `clk_sys` behind c3_cross
(CPU I/O, the device window) and avm_cross (device masters, our VGA's DDR3 master); see CORE3_BUILD.md, "Memory
system at 75 MHz".

## 10. Written new, and the leaf blocks reused

Written new, in `hw/rtl/cpu/core3/` (one module per stage group; no `include` of core 2 code):

| module | stages | contents |
|---|---|---|
| `c3_fetch` | F | fetch address, BTB, return stack, branch history; icache interface |
| `c3_predecode` | P | per-byte length / start bits computed at line fill, stored beside the line |
| `c3_decode` | D1, D2 | boundaries from predecode bits, prefixes; decode table; microcode sequencer; micro-op queue |
| `c3_regs` | - | register file (8 general + microcode temporaries), segment registers and caches, EFLAGS |
| `c3_agu` | A1 | operand read and forwarding, linear address, early ALU |
| `c3_dmem` | A2, M | TLB / dcache arrays in A2 / M order, store queue and drain, slow-access sequencing |
| `c3_exec` | E | ALU, shifter, mul / div, flags, branch resolve, protection checks of segment loads |
| `c3_commit` | W | commit, faults / events, system state (CR*, descriptor tables, TR), I/O, flush |
| `cpu_core3` | - | the above wired together, the same outside interface as the other cores (memory unit, I/O, FPU, interrupts) |

Leaf blocks reused unchanged (they are not pipeline: they compute a function or own an array behind a port):
cache / TLB arrays and the page walker (`cpu_icache`, `cpu_dcache`, `cpu_tlb`), the memory unit's bus side and write
buffer (`cpu_memory`), the multiply / divide unit and the ALU function if they meet the budget as they are (otherwise
rewritten), the x87 FPU (section 10b), the lockstep / FPU regressions and cpu_bench. Core 2's `c2_uops.vh` is read as
the **reference for what each instruction does** (it matches QEMU on 88 tests); its code is not used.

### 10a. Micro-ops and microcode

- A micro-op is a fixed record (~100 bits): class, ALU function, sizes, source / destination registers (8 general +
  8 temporaries), address mode (EA / stack / linear / descriptor), segment, displacement / immediate, memory access
  (none / load / store / load+store), flags written, `last` (instruction end).
- **Simple instructions** (MOV, ALU, LEA, PUSH / POP, Jcc / JMP / CALL / RET near, INC / DEC, TEST, CMP, MOVZX /
  MOVSX, SETcc, shifts by 1 / imm / CL, string steps) are decoded by a table into 1-2 micro-ops in D2.
- **Everything else** (far transfers, INT / IRET, segment loads, task switch, descriptor instructions, ENTER / LEAVE,
  BCD, MUL / DIV forms, REP setup, CPUID, mode changes, events) runs from a **microcode ROM in block RAM** (registered
  output: an entry point from D2 in one cycle, one micro-op per cycle after it). The ROM replaces core 2's
  combinational generator (`cgcnt -> u_cls -> d_take`, a top failing path at 58.8 MHz). A microcode branch on a
  computed condition is a micro-op that resolves in E like a jump.

### 10b. x87

The FPU sits behind a micro-op interface (ESC micro-op: opcode, ModR/M, memory operand pieces through A1 / A2 / M,
result pieces stored through the store queue) and runs **in its own clock domain** at a lower clock, so its long
arithmetic paths do not set the CPU's clock. The CPU waits for an FPU result only where the instruction needs it
(FSTSW, FST / FIST to memory, FWAIT); arithmetic overlaps integer work.

## 11. Area

The board is at 97-98 % of slices. New: predecode bits (BRAM width), the micro-op queue, the store queue, the early
ALU, clock-crossing FIFOs (~2-3k LUTs together); A / X / G's logic is replaced. If area is short: drop the debugger and
the NE2000 (agreed 7 Dec).

## 12. Build order

Each step ends with the lockstep tests it can run passing, and an **out-of-context synthesis of the core at 75 MHz**
(worst path per stage, logic levels) - the clock is checked from the first step, not at the end.

1. **Skeleton:** all 8 stages and the micro-op queue with the registered hold chain; the simple-instruction table
   (MOV, ALU, LEA, PUSH / POP, near jumps / calls / returns); loads and stores through A2 / M with the store queue;
   32-bit flat protected mode, paging off. Directed tests on those instructions. Targets: loads, load-ops, stores,
   push / pop 1 per cycle.
2. **Integer instruction set:** the rest of the simple table, the microcode ROM and sequencer, strings and REP,
   MUL / DIV, BCD, the early ALU. Most directed tests and random 32-bit programs.
3. **System:** segmentation and protection, real mode and V86, interrupts and exceptions, paging (TLB miss and slow
   accesses at W), task switches, I/O and its permission checks, self-modifying code. Full lockstep regression (88).
4. **Front end:** predecode, D1 on predecode bits, prediction (BTB, return stack, history).
5. **x87** in its own clock domain; FPU regression.
6. **Integration:** the CPU clock domain at 75 MHz, the crossing at the memory unit; full builds, BIOS / DOS / Windows
   on the board.

Steps 1-3 use a temporary simple front end (one instruction per cycle, its own length decoder, no prediction) until
step 4 replaces it.

## 13. Costs accepted

- Mispredicts ~2 cycles dearer (resolve in E, stage 8 counting the queue).
- A loaded pointer used as an address waits ~3 cycles.
- Slow stores, uncached accesses, I/O and FPU results: one cycle more each (registered `done`).
- Misses: a few cycles more (clock crossing).
- Core 3 boots nothing until build step 3 (and runs no x87 code until step 5): a new core is weeks of work before the
  board. Core 2 at 58.8 MHz (T59f3) stays the working build meanwhile; the evolved core 3 remains in git for
  comparison.
