# Core 3 x87 FPU, rebuilt for 75 MHz and low area (`hw/rtl/fpu3/`)

Branch `fpu75` (from newcore 39ac828). Replaces, for core 3 only, the FPU of core 2 (`hw/rtl/fpu/`: fpu.v, fpu_arith.v,
fpu_fpipe.v, fpu_decode.v, fpu_ucode.vh - 17.4k LUTs, 16 DSP, paths of up to 39 logic levels, its own 66.7 MHz clock).
Core 2 keeps `hw/rtl/fpu/` unchanged. This note is the design (written before the build); the "As built" section at
the end records what changed while building and the measured results.

## Goals

1. Every path at most 12 logic levels, so the FPU runs on clk_cpu (75 MHz, 13.333 ns) and the clock crossing becomes a
   same-clock FIFO.
2. Area well under half of today: target <= 7k LUTs, by using the chip's spare DSP48E1s (the multiplier), block RAM
   (decode table, microcode, constants) and LUT RAM (the register file) instead of LUT logic.
3. No loss of x87 speed on the common operations (FADD / FSUB / FMUL with register, m32, m64 operands, FLD / FST(P),
   FXCH, FCOM / FNSTSW): add and multiply pipelined, one operation per cycle.
4. Bit-exact with the old FPU (which matches the 486 / the host x87 on its tests) in everything: rounding modes,
   precision control, denormals, all exception flags and masked responses, stack faults, tag word, FSAVE / FRSTOR /
   FSTENV layouts, BCD, integer conversions. Transcendentals run the same microprograms with the same arithmetic,
   so their results are the same as before.

## Interface

`fpu3` has exactly the ports of `fpu` (start / abort / opcode / op16 / pm / ip / cs / dp / ds, din / din_valid,
dout / out_valid / out_word / out_skip / dout_ack, busy / busy_run / idle, ax_we / ax, ferr, status, control,
unimpl) and the same protocol, so `c3_fpx` (hw/rtl/cpu/core3/c3_fpu.v) instantiates it in place of `fpu` and
sim/fpu/tb_fpu.v-style testbenches drive it unchanged. The only behavioural difference at the interface: `busy`
may drop while earlier instructions still run (as `fpu` already did for its fast path); `idle` keeps the strict
meaning (nothing running, all results and flags written).

## Structure

```
 start/opcode ──► ACC: IR, piece buffer PB0 ──► decode index ──┐
                                                               ▼
                         ┌────────── UOP ROM (BRAM, 1024 x 72, registered output) ◄── upc (microcode)
                         ▼
   RN: rename / check  — physical slots = rmap[(TOP + i) & 7]; empty / full checks (stack faults -> fault
                         routine); branch conditions; next UOP address; PB0 -> PB1
                         ▼
   IS: issue           — RF read (LUT RAM, 2 ports) + forwarding from the result register; memory operand
                         conversion (m32 / m64 / m80); constants (BRAM); scoreboard / write-slot / fast-or-slow
                         decision; TOP / empty / rename updates; simple operations done here (MOV, FXCH, FXAM,
                         control words, environment)
                         ▼
   fpu3_arith          — FAST mode: pipelined, one op per cycle
                           ADD/SUB/CMP/CVT/RND:  A1 align ─ A2 add ─ A3 normalize ─ R round
                           MUL:                  M1 M2 M3 (DSP chains) ─ M4 CSA + carry 1 ─ M5 carry 2 ─ R round
                         SLOW mode: one op at a time through the same stages plus
                           P1 normalize operands, SP special cases, DV divide / sqrt / partial remainder,
                           D1 D2 denormalize (tiny results), OUT result kinds, PK pack m32 / m64
                         ▼
   WB: result register ─► RF write port, class cache, flags (OR), C1 (youngest op), CC, store buffer OB
```

### Register file (LUT RAM)
- 32 x 80 bits, one write port, two asynchronous read ports (RAM32M: 14 x 4 = 56 LUTs): slots 0-7 the stack's
  physical registers (renamed through `rmap`, as the old FPU), 8-15 the microcode temporaries T0-T7, 16 MS (a
  converted memory operand), 17-19 scratch (FIST / FBSTP / FXTRACT / FPREM / transcendental setup).
- A class cache per slot (LUT RAM, written with the data from the result register): normal, "safe for the fast
  adder" (normal, exponent >= 44h), "safe for the fast multiplier" (normal, exponent >= 2000h), "safe for a fast
  m32 / m64 store" (normal, exponent in the single / double normal range), tag (valid / zero / special). The stack
  slots' tags are also kept in flip-flops for the tag word (FSTENV / FSAVE).
- Scoreboard: one pending bit per slot (an operation in flight writes it). A UOP that reads or writes a pending
  slot waits at IS; the result register forwards into IS in the cycle it is written.

### Decode and microcode (block RAM)
- One ROM of 72-bit UOPs (2 RAMB36). Entries 0-255: the first UOP of each instruction, indexed by
  `{mem, esc, reg}` (memory forms) or `{esc, reg}` / `{esc, reg, rm}` (register forms; rm only where it selects the
  instruction, D9 E0-FF, DB E0-E7, DA E9, DE D9, DF E0). Entries 256-1023: microcode routines.
- A UOP is horizontal: function (arith op / move / control), operand A / B and destination (ST0, ST1, ST(i), the
  push slot, T0-T7, MS, the memory operand, a constant), constant index, stack effect (TOP delta, empty-bit marks),
  stack checks (ST0 empty, ST(i) empty, ST1 empty, push slot full) with a fault target, format / precision,
  internal control word (037Fh for microcode), C1 / CC / flag handling, sequencing (end / next / jump / branch on a
  condition, loop counter).
- Simple instructions are one UOP (FADD ST,ST(i), FADD m32, FLD, FST, FXCH, FCOM, FCHS ...): decode ROM -> RN -> IS.
  Instructions with several steps (integer and denormal operands, FIST, FBLD / FBSTP, FXTRACT, FSCALE, FPREM,
  transcendentals, FLDENV / FSTENV / FRSTOR / FSAVE, stack-fault responses) jump into microcode.
- Constants (the transcendental coefficients, pi, log constants as hi / lo pairs, 1, 0) in a dual-port BRAM (both
  operands may be constants).
- `tools/fpu3_ucode.py` is the assembler: decode table, microcode, constants -> `hw/rtl/fpu3/fpu3_rom.vh`.

### fpu3_arith: one arithmetic unit, two modes
The old design had two copies of the arithmetic (fpu_arith, sequential, and fpu_fpipe, the fast path) - 14k LUTs.
fpu3_arith has one copy of each piece (aligner, adder, normalizer, multiplier, divider, rounder) used by both modes:

- **Fast mode** (issued every cycle): ADD, SUB, MUL, CMP / UCMP / TST, CVT (integer or denormal-real memory operand
  to extended: exact, through the adder's normalizer), RND to m32 / m64 (FST), RNDI (FRNDINT / FIST step 1), INT
  (FIST step 2). Only with all exceptions masked and operands that cannot produce a special case: both normal and in
  the exponent range where the result cannot be tiny (adder: exponents >= 44h; multiplier: >= 2000h; stores: the
  target format's normal range). IS decides from the class cache. Results leave in fixed latency: adder path 4
  cycles after IS, multiplier path 6 (an adder-path op may not issue 2 cycles after a multiply: shared rounder).
- **Slow mode** (everything else: special operands, unmasked exceptions, DIV / SQRT / PREM / SCALE, tiny results):
  IS waits until the pipe is empty, issues the op and waits for its result; a small FSM runs it through the same
  stages with the extra steps of the old fpu_arith (operand normalization, the special-case table, the 1-bit-per-
  cycle restoring divider / square root, the denormalizing shift, unmasked over / underflow, packing). Stack effects
  of a slow op are applied when it completes (pop only when the destination is written, as before).

Stage budget (logic levels, Artix-7: a CARRY4 counts as one level):

| stage | work | levels (budget) |
|---|---|---|
| IS | slot read (LUT RAM), forwarding mux, operand select; exponent differences both ways (18-bit) | 11 |
| A1 | swap by exponent, align shift (67 bits, sticky), mantissa compare for equal exponents (2 x 32-bit) | 11 |
| A2 | 68-bit add / subtract, carry-select halves (34 bits), operand swap for equal exponents | 11-12 |
| A3 | leading-zero count (67 bits) + left shift; exponent - z (both +0 / +1) | 11 |
| M1-M3 | 4 rows a_i(17) x B(64), each a chain of 3 DSPs (24-bit chunks of B, C-port add of the previous >> 24) | 1 (DSP) |
| M4 | 4:2 compression of the rows (2 levels) + 128-bit add, first half (carry-select 32-bit segments) | 11 |
| M5 | carry resolution, second half + 1-bit normalization | 6 |
| R | rounding: round / sticky / lsb by registered masks, inc decision, increment (prefix AND, no carry chain), carry, exponent select, overflow -> inf / max, packed m32 / m64 | 11-12 |
| DV | restoring divide / sqrt step: 70-bit compare-subtract as two 35-bit carry-select halves | 12 |
| SP / D1 / D2 / OUT / PK | slow mode only, each registered | <= 10 |
| RN | 3-bit adds, rmap mux, empty mux, check, next-address mux into the BRAM | <= 10 |

Latency (from IS to the result in the result register, which forwards to IS): FADD 4 -> a dependent FADD every
5 cycles; FMUL 6 -> every 7 cycles. Old FPU at its 66.7 MHz clock (c3n_fpt): FADD 4.15, FMUL 6.19 FPU cycles = 4.7 /
7.0 CPU cycles at 75 MHz. Independent operations: one per cycle (the CF interface delivers one per 2 cycles).

### Multiplier (DSP48E1)
A = a3:a2:a1:a0 (13, 17, 17, 17 bits) on the 18-bit B ports, B = b2:b1:b0 (16, 24, 24 bits) on the 25-bit A ports.
Row i = a_i x B by a chain of 3 DSPs: P_i0 = a_i b_0, P_i1 = a_i b_1 + (P_i0 >> 24), P_i2 = a_i b_2 + (P_i1 >> 24)
(the C port; the low 24 bits of P_i0 / P_i1 are final). 12 DSPs, all with input and P registers. The four rows
(weights 2^0, 2^17, 2^34, 2^51) are added in fabric: 4:2 compression then a two-stage carry-select adder; only the
top 67 bits and a sticky bit go on to the rounder.

### Exceptions, precision, rounding, flags
- Precision control / rounding control / masks are taken from CW at issue and travel with the op (microcode UOPs
  may force 037Fh, as the old microcode did).
- Fast mode cannot raise IE / DE / ZE / UE (it only takes operands for which they are impossible) and never has an
  unmasked exception. PE / OE come from the rounder; flags are ORed into the status word when a result is written
  (order does not matter). C1 = "rounded up" is written only by the youngest C1-writing instruction (a sequence
  number per op; an instruction issued later that sets C1 itself makes older results' C1 stale), as the old FPU did.
- Slow mode reproduces fpu_arith exactly: classification (zero, finite, infinity, QNaN, SNaN, unsupported), NaN
  propagation (the larger significand, positive on a tie), invalid operations, zero divide, denormal operand
  (unmasked: nothing written), masked / unmasked overflow (wrap by 24576, beyond the wrap: infinity), masked
  underflow (denormalize with sticky, UE only when inexact), unmasked underflow (wrap), memory formats (unmasked
  over / underflow: nothing stored, only OE / UE).
- Stack faults are found at RN (the UOP names the slots it needs); the instruction jumps to its fault routine in
  microcode, which sets IE + SF, C1 (1 = overflow) and does the masked response (indefinite into the destination,
  the stack effect, indefinite stored for stores, CC = 111 for compares) or nothing when IE is unmasked.

### Memory operands and stores
- Load pieces go to PB0 (3 dwords; FLDENV / FRSTOR: PB0 7 dwords + a 20-dword image RAM, LUT RAM). At RN -> IS the
  operand moves to PB1. m32 / m64 normals, zeros, infinities and NaNs are converted at IS (re-bias, explicit J,
  SNaN -> quiet + IE); m80 is raw; integers and denormal reals go through the adder's normalizer (CVT, exact) into
  MS first (one extra UOP, fast mode).
- Stores: the result goes to the output buffer OB (3 dwords) instead of the register file; m80 / control words /
  the environment are written at IS; the FSAVE register image comes from a 40 x 16 image RAM filled by a
  microcode loop (as before). `out_skip` when an unmasked exception suppresses the store.
- Store-class instructions issue only with nothing in flight, so ABORT (a store piece faulted) restores the state
  saved at the instruction's start exactly.

### BCD
FBSTP: RNDIF + INT (magnitude) + a range check in microcode, then an iterative binary -> BCD unit (shift-add-3,
60 steps, no carry chains). FBLD: the reverse (shift right, subtract 3; 60 steps) into a 64-bit integer, then CVT.

## Area estimate (LUTs)

| unit | estimate |
|---|---|
| register file + class cache + scoreboard | 150 |
| front end, decode / sequencer, RN, IS operand muxes, memory conversion | 1100 |
| stack state, status / control words, pointers, environment, FSAVE / FRSTOR image, OB | 800 |
| fpu3_arith adder path (A1-A3) | 1100 |
| multiplier fabric (M4, M5) | 450 |
| rounder R + slow OUT / PK | 700 |
| slow mode: P1 normalizer, special cases, divider / square root, D1 / D2 | 1000 |
| BCD unit | 150 |
| total | ~5500 (target <= 7000) |

DSP: 12 (old 16). Block RAM: 2 RAMB36 (UOP ROM) + 1.5 (constants) (old 1 RAMB36 + 1 RAMB18).

## Verification plan

1. fpu3_arith alone against fpu_arith (`sim/fpu3/tb_arith.v`): random operands of every class, every op (ADD SUB MUL
   DIV SQRT ROUND RNDINT SCALE PREM PREM1, CMP), every fmt / precision / rounding / mask combination, both modes
   where eligible, back-to-back in fast mode; plus the host vectors of tools/fpu_vectors.py (tb_fpu_arith format).
2. fpu3 alone: the tb_fpu.v programs (tools/fpu_programs.py: random, fast-path, stores, overlap, core-2 timing;
   tools/fpu_trans.py: transcendentals within 2 ulp) on a copy of tb_fpu.v without the old FPU's internal probes;
   plus a differential testbench running fpu and fpu3 side by side on random instruction streams (state compared
   after every instruction: status word, tag word, registers, stored data).
3. In the system: `DEFINES=CORE3 sim/fpu/regress.sh` step 4 (fpu_cpu, --paging, --switch), the lockstep regression
   (`B=build2 tools/core3/reg_par.sh OUT 6`: everything MATCH but c2_orph_irq), tools/lockstep/run_x87irq.sh,
   c3n_fpt cycles before / after.
4. Timing: OOC synthesis of fpu3 alone at 13.333 ns (levels per stage), then of the core with the FPU on clk_cpu;
   then a board build (fpga/build/ck_F75a, BUILD=release DEFINES="SYS59 CORE3"), not programmed.

## FPU3N unit interfaces

This section is the contract between the datapath half (units 1-3: fpu3n_mul, fpu3n_dp, fpu3n_div) and the
control half (units 4-6: fpu3n_rf, fpu3n_ucode, fpu3n_ctl). The new FPU is selected by the define `FPU3N`; fpu3
and FPU_OLD stay buildable. Changes to this section are made by agreement, and each change is logged at the end
of the section.

### The control side sees one unit: `fpu3n_ex`

`fpu3n_ex` instantiates fpu3n_dp, fpu3n_mul and fpu3n_div. The control side instantiates only this module.

```
module fpu3n_ex #(parameter TW = 8) (
  input clk, rst_n,
  input kill,                 // drop everything in flight (abort / FINIT); no out_v for it afterwards
  // request (micro-op issue), IS stage
  input         in_v,         // accepted when the matching rdy below is 1
  input  [4:0]  in_op,        // op code, table below
  input  [79:0] in_a, in_b,   // extended { sign, exp[14:0], sig[63:0] }; must come from flops (at most a 2:1 mux of flops: register read / WB forward)
  input  [11:0] in_cw,        // control word bits 11:0 (masks 5:0, PC 9:8, RC 11:10); microcode passes 037Fh
  input  [1:0]  in_fmt,       // result format: 0 extended by PC, 1 single, 2 double, 3 extended 64-bit
                              //   (CVT / FIST / LDF: their own meaning, below)
  input  [1:0]  in_den,       // { b, a } came from a denormal m32 / m64 (DE), as fpu_arith
  input  signed [17:0] in_scale, // SCALE: the power of two; PREM / PREM1: as fpu_arith (n, flags)
  input  [TW-1:0] in_tag,     // returned unchanged: destination slot, sequence number, etc. (control's choice)
  output        rdy_add,      // registered; an add-path op (everything except MUL / DIV / SQRT / PREM*) may issue
  output        rdy_mul,      // registered; a MUL may issue
  output        rdy_it,       // registered; DIV / SQRT / PREM / PREM1 / SCALE may issue (the iterative unit is free)
  output        idle,         // registered; nothing in flight (for FWAIT / FNSTSW / FSAVE ordering)
  // result, one per cycle at most; results may complete out of issue order (use the tag)
  output reg         out_v,
  output reg [TW-1:0] out_tag,
  output reg [79:0]  out_r,   // extended value, or the packed / integer store image (fmt 1 / 2 / FIST) in [63:0] (BCD sign in [79])
  output reg         out_wr,  // 1: write out_r to the destination; 0: an unmasked exception suppressed the write
  output reg [5:0]   out_exc, // { PE, UE, OE, ZE, DE, IE } raised by this op (unmasked or not); control ORs them into SW
  output reg         out_c1,  // C1 (round up / FIST / ...), valid with out_wr
  output reg [2:0]   out_cc,  // { C3, C2, C0 } for CMP / UCMP / PREM*
  output reg         out_ccw, // 1: out_cc is to be written to SW
  output reg [63:0]  out_q,   // PREM*: quotient bits (C0 C3 C1 come from q[2:0], as fpu_arith)
  output reg         out_qrnd
);
```

All outputs are registered. No output depends combinationally on in_*.

### Op codes and latencies

The latency is counted in cycles from the in_v cycle to out_v, both at 75 MHz.

| op | name | what | latency |
|----|------|------|---------|
| 0 | ADD | a + b | 4 |
| 1 | SUB | a - b (reverse forms: control swaps a and b) | 4 |
| 2 | MUL | a * b | 6 |
| 3 | DIV | a / b | <= 40 target, iterative (old: 74) |
| 4 | SQRT | sqrt(a) | <= 40 target, iterative (old: 76) |
| 5 | ROUND | a rounded to fmt / PC / RC: FST, FLD conversion of a wider value | 4 |
| 6 | RNDINT | FRNDINT | 4 |
| 7 | RNDINT_ND | round to an integer, no DE (FISTP's first step in the microcode) | 4 |
| 8 | SCALE | a * 2^scale (FSCALE) | 4 + special |
| 9 / 10 | PREM / PREM1 | one partial-remainder call, as fpu_arith | iterative |
| 11 / 12 | CMP / UCMP | compare: out_cc / out_ccw, out_wr = 0 | 4 |
| 13 | CVT | a[63:0] -> extended, exact (fmt[0] = 0: two's complement integer, exp a[78:64]; fmt[0] = 1: magnitude, sign a[79]) | 4 |
| 14 | FIST | to an integer: fmt 0 m16, 1 m32, 2 m64, 3 BCD magnitude (out_r[79] = sign) | 4 |
| 15 | LDF | m32 (fmt 1) / m64 (fmt 2) raw in a[63:0] -> extended; DE for a denormal, IE for an SNaN | 4 |
| 16-31 | reserved | for microcode helpers (BCD digit step, FXTRACT, mantissa / exponent ops) by agreement | |

The latencies above are for normal operands and results in range. Every op also handles special operands
(zero / infinity / NaN / unsupported / denormal) and tiny or huge results with fpu_arith's exact rules. The
datapath does this itself, through the same shared stages, by taking extra passes. While a pass runs, the rdy
outputs are low, so the extra passes only add latency (target: +2 to +6 cycles) and nothing else changes for the
control side. The control side never needs to classify operands for correctness. It may still do so to choose
microcode, for example in the transcendentals.

### Issue rules

- At most one op per cycle. An op issues when `in_v` is 1 and the `rdy_*` output for its class is 1.
- After a MUL issues, `rdy_add` falls for exactly the cycle that would collide on the result port. MUL -> MUL and
  ADD -> ADD may issue back to back.
- DIV / SQRT / PREM / SCALE are one at a time (`rdy_it`). Add-path and MUL ops may issue while one of them runs,
  except while it uses the shared adder (then `rdy_add` / `rdy_mul` drop).
- `kill` drops everything in flight. The rdy outputs are 1 again two cycles later.

### What the control side provides

- Operands: in_a / in_b come from flops in the issue cycle. The register file / tag read happens one cycle earlier
  (RN or IS), so the datapath's first stage gets the whole 12-level budget. A single 2:1 forward mux (the WB result
  register, the value returned in `out_r`) is allowed in front.
- Precision / rounding / masks: in_cw from the user CW or 037Fh, chosen by the micro-op (a cw_sel bit).
- Memory loads: the control side passes raw memory data (m32 / m64 in a[63:0] for LDF; integers for CVT with a[78:64]
  = 403Eh and the sign extension done). m80 goes straight to the register file. The store image comes back in out_r.
- Micro-op word fields the datapath consumes: op[4:0], fmt[1:0], cw_sel, a_src / b_src (control-side register
  selectors), den[1:0] (from the load), scale[17:0] (or an index / immediate), tag fields. Exceptions /
  write-suppression come back per op. The SW update (ES, B, TOP, C-bits) and the unmasked-exception response (no
  write, no pop) are the control's job, using out_wr / out_exc / out_cc.

### fpu3n_div inside fpu3n_ex (decided, for unit 3)

fpu3n_div does not round. It develops the quotient or root bits and the remainder. fpu3n_dp does everything else
for DIV / SQRT / PREM / PREM1:
- specials, normalizing a denormal operand first, exponents and signs;
- for PREM, normalizing the remainder through the add path;
- rounding and packing, in its rounder S_D1 / S_D2 / R.

SCALE stays in fpu3n_dp: it is only an exponent add.

The port replaces fpu3n_dp's radix-2 loop. See hw/rtl/fpu3/fpu3n_dp.v: the S_SP arms OP_DIV / OP_SQRT / PREM, then
S_IT, S_IE0 and S_IE.

```
fpu3n_div (input clk, rst_n, kill,
  input         start,          // one cycle; fpu3n_dp's slow FSM waits for done
  input  [1:0]  op,             // 0 DIV, 1 SQRT, 2 PREM, 3 PREM1
  input  [63:0] na, nb,         // significands, normalized (bit 63 = 1); SQRT uses na only
  input         xa0,            // SQRT: a's (biased) exponent bit 0 (odd: radicand = na / 2, as dv_rad now)
  input  [6:0]  nq,             // PREM: quotient bits to develop = scale[6:0] + 1 (dv_it from 67 - scale[6:0] to 67);
                                //   DIV / SQRT: 68
  output reg    done,           // one cycle
  output [67:0] q,              // as dv_q after the loop: DIV q[67] = 1 if na >= nb; SQRT 68 root bits
  output        stk,            // remainder != 0 (dv_rem != 0)
  output [64:0] rem,            // PREM: the final partial remainder (dv_rem[64:0]; fpu3n_dp uses rem[64:1])
  output        rnd);           // PREM1: round the quotient up (S_IE0's ie_rnd: rem >= nb/2 rule with q[0])
```

fpu3n_dp then forms `sr_s / sr_e / sr_m = { q[67:2], |q[1:0] | stk }` (or the `q[66:1]` form) exactly as S_IE does
now. That keeps the rounding bit-exact by construction, and fpu3n_div can be verified on bit vectors alone, against
the radix-2 loop. Latency is the div agent's choice; the interface target is <= 40 cycles.

### Changes (log)

- rdy_add / rdy_mul / rdy_it are one signal for now (a one-entry holding register in fpu3n_ex is empty). A slow-only
  operation enters fpu3n_dp only with its pipe empty, and blocks issue (rdy falls once the next request waits) until
  it is done. Add / mul do not overlap DIV yet.
- fpu3n_div rounding split decided (section above).
- fpu3n_ex as built (315932b).
  - Latencies, counted from the in_v cycle to the out_v cycle: the add path (ADD / SUB / ROUND / RNDINT / CMP /
    UCMP / CVT / LDF) 5, MUL 7, measured. The table above said 4 / 6; it counted from P0. These are the same
    latencies fpu3 has today.
  - The out_* outputs are a 2:1 mux after flops (the datapath's out registers or LDF's), not flops.
  - CMP / UCMP with IE give out_cc = 111 and out_ccw = IM. fpu.v's control writes 111 even when IE is unmasked, so the
    control half has to set 111 itself then. An unmasked DE gives out_ccw = 0. A quiet NaN raises nothing, not even
    DE, as in fpu.v.
  - FIST was never used by fpu3 and was wrong in fpu3_arith: its operands were swapped in A1. It is fixed in fpu3n_dp
    and tested in tb_ex. fpu3_arith is unchanged because fpu3 does not use FIST.
- fpu3n_div (proposed by the div agent, branch fpu75div; no port change, only contract details):
  - na must also be valid in the cycle before start (the unit loads it while idle, so start is already the first
    step). fpu3n_dp's w_na is: it is set before ss reaches S_IT. na / nb / op / xa0 / nq are held until done.
  - Outputs hold from done until the next start; rem is meaningful for PREM / PREM1 only.
  - Optional, for fpu3n_dp: nq < 68 also works for DIV and SQRT (SQRT: even, >= 4). q then holds the top nq bits of
    the 68-bit result, right-aligned, and stk covers everything below. fpu3n_dp would use `q << (68 - nq)`.
    The rounding is unchanged if nq >= precision + 2, so precision 24 / 53 could use nq = 26 / 56:
    - DIV 19 / 34 cycles instead of 40;
    - SQRT 18-19 / 33-34 cycles instead of 39-40.
- Integration (branch fpu3n, phase 1):
  - fpu3n_div is in fpu3n_dp, the radix-2 loop is gone. S_SP registers start / op / nq (w_na was valid in S_SP);
    S_IT waits for done; S_IE reads q / stk / rem / rnd straight from the unit (no dv_q / dv_rem copies; out_q =
    the unit's q, forced to 0 unless the op went through it). DIV / SQRT use the reduced nq: 26 / 56 / 68 for
    precision 24 / 53 / 64 (fmt 1, fmt 2, or fmt 0 by PC; PC 01 counts as 53, as the rounder does).
  - New outputs of fpu3n_ex (and fpu3n_dp): `pre_v` / `pre_tag`. A fast result (the add path at A2, the multiplier
    at M4) and LDF's own path announce themselves exactly two cycles before their out_v. Slow results come without
    it. fpu3n_ctl uses it for an early wake-up (below). tb_ex checks it.

## Status / hand-over (as built, step 1 of 2)

### What is built and verified (branch fpu75)

`fpu3.v` is NOT yet the UOP-ROM control described above. Step 1 took fpu.v's proven control (instruction FSM,
stack renaming, environment, microcode, BCD) and replaced its two arithmetic units (fpu_arith + fpu_fpipe) by the
new `fpu3_arith`:

- `hw/rtl/fpu3/fpu3_arith.v`: one adder / normalizer / DSP multiplier / divider / rounder. Fast mode is pipelined
  (add 4, mul 6 cycles); slow mode steps the same stages. It is bit-exact with fpu_arith
  (sim/fpu3/tb_arith_diff.v: random slow vectors plus fast candidates back to back, several 10^4 per seed). Slow
  requests that the fast pipe can do exactly (masked, normal, in range: add / sub / mul, ROUND, RNDINT) take it.
  Slow operands come on their own port (`in_sa` / `in_sb`, registers in the caller).
- `fpu3.v` changes beyond the swap:
  - `is_norm` (the fast-path class) narrowed to exponents 2000h-5FFFh;
  - registered ST0 / ST1 signs (`k0_s` / `k1_s`) and `k0_snan_or_bad` in the FSCALE / FYL2X / FPATAN / F2XM1 tasks.
- Integration:
  - core 3 runs fpu3 on clk_cpu (cpu_core3 `fclk = clk`, arty_pc_top `clk_fpu = clk_cpu`);
  - c3_fpu crossings are one register each;
  - `FPU_OLD` restores fpu.v in clk_fpu with two-flop synchronizers (`C3_FPU_ASYNC`, also set by `C3_FPCLK`);
  - build_pc.tcl: the clk_fpu constraints and the arith AREA strategy only with FPU_OLD.

Numbers (core3-work/runs/fpu75):

| | old fpu.v | fpu3 (step 1) |
|---|---|---|
| fpu3_arith alone (ooca1) | fpu_arith + fpipe: ~11.7k | **5,714** LUTs, 2,810 FF, 12 DSP; every stage positive slack at 13.333 ns (worst 2.37 ns) |
| whole FPU (ooc3) | 17,394 | **14,881** LUTs (so the control is ~9.2k), 12 DSP, 1.5 BRAM |
| worst slack at 13.333 ns, FPU alone | (closes ~66 MHz) | -0.080 ns (fwait: rmap -> fp_pend / wbs -> wa_en -> tg_d) |
| in core 3 OOC (oocc1, tools/core3/ooc_core3_f75.tcl) | | CPU groups all <= 12 levels, positive; FPU -1.429 ns, 22 levels |

All remaining failing paths are one family: the X_EXEC cycle of fpu.v's control reads a stack register (rmap ->
LUT-RAM -> tg / pend bypass), decides from it (class / fast-path / pending checks), and arbitrates the one write
port (wa_en -> pend_d / tg_d) in the same cycle: about 22 levels, 15.2 ns. This control is also ~9.2k of the
~14.9k LUTs. Neither goal (<= 12 levels, <= 7k LUTs) can be reached by patching it.

### Step 2 (not started): the control rewrite

Replace fpu3.v's control by the RN / IS / WB pipeline above. Keep fpu3_arith, c3_fpu, the port list and
fpu_decode.

1. Generator tools/fpu3_ucode.py -> hw/rtl/fpu3/fpu3_rom.vh:
   - per opcode, a decode entry (0-255): stack effect, operand sources, classes to check, fast / slow op, store
     format;
   - microcode for the multi-step instructions: FPREM loop, FXTRACT, FBLD / FBSTP, FSAVE / FRSTOR / FSTENV /
     FLDENV, and the transcendentals translated from tools/fpu_ucode.py (SINCOS_RED, SINCOS, F2XM1, LOG2, ATAN; same
     arithmetic, cw 037F).
2. RN: registered classes of the slots it names (class cache next to the RF); stack faults; the slot map; the next
   UOP address. No data read.
3. IS: one RF read (LUT-RAM) and a single forward from WB's result register -> fpu3_arith (fast / slow) or the
   simple ops (FLD / FXCH / FCHS / FABS / constants / tag word). No write decision may depend on data read in the
   same cycle (only on RN's registered classes).
4. WB: one result register -> the RF write port, flags, C1 by sequence number, the store buffer.
5. Verification is unchanged:
   - regress.sh with DEFINES=CORE3 (compare the trans / edge FAIL lists with fpu.v's, they must be identical);
   - lockstep reg_par.sh, run_x87irq.sh, c3n_fpt (tools/core3/fpt_cpi.py; before = FPU_OLD run in
     core3-work/runs/fpu75/fptold).
6. Area budget for <= 7k:
   - arith ~4.5-5k: trim the slow-mode muxes; the CVT / CMP / FIST paths replace control-side converters;
   - control ~2k: UOP ROM in BRAM, RF / T in LUT-RAM, no per-instruction wide muxes.
   - Control-side wide logic to remove (fan-in cones, ooc1/cones2.txt):
     - i2e integer converter (~0.9k) -> arith CVT;
     - u_st0 unpacker (~0.7k) -> arith normalization;
     - cmp0 (~0.6k) -> arith CMP;
     - FIST conversion -> arith FIST;
     - BCD (bbin / bbcd / bacc, ~1k) -> iterative through the adder;
     - the 2-port write arbitration (~2k).

## FPU3N units as built (datapath half)

Each unit is tested on its own and synthesized OOC on the build PC at 13.333 ns (tools/core3/ooc_fpu3n.tcl: inputs from
flops, register groups by name).

| unit | test | LUTs | FF | DSP | BRAM | max levels | worst slack |
|------|------|------|----|-----|------|------------|-------------|
| fpu3n_mul (64x64 -> 128, latency 5, 1/cycle) | sim/fpu3n/tb_mul.v: 75k random + edge products, exact, sticky | 360 | 603 | 12 | 0 | 11 (M4 / M5) | 6.98 ns |
| fpu3n_dp (fpu3_arith restaged: q_* slow steps, flat lzc, carry-select exponents / divider, registered decodes) | sim/fpu3/tb_arith_diff.v (DUT=fpu3n_dp, 10k x 9 seeds); fpu3.v + fpu3n_dp (FPU3N_DP): programs / fast / trans / edge identical to fpu3 | 5,735 | 3,062 | 12 | 0 | 12 | 3.83 ns |
| fpu3n_ex (fpu3n_dp + issue / holding register + LDF) | sim/fpu3n/tb_ex.v: ops 0-15 issued whenever rdy, random gaps, 8k x 6 seeds, 0 failures | 5,997 | 3,384 | 12 | 0 | 12 | 2.31 ns |
| fpu3n_div (DIV / SQRT / PREM bits, radix-4 SRT, DIV 40 cycles) | sim/fpu3n_div/tb_div.v vs the radix-2 loop: 7M random + edge, plus tb_arith_diff through fpu3n_dp | 665 | 604 | 0 | 0 | 11 (c36) | 6.22 ns |

The area is still far from the target. fpu3n_dp is about 5.7k LUTs, against a budget of about 4.5k for datapath
plus divider. The datapath has no wide second copy any more. What is left is muxing for the slow steps, the special
results (kval), the rounder's packing and FIST range checks, and the radix-2 divider (about 0.3k). Trimming comes
next.


### fpu3n_div (as built)

`hw/rtl/fpu3/fpu3n_div.v` (branch fpu75div). It uses the port of "fpu3n_div inside fpu3n_ex". q / stk / rem / rnd are
bit-exact with fpu3n_dp's radix-2 loop.

**Method**: radix-4 SRT, digits -2..2, one digit a cycle.
- Carry-save residual: 72 bits, 3 integer + 69 fraction.
- Division and square root share one digit-selection table.
  - Its estimate is 7 bits of ws + wc: 4w, 3 integer + 4 fraction bits.
  - It is indexed by 4 bits: nb[62:59] for division; for square root, the partial root S saturated to [1/2, 1).
  - Thresholds (units of 1/16):
    - k >= 2 from a per-index table, 12..22;
    - k >= 1 at 4 / 6;
    - k >= 0 at -5 / -7;
    - k >= -1 from a per-index table, -13..-24.
  - sim/fpu3n_div/qsel_design.py derives the table and checks it by interval analysis: for d in [1/2, 1), and for
    every square-root step with S0 = 3/4.
- Square root:
  - uses the residual scaled by 1/2: w' = 4w - k (S + k 4^-(j+1) / 2);
  - the first digit comes from na's top 5 bits at start (S1 = 3/4 + k1 / 4, and a constant into wc);
  - then 33 steps.
- S and S - 4^-j (SM) are formed on the fly.
  - Fraction-aligned; M2 is the slot marker.
  - G1 = k S or k SM (inverted for k > 0). G2 = the divisor multiple, or the k^2 pattern next to the slot.
  - Per bit: G1 is one LUT6 and G2 one LUT6. The 3:2 compressor's sum and carry share one LUT6_2 (instantiated).
- Quotient / root digits go into P / N shift registers.
- The final adder is 72 bits, in two 36-bit CARRY4 halves over two cycles, one LUT a bit.
  - It gives the residual's sign and zero, then q = P - N - (w < 0).
- PREM: the remainder is corrected (2r = 2w + 2d if w < 0).
- PREM1: rnd comes from the sign / zero of 2r - d, with q[0].
  - Both values are moved through the residual registers: "M2 <= R / 4", then ws <= M2 x 1 / x 2.

| op | cycles (start -> done) |
|----|------------------------|
| DIV (nq = 68) | 40 |
| SQRT | 40 (39 when a's exponent is odd) |
| PREM | floor(nq / 2) + 11, so 11..43 |
| PREM1 | floor(nq / 2) + 16, so 16..48 |

The old radix-2 loop took 68 + 2. DIV / SQRT with nq < 68 take floor(nq / 2) + 6 / + 5 (see the change log).

**Synthesis**: OOC on the build PC, sim/fpu3n_div/ooc_div.tcl (ooc_fpu3n.tcl plus a LUT-cone table and opt / place).
- 665 LUTs after synthesis, 655 placed; 604 FF; 23 CARRY4; 0 DSP; 0 BRAM.
- Every path is <= 11 levels. Worst slack at 13.333 ns is 6.22 ns after synthesis and 4.77 ns placed.
- Deepest paths: the adder halves (c36, zero groups); the residual step is 8 levels.
- Without the instantiated LUT6_2, Vivado's LUT count wandered between 652 and 812 on small RTL changes.
- fpu3n_dp with its loop replaced by fpu3n_div (sim/fpu3n_div/mkdp.py copy, not committed): 5,828 LUTs / 3,578 FF,
  against 5,604 / 3,063 with the loop.
  - So the divider costs about +220 LUTs and +500 FF net, for 40 cycles instead of 70.
  - Some FF can go in the real integration: dv_q / dv_rem need not copy q / rem.

**Tests**:
- sim/fpu3n_div/tb_div.v reproduces the radix-2 loop bit for bit and compares q, stk, rnd, and rem (PREM).
  - Operands:
    - patterned significands: short, long runs of ones, near the table's bucket edges;
    - na = nb, and exact quotients;
    - square-root edges near the selection buckets, and perfect squares;
    - PREM nq 1..64;
    - DIV / SQRT with nq < 68.
  - sim/fpu3n_div/run.sh runs it with Verilator over parallel seeds.
  - Results, 0 failures:
    - 5.0M vectors, about 1.25M per op;
    - the synthesis branch (SYNTH=1: CARRY4 / LUT6_2 models in prims_sim.v), 2.0M more;
    - earlier rounds, 10M more.
- End-to-end: sim/fpu3/tb_arith_diff.v with -DDUT=fpu3n_dp, on the mkdp.py copy of fpu3n_dp that uses fpu3n_div.
  - Compared against fpu_arith.
  - Random CW (all precision / rounding / mask combinations), all ops.
  - 720k slow vectors, 0 failures.
- sim/fpu3n_div/model.py is the bit-level Python model of the same algorithm, written before the RTL: 1.6M vectors.

## Phase 2 (spec, model-checked, not built): rare cases as passes through the fast stages

Status: spec for review. No RTL yet. The pass decomposition below is modelled bit-exactly in
`tools/fpu3n/p2model.py` and checked against the as-built FPU (fpu3n_ex, and fpu_arith for ops 0-10): 1,297,280
vectors, 0 mismatches (results below). The RTL step starts only after the user has reviewed this section.

### Why

fpu3n_ex is 6.1k LUTs (OOC, fpu3c f9994e5); fpu3n_dp is about 5.7k of it (cones, the build PC OOC n_dpb):
- The pipeline itself is about 2.5-3k: P0 / A1-A3 / R and M1-M5, the DSPs aside.
- The slow-mode machinery is about 2.3k: q (723), w (371), sr / d1 / d2 (~840), o (323), out (427), the
  special-result constants (kval / sp_k) and the S_* FSM.

That slow logic reproduces fpu_arith's rules with wide registers and muxes the pipeline already has. Phase 2 deletes
it. Every rare case becomes either a class-table answer of the control (no pass) or 1-4 passes through the fast
stages, sequenced by the control's microcode. Two rules make it bit-exact:
- a value is rounded exactly once (every pass before the last returns the unrounded internal value);
- the denormalization keeps the sticky (FIN shifts the unrounded value, then rounds).

### Internal format

IV = { s, e[17:0], m[66:0] }, 86 bits:
- e: two's complement, biased by 16383 like the extended exponent. Range needed: a normalized double denormal times
  a normalized double denormal (about -16445 x 2 below the bias) up to FSCALE's +65535 clamp: 18 bits.
- m: 64 bits (m[66] = J) plus round, guard, sticky (m[2:0]).

An extended value (stack, MS, the memory operand, a constant) is widened by the control at RD:
e = (exp field == 0) ? 1 : exp field, m = m64 << 3. A denormal therefore enters as an unnormalized value at
exponent 1 (its true exponent); a pseudo-denormal (J = 1, exp 0) the same way. No other conversion exists: a
temporary holds either a widened extended value or an IV, and fpu3n_ex treats both alike.

The register file grows from 80 to 86 bits (32 x 86 LUT RAM; slots 8-15 = T0-T7 hold IVs, the stack slots hold
widened extended values written by R with rnd = 1, so the 6 extra bits are 0 there). Stack reads for stores / FXAM /
moves use bits [79:0] as now (stack slots never hold an IV).

### Classes (the control's class cache)

A 4-bit class per register file slot, written at W together with the value (computed from the 80-bit write value;
for a T slot written by a rnd = 0 pass the class is "IV" and is never checked), plus one for the memory operand `mb`
(computed at the IDLE dispatch) and a 4-bit column in the constant ROM (generated by tools/fpu3n_ucode.py).

| code | class | condition (exp field e, significand m, J = m[63]) |
|---|---|---|
| 0 | ZERO | e = 0, m = 0 |
| 1 | MID | J = 1, 2000h <= e <= 5FFDh |
| 2 | LO | J = 1, 1 <= e < 2000h |
| 3 | HI | J = 1, 5FFEh <= e <= 7FFEh |
| 4 | DEN | e = 0, m != 0 (pseudo-denormals included) |
| 5 | INF | e = 7FFFh, m = 8000...0 |
| 6 | QNAN | e = 7FFFh, J = 1, m[62] = 1 |
| 7 | SBAD | SNaN (e = 7FFFh, J = 1, m[62] = 0, m[61:0] != 0) or unsupported (unnormal, pseudo-NaN / -inf) |
| 8 | IV | a temporary written with rnd = 0 (never checked) |

MID ends at 5FFDh, not 5FFFh: MID x MID must be unable to overflow, and 5FFFh x 5FFFh does (the model found 84
directed cases with OE unmasked). MID x MID and MID +- MID are neither tiny nor huge in any format 0 / 3 precision.

### The check at RD and the trap

Every ACT_EX word whose exop is 0-8, 11, 12 or 14 is checked at RD, from the classes of its two operands (cache
read with the same address and bypass mux as the register file data), its exop, fmt, den and cw.DM / cw.OM. The
group is a decode of exop; no micro-op field is added.

| group | exops | fast (one pass) when |
|---|---|---|
| GA | ADD, SUB | fmt 0 / 3, both operands in {ZERO, MID} (OE masked: also HI) |
| GM | MUL | fmt 0 / 3, both operands in {ZERO, MID} |
| GD | DIV | both operands in {ZERO, MID, LO, HI} |
| GF | SQRT, ROUND, SCALE | a in {ZERO, MID, LO, HI} (any fmt) |
| GR | RNDINT, RNDINT_ND | a in {ZERO, MID, LO, HI}, or a = DEN when DM is masked (RNDINT_ND: DEN always) |
| GI | FIST | a in {ZERO, MID, LO, HI, DEN} |
| GC | CMP, UCMP | both in {ZERO, MID, LO, HI, INF}, DEN too when DM is masked |

In addition, a word traps when den (the memory denormal flag of an operand) is set and DM is unmasked (for exops that
raise DE: not ROUND / RNDINT_ND / FIST / CVT). CVT, LDF, PREM / PREM1 and the new exops 16-22 are never checked
(FPREM's microcode classifies its own operands, below).

A trap kills the word in RD (it does not issue at IS), latches it (`tw`: the 106-bit word, its pc, the resolved
register addresses of a and b, the class codes of a / b and their signs into the existing ka_* / kb_* condition
flops, as ISF_CLS does) and jumps to the trap routine of its exop: a fixed entry `RARE + exop` in the ROM. Cost:
3 cycles (S fetch, RD, IS) before the routine's first word issues.

The routine reads the trapped operands through two new selectors SEL_TA / SEL_TB (codes 30 / 31: the latched
addresses), so it never depends on what the stack did meanwhile. It ends with `XRE`: the latched word executes once
more, unchecked, with the routine's override of exop and of its a / b selectors (the temporaries). Everything else -
destination, pops, marks, C1 / CC claims, setf, sequencing to the next word - comes from the latched word, so the
instruction completes exactly as the one-pass word would have. A routine that answers from the class table ends
with `XMOV` instead: the latched word's destination / pops / claims, with the routine's value (a constant, or an
operand with XF QUIET), flags and wr.

### Micro-op encodings (what changes in the 106-bit word)

The word format does not change. New values in existing fields:

| field | new value | meaning |
|---|---|---|
| exop (5) | 16 NORM | a + 0, A3 normalizes, rnd = 0: an IV (a denormal / pseudo-denormal becomes normalized, e < 1) |
| exop | 17 OPADD, 18 OPSUB | a +- b, A3 normalizes, rnd = 0: the unrounded sum as an IV; an exact zero gets R's zero sign (below) |
| exop | 19 OPMUL | a * b (M path), rnd = 0: the IV product |
| exop | 20 PREMV, 21 PREM1V | PREM / PREM1 whose injected pass returns an IV (rnd = 0) instead of rounding |
| exop | 22 CMPABS | CMP with both signs forced to 0 (two-NaN choice) |
| asel / bsel / dsel (5) | 30 SEL_TA, 31 SEL_TB | the trapped word's a / b (latched register file addresses) |
| cond (6) | 26 C_A_LO, 27 C_B_LO, 28 C_UM, 29 C_OM, 30 C_NAN2A, 31 C_FMT12 | class LO (or DEN) of a / b; cw.UM / cw.OM; the two-NaN choice (uc_gt, or uc_eq and a positive); the latched fmt is 1 / 2 |
| seq (3) | 7 SEQ_XRE | re-execute the latched word with this word's exop / asel / bsel (XMOV = act MOV with the same seq code) |

ROUND (exop 5) is the FIN pass and accepts an IV operand, so "round an IV once to fmt / cw" needs no new code: the
routine issues ROUND with the latched fmt. DIV / SQRT / SCALE likewise accept IV operands (from NORM).

FIST (exop 14) stays one request: fpu3n_ex runs RNDI and then INT by itself (the injected-pass mechanism DIV uses),
holding the rounding's PE / C1 in two flops and dropping them if INT raises IE.

### The fpu3n_dp pass word (inside fpu3n_ex, registered at P0, carried down the stages)

| bit(s) | name | meaning |
|---|---|---|
| 1 | mul | M path (else A path) |
| 1 | sub | effective operation subtract of b (with the signs) |
| 1 | rnd | R rounds (1) or returns the IV unrounded (0) |
| 1 | raw | A3 does not normalize (FIN, INT) |
| 1 | fin | P0 sets b = 0 at exponent emin(fmt) (RNDI: 16383); A1 computes the FIN flags from a's exponent |
| 1 | rndi | FIN for RNDINT / FIST: L from the exponent, no UE / OE, J-less result stays at exponent 0 |
| 1 | noswap | FIN with UE unmasked: b is a forced zero, nothing is shifted (the result is wrapped, not denormalized) |
| 1 | int | INT: A1 shifts by 16446 - e, range check |
| 2 | cmp | CMP / UCMP / CMPABS |
| 1 | cvt | CVT |
| 1 | zk | a zero result keeps the carried sign (FIN, PREM) instead of the subtraction rule |
| 1 | sc | P0 adds scale to a's exponent (SCALE) |
| 2+2+2 | fmt, pc, rc | as now |
| 2 | um, om | as now |

### The passes, stage by stage

- **ADD / SUB (one pass)**: as now. R's zero sign: an exact zero from an effective subtraction is +0 (-0 with
  RC = down); from an addition, the sign of the operands. This makes +-0 +- +-0 right without a class-table entry.
  The class rules guarantee the result is not tiny and, with OE unmasked, not huge.
- **MUL (one pass)**: as now, MID x MID only. A zero operand: P0's zero flag forces R's zero arm (sign a ^ b).
- **NORM**: x + 0 with A3 normalizing; output IV.
- **OPADD / OPSUB / OPMUL**: the one-pass datapath with rnd = 0. R bypasses rounding and returns { s, e, m[66:0] }
  (an 86-bit 2:1 mux in front of the out register).
- **FIN** (ROUND, the injected pass after DIV / SQRT, SCALE, RNDINT, FIST's first step):
  - P0: b = { s, emin(fmt), 0 }; SCALE adds the scale to a's exponent (3-input 18-bit add).
  - A1: with UE masked (or RNDI), the usual alignment: a value below emin is shifted right by emin - e with sticky
    (this is the denormalization). With UE unmasked: noswap, b is a forced zero, nothing moves. A1 also computes
    from a's exponent: tiny (e < emin, or e = emin and J = 0), huge (e > emax), eqmax (e = emax, the carry decides),
    and the wrap tests uwrap (e + 24576 < 1) / owrap (e - 24576 > emax, or = emax with carry).
  - A3: raw.
  - R: rounds at L (fmt / pc; RNDI: L = max(3, 66 - (e - 16383))). Then by the flags:
    - huge, OE masked: infinity or the largest finite by RC (as now); OE, PE, C1 = 1 for infinity;
    - huge, OE unmasked: exponent - 24576 (owrap: infinity), OE (PE if inexact);
    - tiny, UE unmasked: exponent + 24576 (uwrap: +-0 with UE PE), UE (PE if inexact);
    - fmt 1 / 2 with an unmasked wrap: no write, PE and C1 suppressed (fpu_arith's rule for memory formats);
    - tiny, UE masked: the denormalized result; its exponent field is 0, or emin when the rounding carried into J;
      UE only if inexact; RNDI: a J-less result has exponent field 0, no UE;
    - else: e (+1 on a carry);
    - fmt 1 / 2: packed to the m32 / m64 image (as now).
- **DIV / SQRT**: fpu3n_div's bits, then the injected FIN (fpu3n_ex's holding-register mux, as built). Every tiny /
  huge result is handled by that one FIN.
- **PREM / PREM1**: fpu3n_div's bits, then one injected pass PJ:
  - r + 0 (x = r, y = 0 at the remainder's exponent), or
  - b - r when PREM1 rounds the quotient up (half mode, scale[8]: b - a after the significand compare);
  - A3 normalizes; R rounds at fmt 3 (exact).
  - PREMV / PREM1V: PJ returns the IV (rnd = 0); the microcode follows with ROUND (FIN). FPREM's microcode uses the
    V form when an operand is LO or DEN (only then can the remainder be tiny).
- **INT** (FIST's second step, as fpu3n_dp's S_INTW now): A1 shifts by 16446 - e, raw, range check -> IE.
- **CMP / UCMP / CMPABS**: one pass on the widened operands (DEN included: unnormalized at exponent 1 compares
  right); +-0 = +-0 by A1's zero test.
- **CVT**: unchanged. **LDF**: unchanged (its own path in fpu3n_ex; not modelled).

### Sequences (the trap routines)

Class table first, in fpu_arith's S_SPECIAL order; then the passes.

| case | sequence (after the trap) | passes |
|---|---|---|
| SBAD operand (unsupported) | IE, indefinite (wr = IM) | 0 |
| NaN operand(s) | the NaN quieted (XF QUIET); IE for an SNaN (wr = IM); two NaNs: CMPABS a, b -> C_NAN2A -> the larger significand (a positive one on a tie) | 0 / 1 |
| invalid (inf - inf, 0 x inf, 0 / 0, inf / inf, sqrt(-x)) | IE, indefinite | 0 |
| x / 0 | ZE, +-inf (wr = ZM) | 0 |
| DE unmasked (DEN operand or den flag) | DE, no write | 0 |
| infinity / zero results (inf +- x, inf x y, inf / y, x / inf, ROUND / SCALE / SQRT / RNDINT of inf) | the constant or operand; DE if a denormal took part | 0 |
| FIST of NaN / inf / SBAD | IE, no write | 0 |
| CMP / UCMP of NaN / SBAD | IE / CC 111 | 0 |
| ADD / SUB not in GA (LO / DEN operand, HI with OE unmasked, fmt 1 / 2) | OPADD / OPSUB -> T0, ROUND T0 (fmt / cw of the latched word) | 2 |
| MUL not in GM | [NORM a -> T1] [NORM b -> T2], OPMUL -> T0, ROUND T0 | 2-4 |
| DIV / SQRT / ROUND / SCALE with a DEN operand | NORM a -> T1 [NORM b -> T2], XRE on T1 / T2 | 2-3 |
| PREM / PREM1 (FPREM's microcode) | NORM of a DEN operand; PREMV when a or b is LO / DEN, then ROUND | 1-4 |

ADD / SUB never need NORM: an unnormalized widened denormal adds right (the sum is normalized in A3 and rounded once
by FIN). The control never issues ADD / MUL with fmt 1 / 2 today; the model covers that case with the two-pass
sequence anyway.

Which flags come from where: IE / ZE / DE from the class table (DE is ORed into the final pass's flags when a
denormal took part and DM is masked), PE / UE / OE / C1 from the last pass's R. NORM / OP* / PREMV passes raise
nothing (their flags are not ORed: the routine's words have fl = 0).

### Cycle cost per case

In_v to out_v at 75 MHz, from the as-built latencies (add-path pass 4, MUL pass 6, a dependent pass +1 for the W
forward). "Trap" = 3 cycles. Common cases do not change.

| case | today's fast path | phase 2 |
|---|---|---|
| ADD / SUB, MUL, ROUND, RNDINT, SCALE, CMP, FIST, CVT with operands in their group | 4 / 6 | unchanged (4 / 6) |
| ROUND / SCALE whose result is tiny or huge (FST m32 / m64 of a small value, FSCALE to the edge) | slow FSM | 4 (one FIN pass) |
| DIV / SQRT with a tiny / huge result | div + slow FSM | div + 4 (unchanged from a normal result) |
| ADD / SUB with a LO / DEN operand (incl. a tiny result), or HI with OE unmasked | slow FSM | 3 + 5 + 4 = 12 |
| MUL outside MID x MID | slow FSM | 3 + 7 + 4 = 14; + 5 per DEN operand (+6 for two) |
| DIV / SQRT / ROUND / SCALE with a DEN operand | slow FSM | 3 + 5 (+1) + the op |
| PREM / PREM1 with a LO / DEN operand | div + slow FSM | div + 4 + 5 (+5 / +6 for NORM) |
| class table (NaN, inf, zero results, IE, ZE, SBAD) | 2 + slow FSM | 3 + 2-4 words = 5-7 |
| DE unmasked | slow FSM | 3 + 1-2 = 4-5 |
| two NaNs | slow FSM | 3 + 5 + 2 = 10 |

(The per-case cost of today's slow FSM is measured with tb_ex in the RTL step, for the record; the doc target was
+2 to +6. Phase 2 is slower for MUL outside MID x MID and for ADD with a LO / DEN operand, and faster for every
tiny / huge DIV / SQRT / ROUND / SCALE result.)

### fpu3n_dp: deleted and added, LUTs and levels

Deleted (cone sizes from the n_dpb OOC run): q_* re-entry (723), w_* (371), sr / d1 / d2 denormalizer (~840),
o_* (323), the slow share of out_* (of 427), kval / sp_k and the S_* FSM. About 2.3k in all (the "Why" figure; the
out / kval / FSM shares are not separate cones, so this is the uncertain part of the estimate).

| added | where | LUTs | levels |
|---|---|---|---|
| IV operand path (18-bit exponent, 67-bit m in) | P0 | 30 | +0 (wider adders, same chains) |
| b = 0 at emin(fmt) (4:1 constant into b's exponent) | P0 | 20 | 1, parallel to the operand muxes |
| scale add (3-input 18-bit) | P0 | 40 | 4 (CARRY4), parallel |
| FIN flags tiny / huge / eqmax / uwrap / owrap: exponent compares | A1 | 60 | 4, parallel to the alignment shifter, registered |
| noswap / forced zero | A1 | 5 | folded into the swap select |
| zero-sign rule | R | 5 | 1 |
| rnd = 0 bypass (86-bit 2:1 at out) | R | 45 | 1 (at the out register; R's critical path ends before it) |
| exponent select: e, e+1, e-24576, e+24576 (+1), 0, emin, inf / max | A3 precomputes, R picks | 70 | 1 mux level after the carry (R picks e / e+1 today) |
| RNDI's L from the exponent | exists (RNDINT is a fast op now) | 0 | - |
| fmt 1 / 2 wrap: wr = 0, PE / C1 off | R | 10 | 1, on the flags path |
| PREM's PJ operands (r, b at the remainder exponent) | fpu3n_ex, the holding-register mux | 50 | 1 |
| FIST: injected INT + 2 held flags | fpu3n_ex | 20 | 1 |
| CMPABS / decode of the pass word | P0 | 15 | 1 |
| **total** | | **~0.37k** | every stage <= 12 |

Estimate: fpu3n_dp 5.7k - 2.3k + 0.37k = about 3.8k (target 3.0k); fpu3n_ex 6.1k -> about 4.2k.

Control (fpu3n_ctl):

| added | LUTs | levels |
|---|---|---|
| register file 80 -> 86 bits (32 deep, 2 read ports) | 15 | 0 |
| class cache (32 x 4 LUT RAM) + class of the W value + mb's class | 45 | 4 at W (from out_r), 2 at RD |
| widening at RD (exp 0 -> 1, 18-bit exponent) | 10 | 1 |
| group check + den / DM rule -> trap | 35 | RD: class read 2 + check 3 = 5 |
| trap latch (106 + 10 + 10 FF) and the XRE override mux into the word | 70 | 1 in front of S's decode (2:1) |
| SEL_TA / SEL_TB, new conditions, kill / redirect | 30 | 2 |
| **total** | **~0.2k** | |

Net: about -1.7k (dp -1.9k, ctl +0.2k), short of the -2k goal unless the deleted share is larger than counted.
Microcode: about 70 words of trap routines (126 of 1024 words free).

Timing risks, in order: R's exponent select (precomputed in A3, R keeps one mux level); the RD trap check (a new
path from the register file address through the class RAM to the IS kill, 5-7 levels); the XRE mux in S (one
level on the BRAM output, which feeds S's decode).

### Model and results

Files (all in tools/fpu3n/):
- `p2model.py`: the model. Classes, widening, P0 / A1-A3 / M / R per pass kind, the RD check, the trap routines and
  class table, the injected passes, FIST's held flags. `--after` switches tininess to after rounding (#57).
- `p2gen.py`: vectors biased to the rare cases: specials x every cw, denormal / pseudo-denormal / unnormal operands,
  tiny / huge / wrap-boundary results for MUL / DIV / SCALE / ROUND, the class boundaries (1, 2, 43, 44, 1FFF, 2000,
  2001, 5FFC-6000, 7FFE) for ADD / SUB / MUL x masks x RC, x.5 values for RNDINT / FIST, PREM within its contract
  (half mode, small / denormal operands), CVT, den flags. `--directed` gives 97,280 vectors.
- `p2ref_tb.v`: Verilator testbench; runs every vector alone through fpu3n_ex and (ops 0-10) fpu_arith.
- `p2run.sh OUTDIR SEEDS N JOBS`: builds (flock + memory cap), runs directed + SEEDS x N random, compares.

Run (9 Dec 2026): directed + 60 seeds x 20k = 1,297,280 vectors. 0 mismatches against fpu3n_ex and 0 against
fpu_arith in every case (output: core3-work/runs/fp2/p2model.txt):

| case | vectors | case | vectors |
|---|---|---|---|
| ADD one pass (+ zero operand) | 42,826 | ADD trap: OPADD + FIN | 63,822 |
| SUB one pass (+ zero operand) | 29,550 | SUB trap: OPSUB + FIN | 44,898 |
| MUL one pass (+ zero operand) | 19,084 | MUL trap: [NORM] + OPMUL + FIN | 93,648 |
| DIV one pass (+ zero operand) | 54,083 | DIV trap: NORM + DIV | 19,114 |
| SQRT one pass (+ zero operand) | 29,976 | SQRT trap: NORM + SQRT | 4,484 |
| ROUND fmt 0-3 one pass (+ zero) | 143,066 | ROUND trap: NORM + ROUND | 12,291 |
| SCALE one pass (+ zero) | 64,692 | SCALE trap: NORM + SCALE | 18,386 |
| RNDINT / RNDINT_ND one pass | 89,605 | FIST fmt 0-3 one pass | 93,630 |
| CMP / UCMP one pass | 74,395 | CVT | 48,120 |
| PREM / PREM1 (all forms) | 95,809 | of which PREMV + FIN | 65,120 |
| class table (bad / nan / inv / ze / inf / zero / ar / cmp / fist) | 194,623 | two NaNs (CMPABS) | 3,590 |
| DE unmasked | 57,588 | **total** | **1,297,280, 0 mismatches** |

Mutation check: each of these bugs put into the model is caught: MID up to 5FFFh (116 mismatches in 10 seeds),
PREMV only for a DEN b (72), LO in GA (193), no +-0 = +-0 rule in CMP (230), zero sign always + (47).

#57 (reported separately; not a regression): masked UE for a result just below the smallest normal that rounds up
to it. fpu_arith and fpu3n_ex raise UE + PE there (tininess before rounding); a 486 raises only PE. The model
reproduces the reference (258 such vectors in the run, all matching). With `--after` it implements tininess after
rounding: exactly those 258 vectors change, in the exception flags only (UE dropped), across MUL, DIV, ROUND, ADD /
SUB and the NORM forms. FIN can do either: the after-rounding test is "e = emin - 1 and the rounding at L carries"
(an 18-bit compare and the carry R has anyway, about 5 LUTs). Which one to build is the user's choice.

Spec findings from the model (decided above):
- MID must end at 5FFDh (5FFFh x 5FFFh overflows with OE unmasked).
- Two NaNs need a pass: the choice depends on the significands (CMPABS).
- PREM1 can produce a tiny remainder only when an operand is LO / DEN; that needs the V form + FIN (rounding the
  b - r pass at fmt 3 directly is wrong there).
- FIST's PE / C1 from the rounding step must be held and dropped when INT raises IE.
- R's zero-sign rule replaces the +-0 +- +-0 table entries.
- ADD / SUB need no NORM pass; tiny ADD results need no extra pass beyond FIN.
- SQRT of a zero still raises DE when the den flag is set (the model had this wrong once).
- An infinity is a normal compare operand (GC includes INF; no table entry).

### RTL step: verification plan

1. Unit: a pass-level testbench (sim/fpu3n/tb_p2pass.v) driving the new fpu3n_ex with the pass sequences the model
   writes out (a `--trace` option, added in the RTL step: each pass's exop, IV operands, cw / fmt and the expected IV or result), random
   gaps, all seeds of the model run. Bit-exact per pass.
2. sim/fpu3n/tb_ex.v for the ops that remain single requests (DIV / SQRT / PREM / FIST / CVT / LDF and every fast
   case), against fpu_arith as now.
3. Instruction level through fpu3n (ctl + ex): p2ref vectors replayed as instruction sequences (load operands, FLDCW,
   the op, store / FNSTSW), against fpu_arith-based expected results - this checks the trap, XRE / XMOV and the
   class cache.
4. sim/fpu/regress.sh with `DEFINES="CORE3 SYS75 FPU3N"` (programs, fast, trans, edge), unchanged expected results.
5. run_x87irq (unmasked exceptions, serial mode, FNSAVE / FRSTOR mid-routine) and the lockstep reg_par run.
6. New directed programs: a trap in a dependent chain (the result read by the next instruction), a trap followed by
   a store abort, FXCH / pops between trap and XRE (SEL_TA / TB must hold), FSAVE right after a trapped instruction.
7. Timing: OOC of fpu3n (tools/core3/ooc_fpu3nc.tcl), every stage <= 12 levels with positive slack at 75 MHz, before
   any board build; LUT report against the estimates above.

### Open questions for the user

1. #57: keep the reference behaviour (UE + PE) or build tininess after rounding (486: PE only)? Both are a few LUTs.
2. The trap check sits at RD (class RAM read + group check, 5-7 levels into the IS kill). If it misses timing, the
   class could be read at S instead (one more cycle of latency per trap only); acceptable?
3. The one-pass groups are narrow (MUL: MID x MID only). Widening them (for example LO x MID with UE masked) would
   need R to denormalize, which is exactly what phase 2 removes; the spec keeps them narrow.
4. The estimate is a net of about -1.7k against the -2k goal (fpu3n_dp near 3.8k rather than 3.0k). The real
   number comes from the OOC run of the RTL step; is -1.7k enough to go ahead?

## FPU3N phase 2 RTL: as built (branch fp2, 9 Dec 2026)

Decisions (user): tininess after rounding (#57); the RD class check may move to S if it misses timing (not
needed: see below); narrow one-pass groups; build at the estimate, OOC decides; after the area review R1 + R3, not R2.

### Deviation from the spec: the sequencer is in fpu3n_ex, not in the control

The spec had the control trap a rare request at RD and re-execute it as XRE microcode. That is not workable:
fpu3n_ctl applies an instruction word's S-stage effects (rename, pops, marks, tag / table, pend) when the word passes
S, before RD, so killing and re-executing it at RD would need all of them undone. Instead fpu3n_ex has a small
sequencer and the control is unchanged (same 80-bit interface, same microcode). Everything else is as specified and
as the model has it: the pass decomposition (NORM / OPADD / OPSUB / OPMUL / FIN / RNDI / INT / PJ / CMPABS), the
internal format (sign, 20-bit exponent, 67-bit significand), FIN, and every sequence (tools/fpu3n/p2model.py is
bit-exact with the RTL pass by pass).

- fpu3n_dp: a pass pipeline (adder path P0 - A1 - A2 - A3 - R, 4 cycles; multiplier P0 - M1-M5 - R, 6 cycles), no
  FSM and no special-operand logic. FIN (tiny / huge / wraps / denormal / #57) is in A1 (flags) and R.
- fpu3n_ex: the one-pass decision (classes of both operands; groups as specified), the class table, the sequencer
  (states TAB / NA / NB / OP / DIV / HM / PJ / FIN / INT / SP / CMPW, two internal temporaries va / vb), fpu3n_div
  (moved here from the old dp), LDF's own path.
- Class-table results go through the datapath (R1): the table gives a code (default NaN, infinity, zero, a quieted
  NaN) and R makes the value, packed for single / double (`in_sp`). The sequencer's last pass leaves the unit
  directly from fpu3n_dp with the sequencer's flags; there is no 80-bit result register. PREM's half mode with
  Q = 0 returns a through an exact FIN (fmt 3, UE masked; a pseudo-denormal keeps exponent 0).
- One-pass changes made for timing: P0 adds no scale (FSCALE is always sequenced: the scale is added to va's
  exponent, then FIN); a one-pass operand's exponent field goes in as it is (no widening of exponent 0; compares of
  pseudo-denormals are sequenced); PREM's half-mode significand compare is registered.

### #57: fixed (tininess after rounding), with UE masked and unmasked

- UE masked: a value one below emin that, rounded at its own precision with an unbounded exponent, becomes 2^emin
  raises PE (and C1) only. R: `r_t57` (FIN at L - 1, from bits R has).
- UE unmasked (found by the instruction replay below, against the host): the same value is not tiny - the
  ordinary result (the smallest normal, PE, C1), stored, no UE and no wrap. fpu_arith (and before the fix the RTL)
  raised UE and stored nothing / wrapped. Test that failed before the fix: the p2 model check, 56 mismatches.
- Against fpu_arith (the reference) the RTL now differs on exactly these vectors: 314 of 1,297,280 (258 masked,
  56 unmasked); the model's compare counts them separately and checks that fpu_arith matches the model run with
  tininess before rounding (`--before`) exactly there. tb_ex accepts exactly that difference. regress.sh's store
  step allows no UE difference for FPU3N any more (0 in 200 programs).

### Verification (44b9f6c)

| step | result |
|---|---|
| p2 model check (tools/fpu3n/p2run.sh, 60 seeds x 20k + directed) | 0 / 1,297,280 mismatches; 314 known #57 |
| tb_p2pass (every pass of the model, `--trace`, random gaps) | 1,540,535 passes x 2 seeds, 0 failures |
| tb_ex (8 x 20k, against fpu_arith) | 0 failures |
| instruction replay (`tools/fpu_programs.py --p2`: the p2 vectors as programs, half with a dependent second operation, FNSAVE at the end; tb_fpu against the host x87) | 12,000 programs, 0 failures (also +ovl +tight +dinst); core 2's fpu.v fails 91 (#57) |
| sim/fpu/regress.sh, `CORE3 SYS75 FPU3N` | all 13 steps PASS |
| run_x87irq | PASS |
| lockstep reg_par (core3-work/tools/remote_reg.sh, `CORE3 SYS75 FPU3N`) | 170 of 172 MATCH: c2_orph_irq and ms_lss_tf, the known two; c3n_fpt MATCH |

Mutation checks: r_t57 = 0 (258 tb_p2pass failures); no pseudo-denormal exponent fix in PREM's half mode (18 p2
mismatches). The replay leaves out three host differences every core shares (docs/KNOWN_ISSUES.md).

### Area (OOC, the build PC, synthesis, LUTs)

| | phase 1 (9380de3) | phase 2 (44b9f6c) | change |
|---|---|---|---|
| fpu3n (flattened, ooc_fpu3nc.tcl) | 9,249 | 8,403 | -846 |
| fpu3n, hierarchy kept | 9,277 | 8,408 | -869 |
| fpu3n_dp (own) | 4,962 | 2,717 | -2,245 |
| fpu3n_div | 655 | 653 | 0 |
| fpu3n_ex (own) | 418 | 1,819 | +1,401 |
| fpu3n_ctl | 3,242 | 3,219 | -23 |

The flattened report files about 1.2k LUTs of fpu3n_ex's logic under u_dp / u_div (the hierarchy-kept run is the
honest split). The dp met its target (spec: about -1.9k). The sequencer costs what the spec had put in microcode:
before R1 + R3 fpu3n_ex's own logic was 2,206 standalone (class table 428, the 80-bit result path 458, va / vb
loads about 455, pass operand select 128); R1 + R3 took about 400 off. The old slow mode really cost 2,347 (its
cone estimate was right). Work files: core3-work/runs/fp2/area.

### Timing (OOC, worst slack, synthesis estimate)

| period | phase 1 | phase 2 |
|---|---|---|
| 13.333 ns | +2.080 | +2.221 |
| 12.5 ns | +1.247 | +1.388 |

At 12.5 ns the worst path is now in the control (urom q -> mb, +1.39; fip +1.59, fcs +1.69, fdp +1.93, cw +1.95);
r_slow -> out_r is gone; h +3.56, m1 +3.13, P0 (p) +2.56, w +4.00 (phase 1: p +1.25, w +1.35, m1 +1.84, h +2.46).

### Cycles

c3n_fpt (SYS75, CPU cycles per instruction, phase 1 -> phase 2): every row the same (within 0.02) except row 21
(FST m64 + 3 integer ADDs) 2.89 -> 1.91. MP3 benchmark (sim/fpu_bench/gen_mp3.py): every block unchanged, MP3
synthesis 2.2 cycles / instruction (53 per loop body), x87 alone 2.5. Rare cases: FSCALE is always sequenced now;
class-table results take one pass (about 3 cycles more than the old direct table answer); every sequenced result
leaves a cycle earlier than with the old result register (FDIV / FSQRT / FPREM: one cycle less).

## Hand-over: integration of FPU3N (phase 1), state on fpu75

The datapath half is done:
- fpu3n_mul, fpu3n_dp and fpu3n_ex, with tb_mul / tb_arith_diff (DUT=fpu3n_dp) / tb_ex;
- OOC numbers in "FPU3N units as built".

newcore 4e1c617 (SYS75) is merged. On the merged base, with fpu3 (the fallback):
- lockstep `DEFINES="CORE3 SYS75" B=build2 tools/core3/reg_par.sh`: 125 of 127 MATCH. The two divergences are
  c2_orph_irq at 387735 and ms_lss_tf; both are newcore's known baseline.
- run_x87irq.sh (before the merge) PASS. sim/pc_soc_c's testbench now drives clk_cpu / clk_fpu for CORE3. It needs
  `DEFINES="L2_CACHE L2_256K SCAN_BRAM BLT_BRAM TLB_LEAN CORE3"`, plus SYS75 from now on.
- c3n_fpt: SYS75 counts cycles of another testbench clock, so CPI is not comparable with the earlier tables. Plain
  integer ADDs went 0.80 -> 1.06. Compare FP rows only as ratios to row 18.

Integration steps, once fpu75ctl (fpu3n_rf / fpu3n_ctl / urom / fpu3n.v) and fpu75div (fpu3n_div) are committed:
1. Merge fpu75div and fpu75ctl into fpu75.
2. fpu3n_dp: replace the radix-2 loop by fpu3n_div. The port is in "fpu3n_div inside fpu3n_ex": S_SP's OP_DIV /
   OP_SQRT / PREM arms start it; S_IT waits for done; S_IE0 / S_IE read q / stk / rem / rnd.
3. c3_fpu.v: `ifdef FPU3N` instantiate fpu3n (fpu's port list), next to the FPU_OLD / fpu3 branches. Add the
   fpu3n_*.v files to hw/rtl/pc_soc.f. Check that build_pc.tcl needs no clk_fpu constraints (FPU3N is not FPU_OLD).
4. sim/fpu/regress.sh and tb_fpu.v: with FPU3N in DEFINES, use fpu3n.v and the fpu3n_* files (U_FILES).
   Compare the trans / edge FAIL lists with fpu.v's.
5. Tests:
   - regress.sh with DEFINES="CORE3 SYS75 FPU3N";
   - lockstep with the same DEFINES (expect 125/127);
   - run_x87irq.sh;
   - c3n_fpt against the fpu3 run (core3-work/runs/fpu75/ls3/w/c3n_fpt/sim.log).
6. Full build on the build PC, in an fpga/build/ck_F75* dir prepared like ck_C3n2:
   `BUILD=release DEFINES="SYS75 CORE3 FPU3N" core3-work/tools/remote_build.sh`. No FPU_DIV.

## FPU3N control: as built

`hw/rtl/fpu3/fpu3n.v` = `fpu3n_ctl` (control half) + `fpu3n_ex` (datapath agent). Same ports as fpu3 / fpu; selected in
`c3_fpu.v` by the define `FPU3N` (`hw/rtl/pc_soc.f` lists the files; `sim/fpu/regress.sh` takes `DEFINES="CORE3 FPU3N"`).

### Files

| file | what |
|------|------|
| `tools/fpu3n_ucode.py` | microcode assembler: writes `fpu3n_uop.vh` (fields, enumerations, `fpu3n_entry()`) and `fpu3n_urom.v` (`fpu3n_urom` 1024 x 106 ROM, `fpu3n_krom` 256 x 80 constants, 2 read ports). `FPU3N_LST=<file>` writes a listing. |
| `hw/rtl/fpu3/fpu3n_ctl.v` | the control half: CPU interface, sequencer, rename, issue, write-back, status |
| `hw/rtl/fpu3/fpu3n_rf.v` | register file 32 x 80 LUT RAM, 1 write / 2 async read ports; slots 0-7 stack, 8-15 T0-T7, 16 MS; tags of slots 0-7 in flops (tag word) |
| `hw/rtl/fpu3/fpu3n.v` | top: ctl + ex |
| `tools/core3/ooc_fpu3nc.tcl` | OOC synthesis of `fpu3n_ctl` or `fpu3n` (ooc_fpu3n.tcl + fpu3n.v + fpu_decode.v) |

### Pipeline

- ACC: `start` latches the opcode / pointers / decode (fpu_decode); pieces 0-6 into `pb`, FRSTOR image pieces into
  5 x (8 x 16) LUT RAMs (halfword h: RAM h % 5, row h / 5; FNSAVE writes a whole register row at once). `busy` =
  instruction not yet dispatched | store / FNSTSW AX until its output is decided (`out_valid` / `out_skip` / `ax_we`) |
  FLDENV / FRSTOR until done (they read `pb` / the image) | serial mode (below) until the instruction is done.
- S: the ROM word (BRAM, registered). The IDLE word dispatches: the memory operand is converted once into `mb`
  (m32 / m64 real -> extended, unnormalized for a denormal; integers -> {0, 403E, sign-extended}; m80 / BCD / words
  raw), pointers updated (non-control), entry = `fpu3n_entry(opcode)`. Each word: stack checks (chk: ST0 / ST1 / ST(i)
  empty, push slot full, memory operand denormal / SNaN -> jump to tgt instead), condition (cond) for BR / BRN / LOOP /
  conditional moves, rename (`rmap`, FXCH swaps), empty marks and top (mk1 / mk2 / td), flags set by microcode (setf),
  C1 / CC immediate or claimed by an execution tag, aux (loop counter, Horner constant pointer, uflags), FLDCW /
  FLDENV / FINIT / FCLEX, the execution tag (16, in order, a busy bit each), the scoreboard (`pend`, 17 register file
  addresses): a word stalls while one of its register operands or its destination is pending.
  Stalls: drn (wait until nothing is in flight: stores, control, transcendental entries, results of the datapath used
  as conditions), late conditions (class / quadrant bits: wait until RD / IS are empty), tags, store buffer in use.
- RD: register file reads (addresses from S's flops), constants (krom, addressed in S), `mb`, the image row, the trig
  quotient -> XA / XB.
- IS: fpu3n_ex issue (in_v when rdy_add & rdy_mul & rdy_it), or MOV (transforms CHS / ABS / sign / QUIET / exponent
  / significand / log mantissa; register file write port, waits for a result in W), or an IS function: XAM, the
  environment (FNSTENV also masks), FNSAVE image row, CW / SW / AX out, FSCALE scale, FPREM exponent difference and
  scale, trig scale / quadrant, class bits of XA / XB (CLS), FBSTP BCD (double dabble, 2 bits a cycle).
- W: fpu3n_ex's outputs directly (parameter W_REG = 1 registers them first): the tag table gives the destination
  (register file / store buffer), flags (OR), C1 / CC if this tag still owns them (CMP: CC from out_cc when out_ccw,
  111 when IE unmasked), the compare result for the microcode, the PREM quotient, stores' output start or skip.
- Serial mode (an exception unmasked): every flag-raising datapath operation completes before the next micro-op, and
  its pops are applied at W only if it wrote (compares: if CC was written; FIST: also when IE is masked) - fpu.v's
  rule. With all exceptions masked results never get suppressed and operations overlap.
- Abort (a store the CPU undid, any time after its start): the micro-ops are flushed, its results still in fpu3n_ex
  are dropped (tdead), and the state at the store's first micro-op (taken after the drain) restored.

### Microcode

106-bit horizontal word (seq 3, cond 6, tgt 10, chk 6, drn, snap, act 2, exop 5, fmt 2, cwk, den 2, asel / bsel / dsel
5 each, rik, xf 4, sv, mk1 4, mk2 2, td 2, setf 7, c1op 3, ccop 3, ccv 3, fl, rnf 3, isf 4, obgo, skp, k 8, aux 3, qs);
898 of 1024 words used (191 decode entries at 0-199, routines from 200), 130 of 256 constants. exop is 5 bits: the
op codes 16-31 the interface reserves can be added for later multi-pass datapath steps (phase 2) without a format
change; 2 spare bits remain in the 108-bit BRAM width. The transcendental programs of tools/fpu_ucode.py are
translated op for op (HORN becomes a MUL / ADD loop with a constant pointer; CMPK a CMP into the condition; BRF a
branch on uflags / the compare), so the results are those of fpu.v.

### Verification (8 Dec 2026)

- `DEFINES="CORE3 FPU3N" sim/fpu/regress.sh` (full counts, the build PC): fpu3_arith vectors (20000) / vs fpu_arith PASS;
  fpu3n.v random programs (200), overlap, fast-path (200), pipelined, core 2 timing (fast and random) PASS; store
  rounding edges: 30 differences, all the known UE case (status word + 16, 3 programs) - the same class fpu3 has;
  transcendentals (2000): 2 failures, the same two programs as fpu.v on the same file; edge cases: 200 failures,
  identical line for line to fpu.v's on the same file; generated CPU programs --paging (40) / --switch (40) PASS.
- fpu_cpu (system sim): PASS with c3c8973's control; FAIL with the current one, and also FAIL with plain CORE3 (fpu3)
  on the same tree. The FPU finishes every FADD of the "IRQ loop" (IN 21h + FADD under IRQ 0 at a high rate); after
  ~177 of them core 3 stops retiring at eip fff8 with its pipeline empty (no FPU work pending). A core 3 hang that
  depends on FPU timing, not an FPU result; to be looked at with the core (c3_fpu / interrupt path).
- Core 3 lockstep (remote_reg.sh, 116 programs): CORE3 FPU3N 115/116 MATCH; the one divergence, c2_orph_irq.S, is
  the same with plain CORE3 (fpu3) and has no x87 instructions.

### Synthesis (OOC, the build PC, 13.333 ns, tools/core3/ooc_fpu3nc.tcl)

| unit | LUTs | FF | BRAM | DSP | max levels | worst slack |
|------|------|----|------|-----|------------|-------------|
| fpu3n_ctl alone (incl. fpu3n_rf, urom, krom), W_REG = 1 | 2,833 | 1,854 | 5 RAMB36 + 2 RAMB18 | 0 | 10 | 1.96 ns |
| fpu3n (ctl + fpu3n_ex), W_REG = 0 | 8,802 (ctl 2,764, ex 6,038) | 5,033 | 5 + 2 | 12 | 12 (in fpu3n_dp; control <= 11) | 1.81 ns |

The 7k target for the whole FPU is not reachable with this datapath: fpu3n_ex alone is 6.0k. The control half is
~2.8k (register file ~0.5k with its LUT RAM, the operand / store-buffer muxes, the class / environment / BCD logic).

### Cycles (tb_fpu, same programs, against fpu3)

- fast-path programs with core 2 timing (+ovl +tight +dinst): 174.6 us vs fpu3 221.8 us (21% fewer cycles).
- random programs, core 2 timing: 254.7 us vs 212.4 us (more): stores take ~8-11 cycles (drain, the ROUND through
  fpu3n_ex, then the output) where fpu3's fast store rounding took 3-4; FBSTP +10; with an exception unmasked every
  flag-raising operation runs alone. Busy cycles summed over all instructions are lower than fpu3's (8.0k vs 15.0k,
  the transcendentals and slow cases mostly).

### Interface notes (no change requests)

- `rdy_add & rdy_mul & rdy_it` gate every issue; `kill` is not used (an aborted store's results are dropped by tag).
- CMP with IE unmasked: the control writes CC = 111 itself (change log item); compares' pops follow out_ccw.

### Open items

- fpu_cpu hang above: resolved, not an FPU / core 3 bug (see "FPU3N integration (phase 1)" below).
- Area (above). Candidates: m32 / m64 conversion at dispatch (~0.1k) into LDF, the store buffer muxes, the class
  compares.
- Store latency: see the integration section.
- RAW wake-up: done in the integration (early wake-up + RD bypass).

## FPU3N integration (phase 1): results

Branch `fpu3n` (worktree core3-fpu3n): fpu75 d1f8268 + newcore 49a6c39 + fpu75div 74d5364 + fpu75ctl fcbf30c. Built
with `DEFINES="SYS75 CORE3 FPU3N"`: the whole FPU (fpu3n_ctl + fpu3n_ex) runs on clk_cpu (75 MHz). cpu_core3's
`fclk` is `clk`, arty_pc_top's `clk_fpu` is `clk_cpu`, c3_fpu's crossings are one register each; there is no FPU
clock and no clk_fpu constraint (those exist only with FPU_OLD). No FPU_DIV.

### What changed in the integration

- Merges:
  - newcore merged cleanly.
  - fpu75div and fpu75ctl conflicted only in this file; all text of both is kept.
  - pc_soc.f and regress.sh's FPU3N file list gained fpu3n_div.v.
  - build_pc.tcl's include path gained hw/rtl/fpu3 (fpu3n_ctl includes fpu3n_uop.vh).
  - The fpu3n_urom / fpu3n_krom contents are `initial` blocks in fpu3n_urom.v, so there are no separate init files.
    tools/fpu3n_ucode.py regenerates the committed file byte for byte.
- fpu3n_dp: fpu3n_div replaces the radix-2 loop (change log above), with the reduced nq for DIV / SQRT.
  - DIV / SQRT at precision 24 / 53 / 64: 19 / 34 / 40 cycles in the unit (old loop 70).
  - dv_q / dv_rem / dv_rad / dv_it / S_IE0 are gone.
- Early wake-up, in fpu3n_ctl. Before, a dependent micro-op issued 3 cycles after its operand's W: the scoreboard
  was cleared at W, then S, RD, IS.
  - fpu3n_ex now announces a fast result two cycles ahead (`pre_v` / `pre_tag`).
  - The control clears the destination's pending bit then. W does not clear it again: bit `tpre` per tag, because a
    new writer may own the bit by then.
  - The reader's RD then meets the W write: RD takes the register file's write port data when the write address
    matches (`byp_a` / `byp_b`).
  - The same bypass covers moves (MOV at IS). Moves no longer set a pending bit, and IS no longer clears one.
  - Effect: a dependent FADD every 5.7 cycles instead of 7.7, FMUL 7.8 instead of 9.8 (table below).
  - Cost: about +70 LUTs in the control. All of the control's paths stay <= 10 levels.

### fpu_cpu hang (fpu75ctl's report)

- Not reproducible on the merged tree. `sim/fpu` fpu_cpu (IRQ loop: 3000 x IN 21h + FADD under a fast IRQ 0) PASSes
  in all four configurations: CORE3 SYS75 (fpu3), CORE3 SYS75 FPU3N, CORE3 (fpu3), CORE3 FPU3N.
- Cause: newcore's PIC fix 51d5feb ("pic_pair: interrupt_do does not rise while interrupt_hold keeps the vector"),
  which fpu75ctl's base 39ac828 did not have.
  - c3_cross sampled `do = 1` with the old, held vector (0Fh) when IRQ 0 arrived in the cycle its S_SAMP state held
    the vector. Core 3 then took a spurious IRQ 7 through a zero IVT entry and ran off into zeroed memory; that is
    the "stops retiring at eip fff8".
  - SYS75 (9c5b020) has since removed interrupt_hold altogether.
- Check:
  - fpu75ctl's tree with plain CORE3: TIMEOUT, as reported.
  - The same tree plus only 51d5feb's two-line pic8259.v change: PASS.
- So it is neither an FPU bug nor a c3_fpu bug. The directed test is newcore's sim/pic_race, plus fpu_cpu itself.

### Verification (final RTL, 2fb0c0e)

| test | result | baseline |
|---|---|---|
| sim/fpu3/tb_arith_diff.v, DUT = fpu3n_dp (fpu3n_div inside), vs fpu_arith; random CW (every PC / RC / mask), all ops | 24 seeds x 65,536 slow + ~10.7k fast each = 1.57M slow vectors, 0 failures | - |
| sim/fpu3n_div run.sh (Verilator, vs the radix-2 loop) | 800k vectors (op 0-3), 0 failures | - |
| sim/fpu3n/tb_ex.v (fpu3n_ex, now also checks pre_v / pre_tag) | 6 seeds x 20,000 operations, 0 failures | - |
| `DEFINES="CORE3 SYS75 FPU3N" sim/fpu/regress.sh` (full counts) | every step PASS; store rounding edges: 30 known UE differences (3 programs); transcendentals 2 of 2000 (the same two FNSAVE images as fpu.v on the same file); edge cases 200 failures, all 200 identical to fpu.v's (run with +maxfail=1000000); fpu_cpu, --paging (40), --switch (40) PASS | as baseline |
| lockstep, core3-work/tools/remote_reg.sh, `CORE3 SYS75 FPU3N` | 126 of 128 MATCH. c2_orph_irq (at 387735, as before) and ms_lss_tf (real) are newcore's known divergences; neither has x87 code. newcore does not fix c2_orph_irq. | 126 / 128 |
| tools/lockstep/run_x87irq.sh, `L2_CACHE L2_256K SCAN_BRAM BLT_BRAM TLB_LEAN CORE3 SYS75 FPU3N` | PASS: 23 passes, 1,901 IRQs, 1,696 #NM, 289 #PF, mismatches 0 | PASS |

(run_x87irq's host step needs `gcc -m32`, which the build PC lacks: gen / host ran locally, the simulation on the build PC.
sim/pc_soc_c's testbench had no SYS75 clocking: core 3 sat at the reset vector. It now does what sim/pc_soc does:
clk_cpu = clk, CLK_HZ = 75 MHz.)

### Cycles (c3n_fpt, SYS75, CPU cycles per instruction after the loop overhead; tools/core3/fpt_cpi.py)

All four columns are the same merged tree. Only the FPU differs: FPU_OLD is fpu.v in clk_fpu; fpu3 is step 1 on
clk_cpu, which does not meet 75 MHz.

| row | loop body | old fpu.v | fpu3 | FPU3N (before wake-up) | FPU3N |
|---|---|---|---|---|---|
| 11 | FADD ST,ST(1) x16 (dependent) | 5.37 | 4.76 | 7.70 | 5.74 |
| 12 | FMUL ST,ST(1) x16 (dependent) | 7.67 | 6.80 | 9.80 | 7.80 |
| 13 | FADD ST(1),ST / ST(2),ST (two chains) | 2.76 | 2.44 | 3.98 | 2.95 |
| 14 | FLD m64 / FSTP m64 pairs | 6.16 | 5.48 | 9.45 | 9.43 |
| 15 | 4 x FLD m64, 4 x FSTP m64 | 6.06 | 5.38 | 9.38 | 9.37 |
| 16 | FADD m64 x16 | 5.43 | 4.81 | 7.77 | 5.80 |
| 17 | FADD + 3 integer ADDs | 1.20 | 1.06 | 1.77 | 1.29 |
| 18 | integer ADDs only | 1.07 | 1.06 | 1.01 | 1.06 |
| 19 | FADD + FNSTSW AX | 10.27 | 8.99 | 10.00 | 10.00 |
| 1a | FLD / FSTP m64 / MOV / ADD | 5.89 | 5.25 | 7.23 | 7.23 |
| 1b | FLD m64 / FSTP ST(0) | 3.75 | 3.32 | 3.81 | 3.81 |
| 1c | FLD m32 / FSTP ST(0) | 2.65 | 2.34 | 2.84 | 2.84 |
| 1d | FMUL m32 x16 (dependent) | 7.61 | 6.75 | 9.69 | 7.73 |
| 1e | FLD m32 / FMUL m32 / FADDP (dot product) | 3.93 | 3.48 | 4.89 | 4.17 |
| 1f | FXCH x16 | 2.13 | 1.87 | 2.89 | 2.87 |
| 20 | FCOM / FNSTSW AX / SAHF / JA | 5.08 | 4.51 | 6.04 | 6.04 |
| 21 | FST m64 + 3 integer ADDs | 3.52 | 4.37 | 4.36 | 4.36 |
| 22 | FLD m64 / FMUL m64 / FSTP m64 | 8.44 | 7.49 | 9.73 | 9.73 |

- Arithmetic chains are now within 0.4 cycles of the old FPU (FADD 5.74 vs 5.37, FMUL 7.80 vs 7.67). The old FPU's
  latencies are its 66.7 MHz cycles, counted in the CPU's clock.
- Stores are the large regression: rows 14 / 15 / 1a / 22, about +3 cycles per store. "FST m64 + 3 ADDs" (row 21)
  is 4.36, the same as fpu3 (the old FPU: 3.52).
  - A store-class instruction runs: dispatch (the IDLE word, then the entry word with its drain), RD, IS, the ROUND
    through fpu3n_ex (5 cycles), W, then the pieces.
  - The CPU's W waits for the first piece.
- FXCH / FCOM (rows 1f / 20) are dispatch-bound: two S cycles per instruction (the IDLE word and the entry word),
  plus the busy round trip through c3_fpx. About +0.75 cycle.

Store latency, the two options from the hand-over, judged against the rule "cheap and <= 12 levels":
- Starting the store without the full drain. Nothing in c3n_fpt gains from it: every store there either reads the
  value just computed or follows an FLD that is still in RD / IS. It also needs the abort snapshot to merge late
  flags / C1 of older operations.
  - ABORT only reaches the FPU after the store has delivered its pieces: c3_fpx takes the ABORT entry only in S_I,
    so it is safe.
  - Not done.
- A store-rounding shortcut beside fpu3n_ex: a 53-bit round-and-pack in two stages after IS, for operands in the
  safe class. It saves about 3 cycles a store. It is not cheap: about 200-300 LUTs, a second result source into W
  (W has one port, and tags / flags / C1 go through it), and its own verification. Not done; it is the first
  candidate for the cycle work.
- A third option, cheap in LUTs: dispatch the next instruction from the END word (saves the IDLE cycle). It needs the
  dispatch enables behind `fault`, the S stage's deepest signal. Not done: the gain is only latency, and FXCH
  throughput is bounded by c3_fpx's start / busy handshake anyway.

### Synthesis

OOC, the build PC, tools/core3/ooc_fpu3nc.tcl, top fpu3n, 13.333 ns:

| build | LUTs | FF | BRAM | DSP | max levels | worst slack |
|---|---|---|---|---|---|---|
| fpu3n (fpu75ctl, radix-2 loop) | 8,802 | 5,033 | 5 RAMB36 + 2 RAMB18 | 12 | 12 | 1.81 ns |
| fpu3n + fpu3n_div (ooc1) | 8,784 (ctl 2,774, ex 6,010: dp 4,728 + div 1,153) | 5,439 | 5 + 2 | 12 | 12 | 2.18 ns |
| fpu3n final, + early wake-up (ooc2) | 8,978 (ctl 2,844, ex 6,134: dp 4,866 + div 1,140) | 5,467 | 5 + 2 | 12 | 12 (control <= 10) | 1.86 ns |

- fpu3n_div is 1.14k LUTs in place, against 665 alone. Most of the difference is cross-boundary optimization of
  the flattened netlist (the alignment mux and out_q AND go into it).
- With the radix-2 loop deleted, the net change of the divider in fpu3n is about 0.
- ooc2's +194 LUTs over ooc1 is about +70 in the control. The rest is Vivado's usual wander in fpu3n_dp, whose RTL
  only gained pre_v.
- The ROMs: fpu3n_urom takes 3 RAMB36 plus ~0.7k LUTs and fpu3n_krom 2 + 2 BRAM plus ~0.34k LUTs, in OOC and on the
  board. That is about 1k LUTs of read logic around block RAMs, worth a look in phase 2.

Board builds, the build PC, `BUILD=release DEFINES="SYS75 CORE3 FPU3N"`:

| build | RTL | WNS / WHS | LUTs | slices | FF | BRAM | DSP |
|---|---|---|---|---|---|---|---|
| fpga/build/ck_C3f1 | b22895c (no early wake-up) | +0.169 / +0.056 ns | 47,611 (75.1 %) | 14,758 (93.1 %) | 28,842 | 122.5 | 34 |
| fpga/build/ck_C3f2 | 704b1e8 (final) | +0.269 / +0.024 ns | 47,584 (75.1 %) | 14,741 (93.0 %) | 29,256 | 122.5 | 34 |
| (C3n4, SYS59 CORE3, fpu.v at 60 MHz) | | met | 55,926 (88.2 %) | 15,607 (98.5 %) | | | |
| (C3d4, SYS75 CORE3 DEBUG_SNAP, fpu.v at 60 MHz) | | met | 55,945 (88.2 %) | 15,685 (99.0 %) | | | |

- The whole design is about 8.3k LUTs smaller than with fpu.v, and slices are below 94 %.
- On the board the FPU is 8,282 LUTs in C3f1 (ctl 2,698, ex 5,587).
- FPU worst paths in C3f1 (core3-work/runs/fpu3n/paths_C3f1b, `report_timing` to end points inside fpu_inst):
  - +0.250 ns, the R stage, m5_m -> out_r (13 levels post-route; 11-12 in OOC: Vivado's post-place remapping
    counts differently);
  - +0.55 ns, ex's holding register h_a -> the multiplier DSP inputs (12 levels);
  - +0.64 ns, h_a -> fpu3n_dp's w_ar resets (12);
  - +0.65 ns, the urom BRAM -> fcs / fop enables (12);
  - hold +0.057 ns (m2_e -> m3_e).
- FPU worst paths in C3f2, the final build (paths_C3f2). The FPU holds the design's WNS:
  - +0.269 ns, fpu3n_ctl's IS operand xa -> fpu3n_ex's operand logic in front of the multiplier DSPs (`*_psdsp`
    cells, 15 levels post-route);
  - +0.32 ns, the R stage, m5 -> out_r (15 levels).
  - Post-route the paths count 14-15 levels: phys_opt moves the DSP input registers out into fabric and replicates
    them, which adds levels. OOC synthesis gives <= 12 everywhere.
  - Hold: +0.024 ns (the FNSAVE image LUT RAM's write address).
  - On the board the FPU is 8,349 LUTs (ctl 2,825, ex 5,527).

### Open items after phase 1

- Store latency (above): about +3 cycles a store against the old FPU. The first candidate is a store-rounding
  shortcut.
- Dispatch: two S cycles per instruction (the IDLE word).
- The ROMs' LUT read logic (~1k LUTs) and the datapath's slow path (phase 2) are where the area is.
- c2_orph_irq.S still diverges on newcore (no x87 code; not an FPU issue).

### C3f2 on the board (8 Dec)
ck_C3f2 (fpu3n 704b1e8, SYS75 CORE3 FPU3N, everything on the 75 MHz clock) boots DOS and runs everything tried so far:

| test | C3d4 (old FPU at 60 MHz) | C3f2 (FPU3N at 75 MHz) |
|---|---|---|
| TopBench | 290 | 290 |
| 3DBench | 71.4 | 71.4 |
| Doom -timedemo demo3 | 3863 gametics / 3217 realtics (42.0 fps) | 3863 / 3217 (42.0 fps) |
| Doom (Phil's computer lab build, used for z486 comparison) | - | 2131 gametics / 1959 realtics (38.1 fps) |

Same scores at half the FPU LUTs: in these programs the extra store cycles don't show.

## FPU3N cycle work (branch fpu3c)

Branch `fpu3c` (worktree core3-fpu3c), from fpu3n 4f14269. Goal: fewer cycles for the common x87 instructions at
75 MHz, with as few LUTs as possible. Three changes; the datapath (fpu3n_ex) is untouched.

### 1. Store shortcut (fpu3n_ctl, IS stage)

FST / FSTP m32 / m64 are rounded and packed in fpu3n_ctl's IS stage, and their output starts at once. Before, they
went through the ROUND in fpu3n_ex (5 cycles) and W.
- Cases:
  - a normal whose rounded value is a normal of the format (extended exponent 3C01-43FD for m64, 3F81-407D for m32;
    the top exponent is left out, so a round-up's carry never overflows);
  - a normal above the range that RC rounds to infinity (masked overflow: OE, PE, C1 = 1);
  - a zero, an infinity, a quiet NaN (truncated, as fpu3n_dp's K_NA + PK).
  - Not in serial mode (an exception unmasked: the pops there wait for the result). Everything else goes the old way.
- Packing is wiring: the exponent's rebias is one inverted bit (m64: bit 10 of the low 11 exponent bits; m32: bit 7).
- Rounding is an increment of the packed image { exponent, fraction }, so a carry out of the fraction is the
  exponent's + 1. The round-up bit comes from RC and the guard / sticky / last bits.
  - The increment is a parallel prefix in 4-bit blocks (per-block "all ones", a balanced AND of the blocks below,
    the round-up bit only in the last LUT), on the raw bits; the special cases replace the exponent field after it.
  - A written-out ripple (`c = c & x[j]` in a loop) synthesized to 17 levels and pushed the S stage's enables to
    13-14 levels too (OOC); the prefix form is <= 10 levels for every control path.
- Flags: PE (inexact) and OE go into `flags` at IS, C1 = round-up, through the C1 ownership of the store's tag.
- The ROUND still issues to fpu3n_ex: ex_in_v is not touched, because the xa -> fpu3n_ex input path is the FPU's worst
  path. The tag is marked dead (tdead), so W drops the result. The store's drain is unchanged.
- Simulation-only check (fpu3n_ctl, translate_off): every shortcut is compared with the datapath's dropped ROUND
  result (image, flags, C1). `[fpu3n] store shortcut: N taken, M differences` is printed at the end. No difference
  was seen in any run: regress.sh store programs 1,167 taken, 2 x 400 more store programs (other seeds) 2,296 / 2,242,
  random programs 114, fpu_cpu 5, --paging 67, --switch 32.
- Cost: about +130-150 LUTs in fpu3n_ctl (OOC; the obuf input mux, the two incrementers, the range / sticky tests).

### 2. c3_fpx drives fpu3n directly (`C3_FPX_DIRECT`: FPU3N on the CPU's clock)

c3_defs.vh defines `C3_FPX_DIRECT` for FPU3N without C3_FPU_ASYNC. FPU_OLD / fpu3 builds are unchanged.
- Start: fpu3n's `start` is c3_fpx's `go_st` (combinational), and opcode / op16 / pm / ip / cs / dp come from the CF
  head `h`. Before, they went through the f_start / c_* registers: one cycle per instruction.
- Load pieces: piece 0 comes with the start for every load (before: only one-piece loads); the later pieces come
  straight from the head (`go_in`), one a cycle. An m64 load is in fpu3n one cycle earlier.
- Store pieces: dout_ack = o_pc (combinational). The pieces go one a cycle; before, one every other cycle (gap).
- Crossings without a register (same clock):
  - the CF commit pointer (binary `cp` into c3_fpx);
  - the RF write pointer (binary, out of c3_fpx);
  - the snapshot's request / acknowledge.
- Snapshot in the first quiet cycle: fpu3n's status word is final when it is idle, because W updates it with the
  tag's busy bit. So the `q != 0` wait is dropped.
- Cost: c3_fpx -58 LUTs and -174 FF (OOC: the f_start / c_* / f_din registers and the extra crossing registers are
  gone).

### 3. Dispatch: END-word dispatch, ACC pass (fpu3n_ctl)

- An END word dispatches the next instruction itself: nxt = its entry, the dispatch effects happen with the END
  word's. It does so only if all of these hold:
  - the next instruction is ready (a_ready);
  - the END word does not read mb at RD (dispatch replaces mb), and RD does not hold one that does;
  - not in serial mode (there the IDLE word waits for ser_wait).
  - So there is no IDLE word between back-to-back instructions.
- ACC takes the next start in the cycle the IDLE word dispatches (`a_pass` in busy). It is shallow (the IDLE word's
  own s_go terms, not the full s_go). It is not used for:
  - a control instruction;
  - FLDENV / FRSTOR (their pieces stay in pb);
  - serial mode.
- The END-dispatch is not in a_pass: that would put the full s_go (rmap / pend lookups) in front of c3_fpx's go_st and
  the start's ~200 enables.
- Cost: about +33 LUTs (OOC).

### Cycles (c3n_fpt, SYS75, CPU cycles per instruction after the loop overhead; tools/core3/fpt_cpi.py)

| row | loop body | old fpu.v | FPU3N (fpu3n) | + store shortcut | + c3_fpx direct, overflow | + dispatch (final) |
|---|---|---|---|---|---|---|
| 11 | FADD ST,ST(1) x16 (dependent) | 5.37 | 5.74 | 5.74 | 5.74 | 5.74 |
| 12 | FMUL ST,ST(1) x16 (dependent) | 7.67 | 7.80 | 7.80 | 7.80 | 7.80 |
| 13 | FADD ST(1),ST / ST(2),ST | 2.76 | 2.95 | 2.95 | 2.95 | 2.95 |
| 14 | FLD m64 / FSTP m64 pairs | 6.16 | 9.43 | 6.96 | 5.48 | 5.48 |
| 15 | 4 x FLD m64, 4 x FSTP m64 | 6.06 | 9.37 | 6.89 | 5.38 | 5.38 |
| 16 | FADD m64 x16 | 5.43 | 5.80 | 5.80 | 5.79 | 5.79 |
| 17 | FADD + 3 integer ADDs | 1.20 | 1.29 | 1.29 | 1.29 | 1.29 |
| 18 | integer ADDs only | 1.07 | 1.06 | 1.07 | 1.07 | 1.06 |
| 19 | FADD + FNSTSW AX | 10.27 | 10.00 | 10.00 | 8.00 | 8.00 |
| 1a | FLD / FSTP m64 / MOV / ADD | 5.89 | 7.23 | 5.99 | 4.80 | 4.79 |
| 1b | FLD m64 / FSTP ST(0) | 3.75 | 3.81 | 3.81 | 2.83 | 2.34 |
| 1c | FLD m32 / FSTP ST(0) | 2.65 | 2.84 | 2.84 | 2.33 | 1.84 |
| 1d | FMUL m32 x16 (dependent) | 7.61 | 7.73 | 7.73 | 7.72 | 7.71 |
| 1e | FLD m32 / FMUL m32 / FADDP | 3.93 | 4.17 | 4.17 | 4.11 | 3.81 |
| 1f | FXCH x16 | 2.13 | 2.87 | 2.87 | 1.89 | 1.39 |
| 20 | FCOM / FNSTSW AX / SAHF / JA | 5.08 | 6.04 | 6.04 | 5.03 | 5.01 |
| 21 | FST m64 + 3 integer ADDs | 3.52 | 4.36 | 4.36 | 2.87 | 2.89 |
| 22 | FLD m64 / FMUL m64 / FSTP m64 | 8.44 | 9.73 | 8.18 | 6.56 | 6.50 |

- Columns: fpu3n 4f14269; 1b0accc (rounding shortcut, no overflow case); a4f36c9 (+ C3_FPX_DIRECT, + overflow);
  final f9994e5 (6805ec4's dispatch + the prefix incrementer). Every run is a lockstep MATCH.
- In the dispatch column, END-dispatch alone gave row 1e 3.81 (others unchanged). The ACC pass gave FXCH 1.88 -> 1.39,
  1b 2.83 -> 2.34 and 1c 2.33 -> 1.84.
- Row 21 stores 1.875^1600 (row 1d's product), which overflows m64. That is why the shortcut's masked-overflow case
  matters for this row. A store of an in-range value takes the same path.
- Row 22 multiplies 1.0 by 1.0: its stores are exact. An inexact product takes the same shortcut (rounding).
- Every row except the dependent arithmetic chains (11, 12, 13, 16, 17, 1d) is now at or below the old FPU.
  - Those chains are latency-bound: a dependent operation issues 6 cycles after the one it waits for. That is the
    5-cycle add path plus the S / RD / IS front, with the 2-cycle early wake-up.
  - Going to 5 would need the result forwarded into fpu3n_ex's operand input in its W cycle: a 2:1 mux in front of
    in_a / in_b.
  - That input is the FPU's worst path on the board (xa -> d_qf -> go -> the multiplier DSP input logic, +0.269 ns in
    C3f2). So it was not done.

### Verification (final RTL, f9994e5)

| test | result | baseline (fpu3n) |
|---|---|---|
| `DEFINES="CORE3 SYS75 FPU3N" sim/fpu/regress.sh`, full counts (build PC) | every step PASS. Store rounding edges: 30 known UE differences in 3 programs. Transcendentals: 2 of 2000. Edge cases: 200 failures. The trans / edge failure lines are identical to 4f14269's on the same files (re-run there). | as baseline |
| store programs, 2 more seeds x 400 (local, tb_fpu, plain and +ovl +tight +dinst) | failure lines identical to 4f14269's (all the UE + 16 case) | - |
| store shortcut self-check (all of the above) | 0 differences | - |
| lockstep, core3-work/tools/remote_reg.sh, `CORE3 SYS75 FPU3N` | 126 of 128 MATCH: c2_orph_irq (at 387735) and ms_lss_tf, as before | 126 / 128 |
| tools/lockstep/run_x87irq.sh, `L2_CACHE L2_256K SCAN_BRAM BLT_BRAM TLB_LEAN CORE3 SYS75 FPU3N` (gen / host local, the simulation on the build PC; core3-work/runs/fpu3c/x87.sh) | PASS: 23 passes, 1,635 IRQs, 1,459 #NM, 261 #PF, mismatches 0 | PASS |
| sim/fpu3n/tb_ex.v (fpu3n_ex unchanged) | 6 seeds x 20,000 operations, 0 failures | - |
| c3n_fpt lockstep | MATCH (every run in the table above) | MATCH |

(The IRQ / #NM / #PF counts of run_x87irq depend on timing: the FPU is faster, so fewer IRQs land in the loop.)

### Synthesis

OOC, tools/core3/ooc_fpu3nc.tcl (top fpu3n, 75 MHz), on the build PC:

| | fpu3n 4f14269 | fpu3c f9994e5 |
|---|---|---|
| LUTs (fpu3n) | 8,978 | 9,249 |
| ctl | 2,844 | 3,103 |
| ex | 6,134 | 6,146 |
| worst slack | +1.861 ns | +2.080 ns |
| logic levels | max 12 | max 12 (datapath); control paths <= 10 |

c3_fpu OOC (top c3_fpu, core3-work/runs/fpu3c/tcl/ooc_c3fpu.tcl): 9,531 -> 9,622 LUTs (+91). By change: store
shortcut about +130-150 (ctl), dispatch about +33 (ctl), C3_FPX_DIRECT -58 LUTs and -174 FFs (fpx).
The first version of the shortcut used a ripple incrementer: 17 levels (CARRY4 counts), slack -0.24 ns. The 4-bit-block
parallel prefix on the raw packed bits fixed that.

Board build fpga/build/ck_C3f4 (`BUILD=release DEFINES="SYS75 CORE3 FPU3N"`, rom / cfg / img from ck_C3d4):

| | ck_C3f2 (fpu3n) | ck_C3f4 (fpu3c) |
|---|---|---|
| WNS / WHS | +0.269 / +0.024 ns | +0.168 / +0.016 ns |
| worst path | FPU (xa -> d_qf -> go -> DSP) | vga_inst/render (d_addr -> memory_address) |
| FPU worst setup | +0.269 ns | +0.264 ns (ctl xa -> ex u_dp w_na CE) |
| Slice LUTs | 47,584 | 47,762 |
| Slices | 14,741 | 14,708 |

(ck_C3f3, the same RTL, crashed in route_design: a Vivado segfault; its post-place WNS was +0.060 ns.)

### Open items

- Dependent arithmetic chains (rows 11, 12, 13, 16, 17, 1d) are still at 6 cycles per operation: see above.
- C3_FPX_DIRECT changes the c3_fpu / fpu3n handshake (start, the store pieces' ack, the CF / RF pointers and the
  snapshot req / ack are now combinational or unregistered); the abort path (f_abort) is still registered. Any fix to
  the c3_fpu / FPU3N handshake (for example the ck_C3g1 Quake hang) needs to be checked against both modes.
