# Our core: a staged pipeline (design, for review)

> History: a plan of 18 Nov 2026 for pipelining core 1 (`cpu_core.v`); core 2 (docs/CORE2_DESIGN.md) took its place.
> Core 1 was removed with ao486 on 1 Dec 2026 (docs/AO486_REMOVAL.md), so files and build options named here may no
> longer exist.

Status: 18 Nov 2026 - step 1 built (single-cycle ALU, fast length pre-decoder); **revised the same
evening: shared datapath + a real staged pipeline, see the end.**

## Where we are

`hw/rtl/cpu/core/cpu_core.v` is a sequential core: one instruction at a time, executed by a
step machine (`exec`, `step`), with these overlaps added on 18 Nov:

- the 24-byte queue is filled by the prefetcher ahead of execution (fetch already runs ahead);
- the next instruction is decoded and latched in the cycle the current one finishes
  (no separate decode / done cycles), and soon in the same cycle a one-cycle instruction runs;
- branches restart the prefetch a cycle early and keep the code translation;
- loads and stores answer a cycle sooner in the memory unit.

Since the queue change (same day), one-cycle instructions (MOV r,r, LEA, NOP) run back to back;
ALU ops (ADD, INC, shifts) still take two execute cycles - one to load the ALU's operand
registers, one to write the result and flags - so they stay at ~1.5.

What is left is the gap a sequential machine cannot close: **while one instruction waits (for
memory, for a multi-step operation, for a branch target), nothing else moves.** A load costs
~3.7 cycles of which ~2 are the TLB and dcache; an `add` that depends on a load waits for it; a
taken branch costs ~5.7.

Numbers to beat (cpu_bench, 32-bit PM, cycles per instruction): ao486 does independent simple
ops at 1.0; we do 1.5-1.9. Loads 3.7 (both), stores 2.7 (ours) / 3.2 (G), branches 5.7 / ~6.6.
CrystalMark: C (best ao486 checkpoint) CPU 9 / 2D 57 / 3D 62-63; ours 8 / 53 / 47.

## Proposal: five stages, with the step machine kept for complex instructions

```
 F  prefetch queue (exists)
 D  decode one instruction per cycle from the queue; classify: simple / complex
 A  register read (with forwarding), effective address, segment base + limit check;
    issue the memory read for a load / read-modify-write
 X  ALU / shifter / flags; the loaded value arrives here; branch resolution
 W  register / flags write; stores posted to the memory unit; exceptions taken here
```

Up to four instructions in flight (D, A, X, W) next to the queue. One instruction leaves W
per cycle when nothing stalls.

### Simple vs complex

**Simple** (a single pass through the stages; the bulk of real code): MOV in all forms, ALU
r/m (incl. memory operands and read-modify-write), INC/DEC, TEST/CMP, LEA, MOVZX/MOVSX,
SETcc, XCHG reg, CBW/CWD, flag ops (CLC/STC/CMC/CLD/STD), PUSH/POP reg and imm, Jcc / JMP
near / CALL near / RET near, shifts by immediate or CL, NOP.

**Complex** (everything else: string ops, MUL/DIV, far transfers, INT/IRET, segment loads,
system instructions, ENTER/LEAVE, PUSHA/POPA, BCD, I/O, FPU escapes): when one reaches D, D stops
issuing, the older instructions drain out of A/X/W, and **the existing step machine executes it
exactly as today**. Then the pipeline resumes behind it. This keeps all of today's verified
behaviour for the hard instructions (faults, privilege checks, descriptor loads, the FPU
interface) and confines the new risk to the simple path.

### Hazards and forwarding

- **Registers:** X's result and W's result forward to A (for addresses) and to X (for
  operands). A load's value forwards from the memory unit to X. A use that needs a value not yet
  produced (an address register loaded by the instruction just ahead) stalls A for the missing
  cycles.
- **Flags:** Jcc / SETcc / ADC read flags in X; forwarded from the instruction ahead.
- **ESP:** PUSH / POP / CALL / RET update ESP in A (a small "stack engine": ESP +- 2/4 known at
  decode), so a run of pushes does not wait on X.
- **Memory order:** loads issue in A, stores post in W. A load that follows a store must not
  read before the store reaches the dcache: the memory unit already serializes (the TLB starts
  nothing while a posted write is in flight), so A's load request simply waits for that. No
  store-to-load forwarding at first.
- **Self-modifying code:** a store into bytes already in the queue or in D/A/X (the window the
  refetch check covers today, widened to the in-flight instructions) flushes the pipeline after
  the store and refetches - the same rule as now.

### Branches

- JMP / CALL near with a displacement: the target is known in D: redirect the prefetch from D
  (and keep the code translation, as today).
- Jcc: predicted at D - backward taken, forward not taken (loops) - redirected from D when
  predicted taken; resolved in X; a misprediction flushes D/A and restarts the prefetch.
- RET: target known only from the stack (a load): resolved in X. A small return stack at D
  would hide most of it; later.

### Exceptions and interrupts (precise)

Faults are recorded with the instruction that raised them (decode faults in D, limit / #GP in A,
page faults from the memory unit, #DE in X) and taken when it reaches W, when everything older is
done; everything younger is flushed and the delivery runs through today's `S_EXC` / `deliver`
code. Hardware interrupts: D stops issuing, the pipeline drains, the interrupt is delivered at
the boundary - as now, after the instruction in W. Single-step (TF), interrupt shadows (MOV SS,
STI) and the IF changes of CLI / STI / POPF / IRET stay with the complex path or force a drain,
so their timing is today's.

## Area

The FPU build is at ~97% of the chip; the core's control logic is ~17.4k LUTs, much of it
per-state copies of address and write-value arithmetic (docs/CORE_DESIGN.md, "Area"). The
pipeline adds stage registers (~400 flops), forwarding muxes and hazard logic - estimated
2-4k LUTs. Two ways to pay for it:

1. **Shared datapath (preferred):** the simple path's address unit (base + index * scale + disp
   + segment base) and ALU become the only ones; the step machine's states drive the same units
   through selects instead of computing their own sums. CORE_DESIGN.md measured ~4.8k LUTs in
   address and write-data arithmetic alone - most of it can go.
2. **If that is not enough:** move cold instruction groups (BCD, BOUND, task-switch paths) into a
   slower shared micro-sequence; drop the debug-snapshot hooks from production builds.

A no-FPU build has ~18k LUTs of room and can carry the pipeline from the start while the shared
datapath work frees room in the FPU build.

## Building it - steps, each verified on its own

Every step: cpu_bench before / after, the lockstep regression (real, pm32, pm32p, sys, ring3,
v86, smc, the directed tests), then a board build of the FPU configuration.

1. **Single-cycle ALU ops.** Register / immediate ALU forms (ALU r/m with a register operand,
   ALU acc,imm, group 1 on a register, INC/DEC r, TEST) take their operands straight from the
   registers into the ALU and write result and flags in the same cycle - back to back with
   MOV / LEA (the queue change already makes the next one ready). (The "decoded-instruction
   buffer" first planned here is covered by the same-cycle queue shift.)
2. **Load overlap (A stage).** While instruction N executes, compute N+1's address and issue its
   read when the memory port is free, N+1 is a simple load form, N does not write N+1's address
   registers or a segment, and the target is cacheable (no speculative reads of VGA / MMIO). N+1
   then finds its data waiting. Biggest single win for memory-heavy code.
3. **More than one instruction in flight, with forwarding** for simple register ops and flags.
4. **Branch redirect from D** (JMP/CALL near, backward Jcc predicted taken), flush on mispredict.
5. **Shared datapath** for the step machine (area).
6. **String instructions** promoted to the fast path (single LODS/STOS/MOVS first, then REP)
   if the measurements show the drain costs; return stack, store-to-load forwarding - only if
   the numbers still point there.

Expected gain (rough): simple integer code at ~1 cycle per instruction; loads overlapping
their neighbours (1-2 effective cycles); overall 1.3-1.6x on typical Windows / DOS code, less on
interrupt-heavy or disk-heavy work where the long system instructions dominate.

## Decisions (18 Nov 2026)

- Complex instructions, string ops included, drain the pipeline at first; measure; then promote
  the string instructions to the fast path.
- Develop on the **FPU build** (the real configuration; running without the FPU caused long
  detours before).
- A board build after every step; steps follow each other without waiting for review.

## Revised plan (18 Nov 2026, evening): shared datapath, then a real staged pipeline

Step 1 worked in simulation (simple ops ~1 cycle) but no FPU build has met timing since: the
FPU build is ~97 % full, and step 1 adds its logic to the busiest single cycle (queue ->
decoder -> ALU -> register file, 25-33 logic levels at 20 ns). Fixing one path exposed the next
(-3.3 ns, -2.3 ns; no-FPU -0.5 / -0.9 ns). Adding speed inside the step machine has run out;
the decision is to restructure:

**P1 - shared address unit (AGU).** One unit computes every memory address: base (a register,
ESP, EBP, or a frame/temp register) + index * scale + displacement or a small constant offset
(the item index of PUSHA, the frame offsets of interrupts / far calls...), masked to 16 or 32 bits
(stack / address size), + segment base, with the limit check. The step machine's states only
choose the selects (a few bits each) instead of building their own sums - CORE_DESIGN.md
measured ~2.9k LUTs in per-state address arithmetic. Lockstep-identical, no speed change.

**P2 - shared result bus / register write port.** One write-data mux driven by selects
(ALU result, AGU result, memory data, immediate, a register, a segment field...) instead of
per-state write expressions (~1.2k LUTs measured). Again behaviour-identical.

**P3 - stage registers: D | A | X | W** for the simple instructions (the list in "Simple vs
complex"). D registers the decoded instruction; A reads registers (two read ports) and runs
the AGU; X runs the ALU / shifter and receives load data; W writes the register file and flags.
Each stage's logic depth is bounded by construction - that is what fixes timing, not
placement. One instruction in flight at first (no hazards yet): the same speed as today but
with short paths and the step-1 features rebuilt as stages (the fast pre-decoder becomes D's
length logic; the single-cycle ALU becomes X).

**P4 - overlap:** several instructions in flight, forwarding (X->A, X->X, W->A), load-use stall,
flags forwarding, the ESP stack engine in A.

**P5 - branches** redirected from D (JMP/CALL near, backward Jcc predicted taken), flush on
mispredict. **P6 - string ops** on the fast path, then return stack / store forwarding if the
numbers point there.

Complex instructions keep draining to the step machine throughout, now driving the shared AGU /
ALU / write port through selects. Every step: lockstep regression (all modes + directed),
FPU regression, cpu_bench, and an FPU board build that must meet timing before the next step.
Until P1-P3 land, the board's FPU build is `H_fpu_mem1_HmA.bit` (TOPBENCH 125).

**Superseded (18 Nov 2026, late):** replaced by a new staged, microcoded core - docs/CORE2_DESIGN.md.
