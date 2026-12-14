# Core 2: a staged, microcoded x86 core

Status: started 18 Nov 2026. The plan and its progress; each chunk of work updates this file.

## Why

Our first core (`hw/rtl/cpu/core/cpu_core.v`, `OWN_CORE`) is a sequential step machine. It runs
Windows 95 and DOS, but about 16k of its LUTs are per-state control: every state builds its own
addresses, write values and register selects. A whole day of tuning it (pipeline step 1, the
shared AGU "P1") never converged. Each fix moved the critical path one step over, and sharing
one adder through ~70 call sites saved only ~220 LUTs, because the per-site multiplexers stay.
The FPU build is ~98 % full and has not met timing since step 1.

Core 2 is a replacement built in the shape that fixes both problems by construction:

- **Timing:** the work is cut into stages with registers between them. No path crosses more
  than one stage, so no 25-30-level paths.
- **Area:** one datapath (register file with two read ports, one address unit, one ALU /
  shifter, one write port). Simple instructions are decoded straight into one micro-op.
  Complex ones run as **microcode**: short sequences of micro-ops read from a table, which drive
  the same datapath. Control lives in table entries, not in thousands of LUTs of state logic.

It was built next to core 1 (`OWN_CORE2`), which kept the board running (HmA with our VGA BIOS)
until core 2 passed everything core 1 did. Since 1 Dec 2026 core 2 is the only core: core 1 and the `OWN_*`
defines went with ao486 (docs/AO486_REMOVAL.md); core 1's ALU, decoder, mul/div and I/O modules
(`hw/rtl/cpu/core/`) stay, used by core 2.

## Shape

```
 F   prefetch queue (exists: cpu_memory's prefetch FIFO -> 24-byte queue)
 D   decode: cpu_decode (exists) -> one micro-op (simple) or a microcode entry point (complex);
     the microcode sequencer steps through the entry's micro-ops, one per cycle
 A   register read (2 ports), address unit (base + index*scale + disp, + segment base,
     limit / rights check), load request to the memory unit
 X   ALU / shifter / mul-div start / branch resolve / load data in / protection unit
 W   register + flags write, store request (posted), exceptions taken here (precise),
     retire (the lockstep record)
```

**Micro-op** (registered between stages, ~100 bits):

| field | meaning |
|---|---|
| `cls` | ALU, SHIFT, MOV, LOAD, STORE, RMW, LEA, BRANCH, MULDIV, IO, SEG, SYS, FPU, NOP |
| `fn` | operation inside the class (ALU op, shift kind, condition code, SYS function ...) |
| `sz` | 8 / 16 / 32 |
| `ra`, `rb`, `rd` | register numbers: 0-7 general, 8-11 microcode temporaries T0-T3, 12+ special (EIP, the next EIP, a segment field) |
| `immb` | operand B is the immediate / a microcode constant |
| `mem` | address mode: base, index, scale, displacement source, segment, stack wrap mask |
| `fw` | flags written (mask), flags read |
| `last` | the last micro-op of the instruction: retire, the next EIP, interrupts allowed after it |
| `ucbr` | microcode branch: next micro-op on a condition (fault, flag, protection result, zero count) |

**Microcode** is written as text (`hw/rtl/cpu/core2/ucode/*.uc`), one line per micro-op with
labels, and assembled by `tools/ucasm.py` into a Verilog ROM (`ucode_rom.vh`). It is a LUT ROM,
since block RAM is ~99 % used. Expected size is ~600-1000 micro-ops, about 1-1.5k LUTs.

**Protection unit** (in X): one combinational block that checks a selector + descriptor for a
given use (CS/SS/data load, gate, TSS, LDT; CPL/RPL/DPL, type, present, limit) and returns a
result: fault vector and error code, or OK. Microcode branches on it instead of encoding every
rule as micro-ops. Its rules come from core 1's verified code.

**Hazards (first version):** one micro-op per stage, in order. A scoreboard stalls A while a
source register has a write pending in X or W. No forwarding yet: correct first, then fast.

**Exceptions:** a fault rides with its micro-op to W. W discards younger micro-ops, and the
sequencer jumps to the delivery microcode (real-mode IVT / protected-mode IDT, gates, the
privilege-change stack switch, #DF rules). Interrupts are taken in D between instructions.

**Interfaces:** core 1's ports and its retire record (`rt_valid`, `eip`, `r[]`, `sel[]`,
`sd[]`, `rt_eflags`, the names the testbench and lockstep read), cpu_memory, cpu_io, cpu_muldiv,
the FPU, and the DEBUG_SNAP / IRQ_DBG outputs, so pc_soc, the lockstep tools and the board
harness work unchanged.

## Chunks (each: code + this file updated + lockstep; board builds from C4)

| # | Chunk | Done when |
|---|---|---|
| C0 ✅ | This document; `hw/rtl/cpu/core2/` skeleton (ports = core 1's); `OWN_CORE2` in pc_soc / tb / lockstep; `tools/ucasm.py` | the skeleton builds; the lockstep runner selects core 2 |
| C1 ✅ | D/A/X/W with register / immediate forms: MOV, ALU, INC/DEC, TEST, LEA, NOP, CLC/STC/CMC/CLD/STD, XCHG r, CBW/CWD; JMP / Jcc near | a directed real-mode test matches in lockstep |
| C2 ✅ | Memory: loads, stores, read-modify-write, PUSH/POP, CALL/RET near, MOVZX/MOVSX, SETcc, segment overrides; the memory unit interface | directed memory tests match |
| C3 ✅ | Microcode sequencer + all real-mode instructions (strings and REP, MUL/DIV, shifts/rotates, BCD, far CALL/JMP/RET, INT/IRET, I/O, ENTER/LEAVE, PUSHA/POPA, LOOP/JCXZ, segment loads, HLT, the FPU interface) | lockstep `real` random programs match; the BIOS boots to DOS in simulation |
| C4 ✅ | Protected mode: protection unit, descriptor loads, gates, privilege changes, exceptions / #DF, paging and page faults, CR/DR, LGDT/LIDT/LLDT/LTR, ARPL/LAR/LSL/VERR/VERW | lockstep pm32, pm32p, sys, ring3, int_gp_ring3, cpl_after_pe; **first FPU board build: area and timing** |
| C5 | V86, task switches, the rest (CPUID, INVD/WBINVD, INVLPG, LOCK, the 486 corner cases from docs/CPU_DIFFERENCES.md), DEBUG_SNAP / IRQ_DBG outputs | lockstep all modes + smc + the FPU regression; Windows 95 boots on the board; the full CrystalMark run (disk tests in MS-DOS compatibility mode), then a 3D screensaver and Exit to MS-DOS (core 1 fails this; ao486 passes) |
| C6 | Speed: forwarding (X->A, W->A), load overlap, branch redirect in D, the stack engine, string ops on the fast path | cpu_bench + CrystalMark / TOPBENCH above core 1 |

## Verification

Every chunk uses the existing tools: `tools/lockstep/batch.sh MODE ...` (until 1 Dec 2026 with
`DEFINES=OWN_CORE2`; core 2 is now the only core, no define needed), the directed tests in
`tools/lockstep/directed/`, `sim/fpu/regress.sh`, `sim/cpu_bench`. Core 1's opcode sweep and
docs/CPU_DIFFERENCES.md are the reference for 486 behaviour. Nothing is loaded on the board
before C4 builds and passes lockstep.

## Progress

- 2 Dec 2026, **C12: store buffer, ESC issue, a lost micro-op** (#53, #54). An ESC may follow ESCs through A / X
  while one runs in W (`esc_follow`; not FWAIT, nothing behind FNSTSW AX; the D side tests only the class: the first
  build with the ModR/M check missed timing by 1.3 ns on the fetch queue's path). One-entry store buffer (`sb_*`): a
  plain store commits when W asks for its write, the buffer keeps the request up until write_done; nothing younger
  commits, no I/O, no FPU start, no interrupt (pipe_empty) while it is unconfirmed; on its fault (`sb_flt`, part of
  w_redir) everything younger is flushed and the store runs again from `sb_eip`, unbuffered. The x87 interrupt test
  found a lost store: the A -> X move had become the else of C7c's orphan-fault test - a micro-op leaving A in the
  cycle a flushed load's read faulted vanished (fixed; rare before, as it needed a slow walk to end just then).
  Debug: `+c2sb` (buffer events, 30 cycles after a buffer fault). FWAIT waits on the FPU's `idle` (FPU overlap).

- 24 Nov 2026, **C11 plan: one load / store per cycle (task #39)** - analysis, no code yet. Today `mov r,[m]` 2.5 and
  `mov [m],r` 2.6 cycles (docs/CYCLES_VS_486.md; a 486: 1). Cycle trace (+c2cyc): each load spends 2 cycles in A
  (request, then done). Three places serialize:
  1. **cpu_tlb**: IDLE -> S_READ_CHECK (fast hit: done) -> IDLE; a read is accepted only in IDLE. READ_CHECK uses the
     request's length live from cpu_memory (`dcacheread_length = tlbread_length`), so the request must be held.
  2. **cpu_memory**: SP_IDLE -> SP_FIRST (rd_now) -> SP_IDLE, holding tlbread_do / address until done.
  3. **core**: a load leaves A a cycle after its read was issued (a_rdiss, a register; C7b) - C3q7's attempt to leave
     in the issue cycle (a_rdy on read_done) failed timing by 1.36 ns.
  The dcache allows more: its block RAM can pre-read the next set in the cycle the current fast hit completes
  (q / q_off / q_idx are registers).
  Plan (each step lockstep-clean before the next; timing checked with build/core2_ooc before a board build):
  - a. cpu_tlb: latch the read's length (rlen) at acceptance and use it in READ_CHECK and the walk paths (no change
    while requests are held). A second request port (tlbread2_do / address / length / cpl / rmw): in READ_CHECK on a
    fast hit, with no write / check / code / flush waiting and no AC check possible, accept it (stay in READ_CHECK,
    n_linear = its address). The dcache pre-read address in READ_CHECK must not depend on the hit (timing): select it
    by state only (the next port's address if valid, else the current one) - the RAM then holds the next set.
  - b. cpu_dcache: S_RCHECK re-reads the set when q_idx != the request's set (a fast miss or a TLB-miss PDE read after
    the pre-read went to the next request's set): +1 cycle on those rare paths, none on hits.
  - c. cpu_memory: a "next read" port passed to the TLB for single-line plain loads; the accept output (read2_acc)
    goes back to the core; SP_FIRST stays in SP_FIRST for the accepted one (rs_len2 = 0).
  - d. core: A presents its load on the next port while the previous read is in flight (address from a_lin_c, the
    path the early load already uses), the load moves to X on acceptance (x_ldw: data next cycle, faults in X - the
    C7b/c machinery), ESC / descriptor / RMW / locked / line-crossing loads keep the old port. The open problem is
    A's advance in the issue cycle: it must depend on the TLB's acceptance (combinational through cpu_memory), not on
    the hit - the path to watch in the OOC timing.
  - e. stores: the posted-write fast path already completes in IDLE; the same accept-in-the-done-cycle for writes.
  Risk: high (memory ordering, faults, orphan reads, SMC, x87 memory operands); expected gain ~10-20 % on integer code.
  **Corrected by the steady-state trace (24 Nov):** a load is 2.0 cycles (the 2.5 included cold fetch misses), X takes a
  hit in one cycle (data is captured as the load moves A -> X): the only serialization is A holding the load for the
  issue and the data cycle. One load per cycle therefore needs a memory stage M between A and X (bypassed when empty)
  plus the back-to-back accept of steps a-c; the ~10-20 % estimate was not measured. Counters on real code first
  (scratch build: avoidable load bubbles / dependent ones / store wait cycles, Windows boot in sim/sysbios).
  **Result: dropped.** Real-mode part of a Win95 boot: avoidable load bubbles 1.3 %, store waits 8.0 %, CPI 4.7. (Correction: the protected-mode part that
  ran later shows 3.4 % avoidable, store waits 6.8 %, CPI 5.0; still small.)
  Steps a-b reverted (in d626df6's history).

- 24 Nov 2026, **C10: REP MOVSB in dword runs** (simulation; `C10_NO_MOVSB4` turns it off): rep movsb 6.1 -> 1.6 cycles
  per byte (cpu_bench pm, 256 bytes; a 486: 3). Found by the board profiler: CrystalMark 2D Image spends 8.7 % in KERNEL's
  flat `rep movsb` copy. At the REP's first micro-op D waits for the pipeline to drain, then reads ECX / ESI / EDI / DF /
  the segments (mv_st: capture, then decide) and takes d_mvn = the 4-byte steps both pointers make without crossing a
  page, a 64 KB wrap (16-bit addresses) or a segment limit; the elements are dword loads / stores, the REP end (fn 4)
  steps ECX by 4, D ends the loop after the run and W's REP end returns to the same EIP when ECX is not 0, so the REP
  decides again (next page, or bytes for the last 0-3). A run never crosses a page: a fault can only come from its first
  element, with ESI / EDI / ECX / CR2 exactly as a byte copy. Not backwards, not with the destination 1-3 bytes ahead
  of the source (byte replication), not with an expand-down segment. New directed test `c10_movsb.S` (lengths 0-40 x
  distances -5..+5 across a page, far copies across a page, DF = 1, 16-bit wraps, 32-bit addresses): 198,101
  instructions MATCH; c2_movs_pf / c2_mbr_movs / c2_smcrep MATCH.

- 23 Nov 2026, **D waits for an event's final jump** (`d_evw`; found by the new `gen_rand --mode task`, task 1). When
  the last micro-op of an event (INT / exception / interrupt delivery, a task switch) issued, D cleared ev_pend but
  kept its instruction (`d_ready`) and went on decoding it and the queue behind it until W's jump flushed them -
  wrong-context work. A task switch back from B to A decoded B's code in A's context; one of those micro-ops was an
  ADD to memory whose read (an RMW: the TLB treats it as a write) set page 0's Accessed + Dirty bits, which the
  checksum over the page tables caught. Now D neither issues nor takes new instructions from that micro-op until
  W redirects (or the pipeline drains, for an event that ends without a jump). No speed cost: whatever D issued
  there was always flushed. Regression: task mode seeds 1-5 MATCH (about 156,000 instructions each).
- 23 Nov 2026, **C9: near indirect JMP / CALL r/m predicted at fetch** (task 31; was: fetch ran on past them, W
  redirected every one). cpu_bench (32-bit PM, new rows): `mov edx, imm / jmp edx` 6.3 -> 2.6 per instruction,
  `mov [m], imm / jmp [m]` 6.3 -> 3.6, `mov / call edx / jmp / ret` 6.1 -> 3.9; every other row unchanged.
  - Ways A / B got a third kind bit, **indirect** (entry 49 bits: { IND, CALL, tag, byte, target }; `fpk*` / `d_fpk`
    are 3 bits, `btb_kd` = { IND, RET, CALL }). An indirect CALL entry also has the CALL bit, so the RET way's
    return-address bookkeeping (`rx_c`) counts it like a direct CALL.
  - **D2** cannot check the target, so a prediction of the indirect kind at an FF /2 or FF /4 (`d_isind`) is taken on
    trust: the instruction's last micro-op (the C_JMPR / C_CALL fn 1) issues as predicted (`d_ipred`: `a_pred`,
    `a_jr`, `a_ptgt` = the fetched target) and gets a dr entry (`d_iredir`, the SMC watch on the target) with no
    refetch. `d_fpfix` leaves those instructions alone (the memory forms' load micro-op comes first).
  - **W** checks the target: `w_pmatch` now also compares C_CALL fn 1 (`msk(x_b, x_msz)`); a wrong one -> W's
    redirect as before. **Training is W's** (`w_itr`: an indirect JMP / CALL W redirects - unpredicted or wrong, not
    faulting): { IND, CALL, the last byte's EIP (w_nxt - 1), w_tgt } into the way that predicted it (`w_ipf` /
    `w_ipw`, carried with the micro-op as `*_ind`, `*_ipf`, `*_ipw`), else the set's victim. It always comes with
    `w_redir`, so it never collides with D2's training requests (they wait for ~w_redir).
  - Tests: `c9_ind.S` (pm32: JMP reg / [mem] / [table + index], CALL reg / [mem], rotating and alternating targets,
    a jump to the next instruction, back-to-back indirect jumps, a callee that returns elsewhere, an indirect CALL +
    RET in one block, 66h JMP / CALL r/m16, code in RAM: the jump table and the target's code patched, the JMP patched
    to NOPs): MATCH, 680 indirect hits (`+c2btb` shows `hitI`).
- 23 Nov 2026, **task 32: two small CPU differences fixed** (docs/CPU_DIFFERENCES.md P4, T9). FWAIT raises #NM with
  CR0.MP and TS; GDT / LDT / IDT / TSS accesses (AM_DESC, AM_LIN) are supervisor accesses for the page checks
  (`rd_sys` / `wr_sys`; the call gate's parameter copy keeps CPL: `u_usr`). Test `c2_sysacc.S` (the tables on
  supervisor-only pages, used from ring 3; the old core stops at the first descriptor load).
- 23 Nov 2026, **C8: RETs predicted at fetch** (was: D2 redirected every RET from the return stack, `d_retearly`,
  and fetch then sat empty ~4 cycles). cpu_bench (32-bit PM): call/ret near 5.4 -> 4.2, ret only 5.6 -> 4.3 (per
  instruction; ~3.6 cycles saved per RET); every other row unchanged.
  - **RET way** of the BTB (`btbr`, LUT RAM, 64 sets by EIP[8:3] like ways A / B): { tag, the byte of a RET, the byte
    of a later RET in the same block + valid } - two RETs per 8-byte block, kept sorted (tiny functions put two RETs
    in one block). No target: it comes from the return stack. RETs got their own way because short code (cpu_bench's
    `call f / jmp / f: ret` groups) puts a CALL, a JMP and a RET in one block - with RETs in ways A / B the three
    thrashed and call/ret got slower (6.1). Ways A / B carry a CALL bit now (direct CALL vs JMP / Jcc / LOOP).
  - **The predicted return address** (`rx_c`, registered with the lookup into `rx_t`): D2's return-stack top with the
    CALL / RETs between fetch and D2 applied, youngest first - the fp FIFO entries, the buffer's prediction (`n_fp`),
    D2's own instruction (by opcode: a CALL / RET that D2 redirected itself is on the right path). A predicted CALL
    pushes its cut (`fpe*` / `n_fpe` are 32 bits now: the fall-through, at the default operand size); a RET pops one
    more. An unpredicted CALL / RET in the queue / buffer is ignored: D2 or W redirects at it, so whatever fetch does
    after it is dropped. One pop beyond those CALLs reads `ras_2nd`; deeper (or too few stack entries) -> unknown,
    and the RET way does not hit (`rx_okc` is folded into the `tr*` lookup registers - no term in the hit path).
    The one-cycle-old value is exact: a hit is never followed by a hit in the next cycle (`pr_fr` blocks `pf_take`),
    and every other change to the in-flight set either just moves an entry along or comes with a fetch restart.
  - **D2** accepts a fetch-predicted RET iff it redirects it itself and `d_fpt == ras_top` (`d_rfok`, the analogue of
    `d_fpok`): no prefetch restart, the decoded target stays in the buffer; `d_rp` / `d_rtgt`, the dr FIFO entry and
    W's `w_pmatch` check are as before (RET imm16 unchanged: the prediction is only the target). A wrong one -> D2's
    own redirect as before; a RET-way hit on a non-RET -> `d_fpfix` / `d_fxfix`, entry dropped.
  - **Training**: a RET D2 redirects without a right RET-way prediction, and also a RET D2 could not redirect (two D
    redirects in flight) - next time it waits for one (`d_take`'s `d_fp && dr_n == 2` term) and is predicted. A way-A/B
    entry hit on a RET is dropped, a RET-way entry hit on a jump too; a jump predicted with the wrong kind is retrained.
  - **Timing**: all training / invalidation requests are registered (`bt_*`) and written a cycle later - D2's decision
    (`d_take`, `d_fpok`) is no longer in the BTB write paths (C3q7's worst path ended at `btb_va`). The hit path got
    shorter, not longer: each candidate's in-chunk length (`ka1` ... `kr2` = position - chunk start + 1) and the
    within-block order bits (`l1ba` ...) are computed a cycle ahead (the chunk's start is `f_eip_n` there), leaving a
    5-bit compare with `pf_cnt` and a one-hot select (6 candidates) in the hit cycle; the RET target is a 2:1 mux
    after the select (`btb_tg`). OOC check (cpu_core2 alone, NO_FPU, 20 ns, routed): WNS -0.77 ns before / -0.11 ns
    after, the same worst path both times (queue -> decoder -> q_eip); no BTB / return-target path in the worst 40.
    Area (synthesis, cpu_core2's own logic): +77 LUTs (-23 logic, +100 LUT RAM), +266 FFs.
  - Tests: `c8_ret.S` (pm32: leaf / nested / back-to-back RETs, RET 8, recursion to depth 17, swapped return address,
    PUSH + RET, a skipped frame, CALL reg / [mem], INT 30h handler with calls, xorshift Jcc around calls, 16-bit PM
    code with a 16-bit stack, code in RAM: 66h CALL rel16 / RET, a RET patched to NOP and back, a NOP patched to RET,
    a CALL's displacement patched) and `c8_ret_real.S` (the same in real mode, plus far CALL / RETF between near ones,
    66h CALL rel32 / RET): MATCH. `sim/rp/c8_irq.S` (self-checking, timer IRQs into call / ret-heavy code with calls
    in the handler, checksum IRQ off vs on): B0. Simulation: `+c8ret` lists every RET as D2 starts it; `+c2btb` now
    shows hitR / hitC / okR / badR. Regression (snapshot): 73 of 76 MATCH (c2_orph_irq: IRQ timing, self-checking;
    x87 pc0 / si8: by design).

- 22 Nov 2026, **C5: hardware task switches** (for Quake's CWSDPMI in plain DOS: its JMP to TSS 70h raised #GP, and
  its IDT has task gates for #GP / #DF). 32-bit TSSs only (a 16-bit TSS: #GP(sel)); the T bit is ignored.
  - Entry points: far JMP / CALL (ptr and m16:32) to an available TSS or a task gate in the GDT / LDT (DPL >= CPL,
    RPL), INT n / exceptions / interrupts through an IDT task gate (C_GATE takes type 5; INT n checks its DPL),
    IRET with NT (to the back link, which must be a busy TSS).
  - Shape: the switch runs as an **event**: far_xfer (step 3) / IRET (step 0) issue a `C_TSS` start micro-op; X does
    the DPL / gate-present checks and W, instead of committing, raises a pseudo-event (`w_tsgo`: ev_pend + `ev_ts`,
    `ev_tsrc` JMP / CALL / IRET / INT, `ev_ret` = the next EIP, `ev_soft` so a fault is reported at the JMP). An IDT
    task gate sets ev_ts at the gate's commit. D's event branch then issues `ts_uop` (69 micro-ops, one at a time,
    pipeline empty; step list in the code): new TSS selector + descriptor (probe DLD), check (#TS / #NP / #GP), save
    EIP EFLAGS EAX..EDI ES..GS in the old TSS, busy bits / back link, TR + CR0.TS (the commit point: `ev_tsc`, faults
    from here are the new task's, at its EIP - `ev_eip0`, no #DF), the new registers, EFLAGS (NT for CALL / INT),
    CR3, LDT and the six selectors are read from the new TSS with the old CR3 (selectors written raw into sel[],
    C_RSEG fn 16; V86 tasks: real-style there), then CR3 (`C_TSS` fn 3: no refetch), LDTR (#TS), EFLAGS, CS SS ES DS
    FS GS with the task-switch rules (C_SEGW fn[4:3] = 01: #TS / #NP / #SS, CPL = the new CS's RPL), the error code
    of an exception on the new stack, and a jump to the new EIP (a CS limit violation: the fetch's #GP(0)).
  - No new term in d_take / the queue / A's load path: the logic is in D2's event-branch micro-op table, one new X
    case (C_TSS), one extra SEGW rule set, W writes of TR / LDTR / CR3 / sel[]. One new class, C_TSS (56).
  - Tests: `c2_task.S` (JMP to a TSS and back, CALL + IRET with NT, INT through a task gate), `c2_task2.S` (task gate
    in the GDT by JMP and CALL, CR3 + LDT loaded by the switch - two page directories mapping one page differently,
    #GP through an IDT task gate with the error code on the handler task's stack, JMP to a busy TSS -> #GP, busy bits,
    CR0.TS), `c2_task3.S` (#NP in the new task's DS load, handled in the new task; a V86 task: JMP into it, INT 41h
    through a DPL-3 task gate back, IRET with NT into V86 again): all MATCH. Regression (snapshot): 68 of 70 MATCH
    (the x87 pc0 / si8 divergences by design). Differences from a 486 / QEMU: docs/CPU_DIFFERENCES.md T1-T9.

- 20-21 Nov 2026 (night, unattended), **C6: branch prediction, loads past stores, MOVS** (C2y on the board boots
  Windows; C2z building). cpu_bench (32-bit PM) against C2xa: call/ret 8.6 -> 5.9, ret only ~8.8 -> 6.1, taken
  forward Jcc pair 4.9 -> 3.5, push/pop 4.3 -> 3.8, `rep movsd` 8.3 -> 7.3 per dword, pushf/popf 6.7 -> 6.2.
  - Return-address stack: 8 entries, pushed by near CALL as it issues (D2), popped by near RET. A RET redirects
    the prefetcher as its first micro-op (the stack load) issues (`d_retearly`); its jump micro-op carries the
    predicted target (`d_rp` / `d_rtgt`), and W flushes only if the loaded return address differs (`w_pmatch`).
  - Two D redirects in flight (was one): each predicted jump carries its own target (`a_ptgt` / `x_ptgt`) and a
    flag (`a_jr` ...); the code-overwrite watch is a two-entry FIFO (`dr_lin0/1`, `dr_bad0/1`, `dr_n`) retired
    in order by W.
  - Jcc / LOOP predictor: 256 two-bit counters by EIP[7:0] (`bht`), read as D1 hands the instruction to D2,
    trained as the branch retires; the untrained state (01) falls back to the static rule (backward taken).
  - Loads past stores: a load no longer waits for every older store in X / W (`st_pending`), only for a store in
    X, a line-crossing store in W, or a W store into fetched code (`ld_st_wait`). A store in W is ordered ahead
    of the load by the memory unit itself (one TLB, a write before a read, from W's first cycle), so this is safe
    for any address, linear aliases included. Two bugs found on the way (lockstep): a W store that page-faults
    must wait for a read in flight like the other redirects (else the read's data landed in the #PF delivery's
    IDT gate load), and a W store into fetched code must not have a read pass it (`c2_smcrep` hung).
    `C6_NO_LDBYP` turns it off.
  - Stores leave A in the cycle their address is computed (`a_fastst`, x_lin from `a_lin_c`; `C6_NO_FASTST`).
  - MOVS is 2 micro-ops per element (was 3): ESI steps with the load (port 2); a fault on the store puts ESI back
    from `si_ckpt` (`w_sirb`). New directed test `c2_movs_pf.S` (REP MOVS/MOVSB/LODS/STOS/CMPS across
    not-present pages, store -> load pairs).
  - Regression: 17 directed + 40 random (5 seeds x 8 modes) MATCH.
  - Simulation: `+c2prof[=N]` stall profile (where cycles go, per interval). The stack-engine check ran a
    40 s Windows boot in simulation with the engine on: no mismatch (the board failure is not reproduced).
- 20 Nov 2026, **C6 continued (board: TOPBENCH 115 -> 123 in clean DOS, Windows OK; C2xa)**:
  - timing headroom: x87 piece address registered (esc_lin), the full decoder's ready registered (q_rdy_r) with a
    much wider fast-length table (moffs, shifts, F6/F7/FE/FF groups, strings, common 0F opcodes: shl r,cl and
    movzx 1.7 -> 0.8); both placer strategies now meet timing (+0.1 to +0.27 ns);
  - REP string fast path v2: STOS / LODS one micro-op per element (the pointer step on port 2), MOVS three;
    rep stosd 6.3 -> 3.1 cycles per dword (board, MEMBENCH);
  - AGU forwarding from W (a base register written by W's micro-op), precise port-2 hazards (byte registers
    mapped like port 1; T registers still wait), POP / PUSH / CALL take ESP from the forwarded base;
  - loads requested in the address cycle (a_lin_c): mov r,[m] 4.0 -> 3.2, add r,[m] 3.6 -> 2.8;
  - INVLPG asks for its TLB flush once (w_invd): repeating it starved a read in flight (deadlock, random sys 13);
  - stack engine (A's own ESP, a_sp, for PUSH / CALL / POP / RET on 32-bit stacks): **removed 5 Dec 2026**. It was
    off (C6_STKENG) since 20 Nov: with it Windows stopped at "Invalid VxD dynamic link call to device number 3,
    service B". Its ESP was never wrong: a_fwd forwarded W's store past a younger one in X, which the stack engine's
    early stack addresses exposed (push gs / pop r32 in the lockstep task / sys / ring3 groups; fixed in a_fwd,
    docs/KNOWN_ISSUES.md). With that fixed it passed lockstep but cost more than it gave: protected-mode PUSH / POP
    in the benchmark ROM -32 % against forwarding in A alone, but the MP3 decoder (compiled 32-bit code) +3.3 %
    slower (its earlier stack loads waited for stores still in X more often), nothing on real-mode or 16-bit code,
    ~1,000 LUTs, and every build with it missed timing by 0.5 - 0.7 ns (stack ops on the address -> store-overlap ->
    stall path). Git history has it (C6_STKENG, the STK_CHK board check).
  - tests: c2_int20.S (ring-0 INT with the frame read / patched through ESP), STACKTST.COM on the board
    (interrupts at ~10 kHz in ring 0 and ring 3: 0 bad iterations on C2w and C2x).
- 19 Nov 2026, **Core 2 gets past VMM init on the board, but not to the desktop** (`build/checkpoints/C2j_iofix2.bit`,
  UART_KBD, WNS +0.007 ns; plain build `C2k_iofix2.bit` +0.075 ns; JTAG only). The splash screen shows, then the
  monitor goes black with the video still in text mode (LD1) - normal and Safe Mode alike (seen by the user;
  the overnight "desktop" was read from heartbeats only and was wrong). Open.
  - C6 step 5: REP string fast path (D loops on the element micro-ops; the REP end is predicted taken, W
    flushes only at the end; not with an interrupt pending or TF; each element is its own fault
    checkpoint). rep movsd 19.2 -> 10.3, rep stosd 14.3 -> 6.3 cycles per element.
  - The board stopped at "Windows protection error. You need to restart your computer." (VMM's real-mode
    loader after a failed protected-mode init; found with DEBUG_SNAP on the board, then reproduced in
    `sim/sysbios` on the OSR 2.5 image with `+sd_file` and a retired-instruction trace armed at the
    second KBC ADh, `+rtrace_kbc=2`). Two bugs in the TSS I/O permission check (C5):
    1. the bitmap word load (AM_LIN + T6) had no hazard on T6 - it read a stale offset;
    2. the check micro-ops ran at the access size - `OUT DX, AL` checked DL as the port, so every port
       above FFh (IDE 1F0h-1F7h, VGA 3C0h-3DFh, ...) used another port's bitmap bit: VMM's traps were
       skipped or wrong ports denied.
    The V86 random mode allowed every port, so neither showed; it now OUTs to 81h-8Fh with some of them
    denied (both bugs diverge there).
  - Timing (cycle-free): the queue's fast shift no longer waits for the full decoder's ready.
- 19 Nov 2026, **Timing met; C5 rest; C6 steps 1-4; first board run.**
  - D1/D2 split build (`build/checkpoints/C2_fpu_d1d2.bit`): **WNS +0.045 ns**, 56.2k LUTs. With C6
    steps 1-2 (`C2_fpu_c6fwd.bit`): **+0.010 ns**, 57.6k LUTs.
  - C5: MOV DRn (DR6/DR7 fixed bits, DR4/DR5 aliases, CPL 0), every CR/DR write refetches, `dbg_user`.
  - C6 step 1: one-entry decoded-instruction buffer between D1 and D2 + core 1's fast length
    pre-decoder (same-cycle queue shift): one instruction decoded per cycle.
  - C6 step 2: operand forwarding: simple results (ALU/MOV/LEA/EXT/XT/SETCC/ADDNF) from W's `w_res`
    into X (producer one ahead) or into the A->X operand latch (producer committing).
  - C6 step 3: branch redirect in D for JMP rel / CALL rel (own prefetch restart address `pf_eip`;
    one redirect in flight; a store into the fetched target code makes W redirect after all).
  - C6 step 4: backward Jcc / LOOP predicted taken in D; W refetches the next instruction on a miss.
  - Board (JTAG, `C2_fpu_d1d2.bit`): our BIOS POSTs and boots the disk, then the board **reset in a
    loop** as DOS started. Cause: a store into already-fetched code inside a multi-micro-op instruction
    (REP MOVS relocating code right after itself) set `stopped` - which is the shutdown line, so the SoC
    reset as on a triple fault. Fixed: the refetch waits for the instruction's last micro-op
    (`smc_pend`). Directed test `c2_smcrep`. `compare.py` now fails a run whose RTL stops early
    (SHORT) - it used to report the shorter prefix as a MATCH, which hid this.
  - cpu_bench (cycles; core 2 now / core 2 at C4 / core 1):

    | instruction | now | C4 | core 1 |
    |---|---|---|---|
    | empty loop | 17.2 | 22.0 | 19.2 |
    | mov r,r / nop | 0.8 / 0.7 | 1.5 / 1.4 | 0.7 / 0.6 |
    | add dependent / inc | 1.1 / 0.7 | 2.4 / 2.3 | 1.6 / 1.5 |
    | mov dep chain | 0.9 | 2.7 | 0.8 |
    | lea dep chain | 2.4 | 2.3 | 0.7 |
    | mov [m],r / mov r,[m] | 2.4 / 4.0 | 2.1 / 3.7 | 2.8 / 3.7 |
    | add [m],r | 5.7 | 5.6 | 6.7 |
    | push/pop | 5.3 | 5.2 | 3.7 |
    | call/ret | 9.0 | 11.3 | 8.3 |
    | jmp short | 5.7 | 7.6 | 5.7 |
    | rep movsd / rep stosd (per element) | 19.2 / 14.3 | 19.2 / 13.3 | 7.2 / 2.2 |

    Left for C6: the string fast path (each REP element is a W redirect now), the stack engine
    (push/pop: the port-2 ESP write stalls), AGU forwarding (lea chains), load-use.
- 19 Nov 2026, **First timing result (C4 core, FPU build): WNS -4.88 ns.** All worst paths: queue -> cpu_decode
  -> D's micro-op table -> d_take -> the D registers' enables (30 levels). Fix: split D like the 486 into
  D1 (length + fields, registered) and D2 (micro-ops from the registered fields) - no throughput cost (D
  takes an instruction at most every other cycle anyway), +1 cycle of refill after a taken branch (to be
  won back by C6's branch redirect). Also in: the TSS I/O permission bitmap (4 check micro-ops before IN /
  OUT / INS / OUTS in V86 or with CPL > IOPL): v86 40 / 41 and ring3 48 MATCH.
- 19 Nov 2026, **C5 part 1: V86.** IRET to V86 (CPL 0, popped VM: pop ESP SS ES DS FS GS, real-style
  V86 descriptors, all flags; the decision is latched for the rest of the IRET since its own flags
  write sets VM), events from V86 through the IDT (target DPL 0; GS FS DS ES pushed after the stack
  switch, data segments null afterwards; EFLAGS pushed with VM), IOPL-sensitive instructions in V86
  (#GP with IOPL < 3), protected-mode POPF / IRET flag rules in V86. **Every random lockstep mode now
  matches: real, pm32, pm32p, sys, ring3, v86, smc (seed 47), plus the directed tests.** Still to do in
  C5: the TSS I/O permission bitmap, task switches, MOV DRx, the DEBUG_SNAP / IRQ_DBG outputs.
  First FPGA build (FPU configuration, C4 core): **55,753 LUTs (88 %)** after synthesis - 5.6k fewer
  than core 1 (61.3k); timing: see the next entry.
- 19 Nov 2026, **C4 done (lockstep).** Call gates: far CALL / JMP in protected mode are serialized sequences
  (far_xfer: D reads the target's descriptor and branches - code segment, or a call gate: gate check,
  target check, same level / inner level with the TSS stack switch and the parameter copy from the old
  stack, addressed through the old SS base kept at the switch), plus fixes: 16-bit LGDT kept only 16 bits
  of the base; a fault while delivering INT n is reported at the INT instruction. Acceptance: **random
  real / pm32 / pm32p / sys / ring3 (seeds 40-46) MATCH, directed int_gp_ring3 (54) and cpl_after_pe
  (29) MATCH, the five C1-C3 directed tests MATCH, sim/fpu_cpu PASS.** Next: the first FPGA build of
  core 2 (area / timing), then C5 (V86, task switches, the rest) and Windows on the board.
- 19 Nov 2026, **C4 part 3c (in progress): privilege changes.** IRET / RETF in protected mode as serialized
  sequences (pm_ret: D reads the popped CS in T1; outer returns pop ESP / SS, load SS checked at the new CPL,
  reload CS, set ESP, null data segments above the new CPL; return rules keep CS.RPL); PM POPF / IRET flag
  rules (IOPL at CPL 0, IF when CPL <= IOPL); events from ring 3: the stack switch from the TSS (SSn:ESPn,
  16- or 32-bit TSS), old SS:ESP pushed, CS loaded with RPL = n. Temporaries T4-T7. Fix: D's event-issue
  condition was OR-ed with the normal one, so event micro-ops did not always wait for the empty pipeline.
  ring3 seed 40 now matches 20,235 instructions (ring-3 page faults and back); it stops at the first
  **call gate** (CALL 0x63:0) - next.
- 19 Nov 2026, **C4 part 3b: system registers.** LTR (busy bit) / LLDT / STR / SLDT / SGDT / SIDT / SMSW / LMSW,
  #GP(0) for CPL > 0 on HLT CLTS MOV CR LGDT LIDT LMSW INVLPG LLDT LTR and for CLI / STI with CPL > IOPL
  (D waits for an EFLAGS write in flight before CLI STI PUSHF POPF INT IRET). sys 40 still MATCH; ring3 40
  reaches the IRETD to ring 3.
  **Next (part 3c), planned:** privilege changes. IRET / RETF in protected mode become serialized
  micro-op sequences (each issued with the pipeline empty) so D can read the popped CS (T1) and branch:
  outer return pops ESP / SS too, checks / loads SS with the new CPL, loads CS keeping its RPL (return
  rules: RPL >= CPL, conforming DPL <= RPL else DPL == RPL), sets ESP, then nulls DS / ES / FS / GS whose
  DPL < new CPL. POPF / IRET flags by CPL / IOPL (IOPL only at CPL 0, IF only when CPL <= IOPL).
  Interrupts / exceptions to an inner level: after the target CS check, save SS / ESP in temporaries,
  read SSn:ESPn from the TSS (32-bit TSS: ESPn at 4+8n, SSn at 8+8n; 16-bit: 2+4n / 4+4n), load SS
  with CPL = n, ESP, push old SS / ESP, then EFLAGS CS EIP (error), and load CS with RPL = n. Needs
  temporaries T4-T7 (the descriptor loads use T2:T3).
- 19 Nov 2026, **C4 part 3a: system tests.** LAR / LSL / VERR / VERW (descriptor probe without faults, core 1's
  rules, ZF), #UD for invalid opcodes (C_BAD now raises vector 6), the 486 LOCK rule, segment register
  numbers 6/7 -> #UD. Fixes: the address unit and D wait for a protected-mode segment write in flight
  (a PUSH after POP SS used the old SS base; D decodes with SS's stack size); D's descriptor-load split
  only for real expansions. Acceptance: **random `sys` seed 40 MATCH (106,474 instructions)**.
- 19 Nov 2026, **C4 part 2: paging and protected-mode exceptions.** Events in protected mode are delivered
  through the IDT by D-generated micro-ops issued one at a time with the pipeline empty (C_GLD gate
  load, C_GATE gate check -> T1 selector / T0 offset, C_DLD + C_GCHK target CS, pushes of EFLAGS / CS /
  EIP / error code at the gate's size, flags, C_SEGW CS + jump), with error codes, CR2 and core 1's
  #DF / triple-fault rules. Page faults: a load's fault rides with its micro-op from A, a store's is
  taken at W, a code fault is held at the queue head and raised by D. TLB flush on CR0 / CR3 writes,
  INVLPG. Precise faults inside multi-micro-op instructions: W checkpoints ESP and EFLAGS at an
  instruction's first micro-op and restores them when a later one faults (POP m, PUSHA, CMPXCHG ...).
  Acceptance: **random pm32p seeds 40, 41, 42 MATCH (372k instructions each)**; pm32 42, real 34 still match.
- 19 Nov 2026, **C4 part 1: protected mode, flat.** Segment writes in protected mode become two micro-ops
  (D steps `d_sub` between them): C_DLD loads the 8-byte descriptor of the selector in B into T2:T3
  (address mode AM_DESC: GDT / LDT base + index; a null selector or one beyond the table makes no
  access and faults in X where the rules say so) and C_SEGW runs core 1's checks in X (type, DPL /
  RPL / CPL, present -> #GP / #SS / #NP with the selector as error code; CS: the new EIP against the
  limit), then W writes selector + descriptor and stores the accessed bit (cancelled when it is set
  or on a fault). Every segment write goes through T1 (MOV sreg, POP sreg, LxS, JMP / CALL / RETF /
  IRET far). LGDT / LIDT; CPL from CS.RPL (cs_pm). Protected-mode exception delivery: part 3 (until
  then such an event stops the simulation). Acceptance: **random pm32 seeds 40 and 41 MATCH (95k
  instructions each)**; real-mode directed tests still match.
- 19 Nov 2026, **C3 done.** The real Bochs BIOS boots on core 2 in simulation (`make bios DISK=test`): POST,
  the VGA BIOS, IDE detection, INT 19h, and the boot-sector disk test (CHS read, write + readback, LBA
  read) - **RESULT: PASS at 8.9M cycles** (screen: docs/img_core2_bios_boot.png). Found on the way: STI
  followed by a pending IRQ deadlocked (D held the next instruction for the interrupt, which waited for
  the shadow to clear when that instruction retired) - fixed; plus a simulation stall watchdog.
- 18 Nov 2026, **FPU interface done.** x87 ESC / FWAIT are serializing: D issues one only with the pipeline
  empty and nothing after it until it retires; W runs it (#NM / #MF checks, start, the memory pieces
  through W's own use of the read / write ports - a store piece is latched and acknowledged when it
  starts, as in core 1 - and the wait for stores / FNSTSW AX). The fpu module is unchanged. Also MOV
  r32, CRn / MOV CRn, r32 / CLTS (CR0 and CR3 writes refetch). Acceptance: **sim/fpu_cpu (CPU + FPU)
  PASS** through core 2; random real-mode seeds 32 and 33 MATCH (after fixing the hazard check of a
  byte source read at another size: MOVZX bx, ch).
- 18 Nov 2026, **C3 part 3 done; real mode complete except the FPU.** Events: an exception (#DE, #BR) or
  INT n / INT3 / INTO marks its micro-op at X; W commits nothing of it, flushes and sets `ev_pend`
  (vector, return IP: the instruction's for a fault, the next one's for a trap); D then generates the
  delivery micro-ops (real mode: IVT entry into T0:T1, push FLAGS, IF = TF = AC = 0, push CS / IP, far
  jump) without consuming queue bytes. Hardware interrupts: D holds the next instruction while the
  PIC asks and IF is or may become 1, takes the interrupt with the pipeline empty (IF and the STI /
  MOV SS shadow final), acknowledges it and delivers it the same way; HLT waits for it. Far CALL /
  JMP / RET (direct, m16:16/32, RETF n), IRET, LDS / LES / LSS / LFS / LGS, CPUID (core 1's 486
  values), SALC. Micro-op class field widened to 6 bits. Acceptance: `c2_c3c.S` **MATCH, 106**;
  **random real-mode lockstep seeds 30 and 31: MATCH (95,089 and 95,295 instructions)**. Left for C3:
  the FPU interface (ESC / WAIT), then the BIOS booting DOS in simulation.
- 18 Nov 2026, **C3 part 2 done.** String instructions (MOVS CMPS STOS LODS SCAS INS OUTS, REP / REPE /
  REPNE, DF both ways, segment override on the source): an element is a short micro-op sequence
  (load, store / compare, ESI / EDI +- size by DF in X); with REP a check micro-op first (count 0:
  redirect to the next instruction, retired) and an end micro-op last (count - 1; again = redirect
  to the same EIP without retiring, so the lockstep trace sees one record per REP instruction, as
  from core 1). One element per pipeline pass - slow until C6. Acceptance: `c2_c3b.S` **MATCH, 241
  instructions**.
- 18 Nov 2026, **C3 part 1 done.** W has a second register write port (POP / RET / POPA = one
  micro-op each: the value and ESP; MUL / DIV: EAX and EDX; XADD; CMPXCHG's accumulator); A reads a
  fixed third operand (EDX for MUL / DIV, EAX for CMPXCHG, T1 for BOUND); X sees the complete EFLAGS
  of the micro-op in W (bypass); cpu_muldiv runs in X (X waits for it). New: MUL / IMUL / DIV / IDIV,
  IMUL 2/3-operand, shifts / rotates (imm, 1, CL; memory), SHLD / SHRD, BT / BTS / BTR / BTC (incl.
  memory with a register bit offset), BSF / BSR, BSWAP, DAA / DAS / AAA / AAS / AAM / AAD, LAHF / SAHF,
  PUSHF / POPF, PUSHA / POPA, ENTER (any level) / LEAVE, LOOP / LOOPE / LOOPNE / JCXZ, XLAT, CMPXCHG,
  XADD, BOUND (in range; #DE / #BR stop the core until part 3 delivers exceptions). Design decision:
  complex instructions are micro-op sequences generated by D (d_k up to 127 steps), not a ROM; a ROM
  only if the area numbers ask for it. Acceptance: `c2_c3a.S` **MATCH, 206 instructions** (undefined
  flags accepted); c2_c1 / c2_c2 still match.
- 18 Nov 2026, **C2 done.** Memory micro-ops: the address unit in A (segment base + base + index *
  scale + disp, wrapped to the address or stack size; computed in A's first cycle into a register),
  loads issued from A (held until done; not past an older store in X / W), stores and all
  architectural writes in W (held until write_done), RMW = load into A + store of the result. A
  redirect waits for a read in flight (never abandoned). A store into fetched code refetches after
  the instruction. Stack ops as micro-op sequences (POP / RET = load T0, ESP += n, use T0; CALL =
  one push-and-jump micro-op). Acceptance: `tools/lockstep/directed/c2_c2.S` - **MATCH, 122
  instructions**; c2_c1 still matches.
- 18 Nov 2026, **C0 + C1 done.** `hw/rtl/cpu/core2/cpu_core2.v` (+ `c2_defs.vh`): F queue, D (cpu_decode ->
  one micro-op; multi-micro-op instructions step a small counter - XCHG = 3 micro-ops through T0),
  A (register read, LEA address, hazard stall), X (cpu_alu, conditions, OUT through cpu_io), W
  (commit, flags, redirect + flush on a taken transfer, retire record). `OWN_CORE2` (with
  `OWN_CORE`) selects it in pc_soc; sim Makefile / build_pc.tcl compile core2/. Acceptance:
  `DEFINES="OWN_CORE OWN_CORE2" tools/lockstep/run.sh tools/lockstep/directed/c2_c1.S real` -
  **MATCH, 87 instructions**. Core 1 unaffected (lockstep real seed 29 match). The microcode
  assembler (`tools/ucasm.py`) moves to C3, where the sequencer needs it.
- 18 Nov 2026: design (this file). Board stays on core 1 (HmA) + our VGA BIOS. Last core-1 tuning
  result, for the record: P1 + two-cycle ALU, FPU build fits (61.8k LUTs) but -0.32 ns
  (queue -> decoder -> x_eip / step, 21-22 levels) - not pursued further.
