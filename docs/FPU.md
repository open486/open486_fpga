# x87 FPU

Our own 487-class floating-point unit (`hw/rtl/fpu/`: `fpu.v`, `fpu_arith.v`, `fpu_decode.v`, `fpu_ucode.vh`), driven
by core 2 (`hw/rtl/cpu/core2/cpu_core2.v`). CPUID reports it (EDX bit 0) and the BIOS detects it at POST. Before the FPU,
the CPU (then ao486) only raised #NM on x87 instructions and Windows 95 emulated them in software - which made the
OpenGL screen savers crawl.

## Phases

1. **Arithmetic core** - done (`hw/rtl/fpu/fpu_arith.v`, commit e7a4fd2).
   80-bit add / sub / mul / div / sqrt with x87 special-value rules, precision and
   rounding control, all six exceptions and C1. Bit-exact against the host CPU's x87
   on 30 000 random vectors (`tools/x87ref.c`, `tools/fpu_vectors.py`,
   `sim/fpu/tb_fpu_arith.v`). ~3300 LUTs, 16 DSPs, 50 MHz.
2. **Instruction unit** (`hw/rtl/fpu/fpu.v`) - the x87 programmer's model on top of the
   core, with a narrow interface to the CPU (below): register stack, TOP, tag word,
   control / status words, the instruction / operand pointers and opcode, and every
   486 instruction except the transcendentals:
   - loads / stores: m16/m32/m64 integer, m32/m64/m80 real, m80 BCD, conversions with
     the store rounding (single / double exponent range, denormals, overflow), FIST
     rounding and integer overflow
   - FXCH, FLD ST(i), FST(P) ST(i), FFREE, FINCSTP / FDECSTP, constants, FCHS, FABS
   - compares: FCOM(P)(P), FUCOM(P)(P), FICOM(P), FTST, FXAM
   - FRNDINT, FSCALE, FXTRACT, FPREM, FPREM1
   - FNINIT, FNCLEX, FLDCW / FNSTCW, FNSTSW m16 / AX, FLDENV / FNSTENV, FRSTOR / FNSAVE
     (16- and 32-bit, real and protected mode layouts)
   - stack overflow / underflow (IE + SF, C1), masked and unmasked responses
   Tested standalone against the host: random x87 instruction sequences run natively
   and in simulation, comparing FNSAVE images.
3. **CPU integration** - done; core 2 drives the FPU (`cpu_core2.v`, section "W: x87 ESC / FWAIT"). ao486 (through
   a patch) and core 1 drove it before they were removed (1 Dec 2026); the fpu module did not change for core 2.
   - decode: `D8`-`DF` become one micro-op of class `C_ESC` (fn 0) carrying `{ ESC[2:0], ModR/M }` and the
     operand size; memory forms compute their address in A but load nothing there. `9B` FWAIT is `C_ESC` fn 1.
   - serializing: D issues an ESC / FWAIT only with the pipeline empty and nothing after it until it retires
     (`esc_in_pipe`); W runs the whole instruction (`esc_st`: 0 checks / start, 1 pieces, 3 end).
   - start: W checks #NM / #MF (below), waits until the FPU is no longer busy with the previous instruction, then
     pulses `start`; `fpu_decode.v` (in the core) gives the number of memory pieces and which are 16-bit (m80 = 3,
     FNSAVE = 27, ...), and whether the instruction loads, stores, is a control instruction or FNSTSW AX.
   - memory pieces, one at a time, at W's linear address + 4 per dword piece / + 2 per word piece (`esc_lin`,
     a register): a load piece is read through the memory unit's read port (the one A uses for loads, taken by W
     with `esc_rd`; 2 or 4 bytes), handed over on `din` / `din_valid`, with one idle cycle before the next; a store
     piece is latched from `dout` and acknowledged (`dout_ack`) when it starts, then written through the write port
     (`esc_wr`; 2 or 4 bytes), the next one after `write_done`. `out_skip` (unmasked exception) ends a store with
     nothing written.
   - end: an instruction that loads or computes retires once its pieces are delivered, without waiting for the
     FPU: the integer instructions after it run while the FPU works (the next ESC / FWAIT waits for `busy` to
     clear). Stores and FNSTSW AX retire when the FPU is idle (all pieces written; FNSTSW AX writes AX then).
     FWAIT retires when the FPU is idle and no error is pending with CR0.NE = 1.
   - a #PF or #AC on a piece aborts the instruction (`abort`: the FPU restores the state it had at the start,
     a store's pop included) and raises the fault at it; it runs again after the handler
   - error reporting: CR0.NE = 1 -> #MF (vector 16) at the next waiting FPU instruction (not the control ones)
     or FWAIT; CR0.NE = 0 -> `fpu_irq13` to the PIC (IRQ 13) while the error is pending
     (until FNCLEX / FNINIT; there is no port 0xF0 latch)
   - #NM: an ESC instruction with EM or TS, FWAIT with MP and TS (CPU_DIFFERENCES P4)
   - BIOS: ours detects the FPU at POST (`init_fpu` in `bios/sys/post.S`: FNINIT, then the equipment word's bit 1);
     the CMOS equipment byte from `tools/mkbootcfg.py` has the coprocessor bit too
   - test: `make -C sim/pc_soc run ROM=fpu_cpu` (`sim/fpu_cpu/fpu_cpu.S`): stores of
     every size at odd addresses, CS override, FNSTSW AX, FNSAVE / FRSTOR, FSIN, #MF and
     #NM handlers; expected results from the host x87 (`sim/fpu_cpu/expect.c`)
4. **Transcendentals** - done: FSIN, FCOS, FSINCOS, FPTAN, FPATAN, F2XM1, FYL2X,
   FYL2XP1 as microprograms of core operations (`tools/fpu_ucode.py` ->
   `fpu_ucode.vh`; two-step pi/2 reduction, polynomials), within 2 ulp of the exact
   result (`tools/fpu_trans.py`, `+tol=N`). BCD (FBLD / FBSTP) too.
5. **Board**: Windows 95 should detect the coprocessor (System Properties shows it)
   and stop trapping x87 instructions; the 3D Flower Box is the benchmark.

## CPU <-> FPU interface (fpu.v)

    start, opcode[10:0] = { ESC[2:0], ModR/M }, op16 (16-bit operand size), pm (protected
        mode, for the environment layout), ip / cs / dp / ds (pointers to record; real
        mode: ip linear, dp the offset; core 2 passes ds = 0)
    abort                 undo the current instruction (core 2: a #PF / #AC on one of its pieces)
    din / din_valid       a piece read from memory (loads, FLDENV, FRSTOR), in order
    dout / out_valid / dout_ack   the next piece to write (stores, FNSTENV, FNSAVE)
    out_word              the current piece is 16 bits
    out_skip              the store is suppressed (unmasked exception): write nothing
    busy                  working; the next ESC / FWAIT (and a store / FNSTSW AX's end) waits for it to clear
    ax_we / ax            FNSTSW AX
    ferr                  an unmasked exception is pending (-> #MF or IRQ 13)
    status                the status word
    unimpl                (never set today; core 2 does not use it)

## Area and timing work (23 Nov 2026)

Out-of-context synthesis + place & route of `fpu` alone (xc7a100t, 20 ns clock, Default
directive; `build/fpuopt/ooct.tcl` style: synth, opt, place, phys_opt, route):

| step | LUTs (synth) | FFs | worst internal slack (routed) | write-path slack |
|---|---|---|---|---|
| before | 16052 | 3273 | +0.115 ns (u_st0 -> i2e) | +0.339 ns |
| 1 write-source select + registered write | 14810 | 3261 | +0.534 ns (u_st0 -> i2e) | - |
| 2 FPREM in fpu_arith | 13353 | 2971 | +0.883 ns | +0.883 ns |
| 2b i2e as sign + magnitude, own exponent converter | 13392 | 2965 | +1.060 ns | +1.060 ns |
| 3 one unpacker (ST1 only for FSCALE) | 12996 | 2887 | +0.645 ns | +0.645 ns |
| 4 registered operand classes | 12727 | 2921 | +0.936 ns (core rounding) | +2.328 ns |
| 5 rounding masks registered (fpu_arith) | 12655 | 3048 | +2.963 ns | +2.963 ns |

With `FPU_AREA` (AreaOptimized_high on the FPU): before 13427 LUTs and no timing margin
(the audit's estimate); after step 4 11779 LUTs but +0.361 ns (the core's rounding path);
after step 5 12461 LUTs / 3043 FFs, worst internal path +1.412 ns (write path +2.605 ns).
With most of the logic gone, area-optimized synthesis now saves only ~200 LUTs over the
Default build (12655); it meets timing with margin if a build needs it.

What changed:

1. **Register write path.** The ~40 write sites no longer assign 80-bit data: `rw*()` name a
   source (`WS_*`: ST0, ST(i), the converted memory operand, i2e, m80, the core's result,
   T2..T5, the FRSTOR image, the FXTRACT significand) or a constant of a small ROM
   (`k_val`: 0, 1, inf, indefinite, pi, pi/2, pi/4, 3pi/4) plus a sign override and the
   quiet bit; one multiplexer per port (`wdata_a`, `wdata_b` - port B only has the few
   sources a second write of a cycle uses) selects the data at the end of the cycle. The
   write is registered (`tg_*`, which already held it for the tag) and reaches the
   register RAM a cycle later; the three read ports and the tag word bypass it (pend_* >
   tg_* > RAM), so no instruction takes a cycle more.
2. **FPREM / FPREM1 / the trig reduction** use fpu_arith's restoring divider (new ops 9
   PREM, 10 PREM1): n + 1 quotient bits in S_DIV, FPREM1's round-to-nearest decided from
   the doubled remainder, the remainder normalized by S_ADD / S_ADDN (as `r + 0` or
   `b - r`) and packed by S_RND (exact; denormal when tiny, UE / DE masked through
   `ar_kcw` = control word 037F). `scale[8]` is the d = -1 case of FPREM1 (one subtraction).
   The quotient comes back on `q_o` / `qrnd` (C0 C3 C1, the trig quadrant and the second
   reduction step). The separate 65-bit divider (pr / pq / pm1 / pkq, X_PREM_RND /
   X_PREM_END / X_PREM_DEN) is gone. The integer converter takes sign and magnitude (no
   negate-then-negate for the trig quotient / FBLD) and the exponent of FXTRACT / FYL2X
   has its own 18-bit converter.
3. **One unpacker**: `u_st0` unpacks ST1 instead of ST0 for FSCALE (opr is known a cycle
   before dispatch, so no extra cycle); FPREM only needs ST1's exponent (`u_st1e`, an
   lzc, no shifter).
4. **Operand classes registered** (`k0_*`, `k1_*`, `ki_*`, `k0_one`, `k_at`, ...): the
   dispatch (X_EXEC) is the only user, and the stack is stable for at least one cycle
   before it (X_IDLE, or X_IN / X_PREP where roff already is the instruction's), so the
   control logic starts from flip-flops instead of read port -> classification.
5. **fpu_arith rounding** (the remaining worst path): the masks of L (`lmask`, `lone`)
   are registered with L in S_RND, and the overflow / wrap tests use `re` / `re + 1` in
   parallel instead of waiting for the rounding carry.

Cycles (sim/fpu/tb_fpu.v `+cyc`, the same programs before / after): every instruction
the same, except FPREM / FPREM1 (average 23.8 -> 25.8 cycles on an FPREM-heavy test,
+6 at most, up to 54 fewer where the old normalizer needed many steps) and the
transcendentals that reduce their argument (FSIN / FCOS / FSINCOS / FPTAN: +2..+5 of
~400, a few faster). Results are bit-identical to before on all tests (including the
known x87 difference CPU_DIFFERENCES I5).
