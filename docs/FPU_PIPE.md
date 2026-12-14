# Pipelined x87 arithmetic (task #56)

Started 2 Dec 2026. Goal: add / subtract / multiply that accept a new operation every cycle, so independent x87
arithmetic overlaps (Winamp's MP3 synthesis filter: 4 accumulators of `fld m32` / `fmul m32` / `faddp`; OpenGL's
transforms; CrystalMark FPU). Today one operation is in flight at a time (fpu.v's `xs` state machine, plus the
C3u5 overlap: one FLD may run while one result is pending) - the synthesis loop is 149 cycles for 20 x87
instructions (`sim/fpu_bench/gen_mp3.py`), dominated by the dependent chain fld -> fmul (~11 cycles) -> faddp (~7).

## What is pipelined, what is not

- **Pipelined (the fast path):** FADD / FSUB / FSUBR / FMUL with a register or m32 / m64 / m16 / m32-integer operand,
  their P forms, when both operands are normal finite numbers, with all exceptions masked
  (CW[5:0] = 3Fh, as Windows runs). Any precision and rounding control.
- **Sequential, as today (fpu.v + fpu_arith):** everything else - division, square root, transcendentals, FPREM,
  conversions, compares, special operands (NaN, infinity, denormal, unsupported encodings), unmasked exceptions,
  control instructions. Such an instruction first waits for the pipeline to drain (all results written), so the
  existing code keeps seeing a quiet machine. FNSTSW / FNSTENV / FNSAVE / FWAIT drain too.

## Bit-exact by construction

The fast path computes what fpu_arith computes, split into pipeline stages - not new arithmetic:
- add: S_ADD's alignment (with sticky), the add / subtract, S_ADDN's normalize (leading-zero count, exact
  cancellation -> +0 / -0 by rounding mode), then the rounding.
- multiply: the 64x64 product in DSPs (p1 -> p2 -> p3, already pipelined), the normalize by p3[127], then the rounding.
- rounding: S_RND / S_RND2 as they are (precision control, the four modes, masked overflow -> infinity or the largest
  finite, masked underflow -> denormalize with the sticky bits, PE / UE / OE, C1 = rounded up).
`fpu_arith.v` keeps the sequential path; the fast units are new modules sharing its functions (cls, lzc64, the
rounding equations moved into an include). The FPU tests check both against the host's x87 (below).

## Ordering

- **Dispatch in program order** (fpu.v still decodes one instruction at a time); stack state (TOP, the empty bits,
  pointers, C3..C0 for non-arithmetic instructions) changes at dispatch, as today.
- **Results finish out of order** (an add is shorter than a multiply): each operation carries the physical register
  it writes (named at dispatch); a scoreboard bit per physical register marks a pending value. An instruction that
  reads a pending register waits (RAW); a new write to a register still pending waits too (WAW - rare).
- **Flags in program order:** PE / UE / OE are ORed into the status word as each result lands (an OR does not care
  about order). C1 (round-up of the last arithmetic instruction) is written only by the youngest arithmetic
  operation and only if no later instruction set C1 (as the C3u5 overlap does).
- **One register write port:** a result is written straight to the register file when port A is free and nothing
  older is queued; otherwise it waits in an 8-entry queue (`fq_*`) and is written in arrival order.

## As built (phase 2)

- `hw/rtl/fpu/fpu_fpipe.v`, one unit for add / subtract / multiply. Add: swap + align + add, normalize (2 stages);
  multiply: DSP product in 3 stages, normalize. Both share one rounding unit (S_RND, S_RND2 - 2 stages): an add's
  result is out 4 cycles after it enters, a multiply's 6. An add / subtract may not enter 2 cycles after a multiply
  (both would reach the rounding stage together): fpu.v holds it a cycle in X_EXEC (`fp_hold`, `mh`); simulation
  reports a violation.
- fpu.v feeds the unit combinationally from X_EXEC (`fpi_*`); the operation's tag is { number mod 16, register }.
  `fp_pend` (one bit per physical register) is the scoreboard; an instruction that is not on the fast path, or whose
  operands are pending, waits in X_DRAIN until nothing is in flight.
- Measured (sim/fpu_bench/mp3_bench.S, cycles per instruction, C3u5 -> phase 2): dependent fadd 7.9 -> 7.9,
  fmul 12.8 -> 12.8, fld+fmul+faddp 8.7 -> 7.1, MP3 synthesis 6.2 -> 5.6, its x87 part alone 7.1 -> 5.3. The rest of
  the loop's gain waits on core 2 (an x87 instruction after integer code still waits for an empty pipeline: phase 4).

## As built (phases 3 and 4)

- **Phase 3, renaming:** `rmap[r]` (fpu.v) is the storage slot of absolute register r (TOP + i). Reads (ST0, ST1,
  ST(i)), the write tasks (`rwx` maps, `rwxs` takes a slot), the tag word, `fp_pend` and the fast path's tags are all in
  storage terms; the empty bits and TOP stay absolute. FXCH (D9 C8+i, and the DD alias) swaps two entries - no data
  moves - and runs beside pending results (`fxch_ok`, `acc_ok`). The map is reset only with the FPU (FNINIT keeps it:
  FNSAVE shows stale contents of empty registers as before).
- **Phase 4, FPU:** busy drops in X_EXEC when the instruction ends there for sure (`x_quick`: fast-path arithmetic,
  FLD m32 / m64 / ST(i), FXCH - only with all exceptions masked, so nothing it does can raise #MF for the next one),
  and X_DONE takes the next start (`x_accept`): 2 cycles an instruction instead of 3. `idle` and the new `busy_run`
  keep the strict meaning (FWAIT; core 2's end / #MF decisions, which are on its commit path). A one-dword operand
  that arrives with the start goes straight to X_PREP / X_EXEC (no X_IN).
- **Phase 4, core 2:** D8-DF are in the fast-length decoder (an ESC every 2 cycles instead of 3); a one-dword x87
  operand (D8 / DA memory forms, FLD m32, FILD m32) is loaded by A as an ordinary load and W starts the FPU with it
  (`C4_NO_ESCLD` builds without) - it waits while an older x87 instruction that reads / writes memory itself is in X / W,
  and if it faults W reads the operand itself as before (#NM / #MF first, then the fault with the FPU's abort);
  W's own piece reads no longer complete a load waiting in A, and #NM / #MF wait for a read in flight before the
  redirect, as W's faults do (a younger operand load's late data was taken by the #NM delivery's IDT read: x87irq);
  integer and x87 instructions interleave: an ESC may queue behind anything, anything behind register-form ESCs
  except FNSTSW AX / FWAIT (`C4_NO_ESCMIX` builds without).
- **Fast store (after phase 4):** FST / FSTP m32 / m64 with exceptions masked go X_EXEC -> X_STR, which rounds the
  registered ST0 (`ar_a`) to single / double by the rounding control when it is normal and the result is a normal of
  the target (PE, C1 = rounded up); otherwise X_STR starts fpu_arith's A_ROUND as before. 13 -> 8 cycles (board
  profile at 44 kHz: FST m32 was 14 % of all samples). `fpu_programs.py --stores` (range limits, carries, ties, all
  rounding modes) in regress.sh.
- tb_fpu `+tight` (starts as early as core 2 gives them) and `+dinst` (the operand with the start); regress.sh runs both.
- Measured (sim/fpu_bench/mp3_bench.S, cycles per instruction): phase 2 -> 3 -> 4: MP3 synthesis 5.6 -> 4.9 -> 2.7
  (65 cycles a loop body, from 134), x87 only 5.3 -> 4.6 -> 3.1, FXCH 3.2 -> 3.2 -> 2.0, fld m32 + fstp 4.2 -> 4.2 -> 2.5,
  fld+fmul+faddp 7.1 -> 7.1 -> 5.3. Dependent chains are unchanged (fadd 7.8, fmul 9.9: the unit's latency).

## Phases

1. **Fast add and multiply unit** (`fpu_fpipe.v`; tested by `sim/fpu/tb_fpipe.v`): pipelined, one operation per cycle, standalone
   testbench against fpu_arith on random vectors (bit-exact results, exceptions, C1) - no fpu.v change yet.
2. **Issue from fpu.v:** dispatch fast-path instructions to the units without waiting (scoreboard, write-back by
   tag, drain before anything else). FXCH on a pending register waits. Tests: tb_fpu random programs (normal and
   +ovl modes - with the next opcode shown early, as core 2 does), regress.sh, run_x87irq.sh, the MP3 benchmark.
3. **Register renaming for FXCH:** an 8-entry map from stack slot to storage; FXCH swaps two map entries (no data
   moves, nothing waits); FNSAVE / FSTENV / the tag word read through the map. Tests as phase 2.
4. **Core 2:** let x87 instructions issue every cycle when the FPU accepts them (today one per ~3 cycles: C12's
   ESC-behind-ESC rule still has W run each one; the FPU's start must take one per cycle).
Each phase: lockstep-clean, then timing checked out of context (the FPU had ~2 ns of slack in its last OOC run) and
on a board build. Expected (MP3 synthesis loop): phase 2 ~110 cycles, phase 3 ~90, phase 4 ~70 (from 149).

## Risks

- Timing: the units are new logic on the 50 MHz clock; the rounding stage is the deepest (it is two stages today).
- Abort: core 2 aborts an x87 instruction on a fault on its memory operand - only loads / arithmetic with a memory
  operand, which fault before dispatch to a unit (the operand arrives first), so nothing in flight is affected.
- Interrupts / lazy FPU switching (Windows' #NM, FNSAVE): FNSAVE drains first. run_x87irq.sh covers it.
