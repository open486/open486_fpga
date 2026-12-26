# Core 3 build log

Core 3 is built to docs/CORE3_PIPELINE.md (draft 3). This file records what each build step delivered, how it
was measured and what is still open.

## Step 1: the skeleton (December 2026)

### Modules (hw/rtl/cpu/core3/)

| Module | Stage(s) | What it does |
|---|---|---|
| cpu_core3.v | top | core 2's ports and testbench hooks (`rt_valid`, `eip`, `r[]`, `sel[]`, `sd[]`, `rt_eflags`, `sb_flt`); the hold chain `hold(k) = own(k) || (valid(k+1) && hold(k+1))` from W back to A1 |
| c3_fetch.v | F | temporary front end: a 32-byte ring filled from the prefetch FIFO; D1 reads a 12-byte window. The byte count is kept one take behind (`cnt_r - cons_r`) so D1's late take only goes into a register |
| c3_decode.v | D1, D2, queue | D1: prefixes (one a cycle), length decode, EIP (low 6 bits add the take, the upper bits choose between two registers). D2: decode to one micro-op (`c3_defs.vh`, 250 bits), segment bases / GDTR / CR folded in. The 4-entry micro-op queue; D2 stops on its registered count. Writers of segment state, CR0, GDTR, HLT, IN/OUT, far JMP are serializing |
| c3_agu.v | A1 | the queue's read adds what D2 leaves as two parts (DISP + segment base, NXT + branch displacement); register read with two forwarded ports (X, Y); linear address; early ALU (32-bit MOV / ADD / OR / AND / SUB / XOR / INC / DEC / LEA); the ESP step of PUSH / POP / CALL / RET. A pending address register waits here (AGI) |
| c3_dmem.v | A2, M, store queue | A2 issues a load (or M reissues one); the store-queue check (`c3_sqchk`, registered page-offset compares: M / E stores conflict, W / queue entries forward on an exact match); the 4-entry store queue (filled at W, drained one a cycle) |
| c3_mem.v | memory unit | core 3's own (not cpu_memory): accept reads the dcache set (the translation registered with the request), S compares tags against the registered page and answers a load, R writes a store hit from its registers and into the write buffer. A slow engine handles misses (line fill), uncached reads, line-crossing loads and stores; the request behind it is replayed. Write-through, no write allocation, 8-entry write buffer written back to back. Code: cpu_icache as a block, the prefetcher (pointer and limit split like D1's EIP), the 16-entry prefetch FIFO, a restart reads its first line in the restart cycle |
| c3_exec.v | E | cpu_alu; c3_mul; flags (E keeps the speculative OSZAPC / DF); branch resolution. Each ALU operand is one 4:1 mux with a registered select (prepared operand, W's result, W's ESP step, loaded value); the shift count is a register; an operand the mux cannot give (a high byte or a shift count written by the micro-op just ahead) holds E one cycle |
| c3_mul.v | E | IMUL: operands registered, product registered, CF / OF from the product register (2 cycles, as cpu_muldiv) |
| c3_commit.v | W | architectural writes, store-queue push, cpu_io (IN / OUT wait for the store queue and the memory unit), CR0 / CR2 / CR3 / GDTR, the restart (`flush`, a register: a taken branch resolved in E or a serializing micro-op committed) |
| c3_regs.v | | GPRs, selectors with descriptor caches, EFLAGS |

### Instructions

MOV (all register / memory / immediate forms, moffs, Sreg, CR0), MOVZX / MOVSX, LEA, CBW / CWDE / CDQ;
ADD OR ADC SBB AND SUB XOR CMP TEST, INC DEC NEG NOT (8 / 16 / 32 bits, high bytes, register and memory
forms); SHL SHR SAR ROL ROR RCL RCR (1, imm8, CL); IMUL r, r/m, imm and IMUL r, r/m; PUSH / POP (r, imm);
JMP / Jcc / CALL / RET (near, rel8 / rel32 / register / memory, RET imm16); SETcc; NOP, CLC STC CMC CLD STD CLI
STI, HLT, IN / OUT; LGDT, MOV to / from CR0, the real-mode far JMP to protected mode, MOV Sreg in protected
mode (flat descriptors) and real-mode segment arithmetic. Anything else prints UNIMPLEMENTED and stops.

### Tests

`DEFINES=CORE3 tools/lockstep/run.sh FILE.S pm32`; every test below MATCHes QEMU.

| Test | Content | Instructions |
|---|---|---|
| c3n_smoke | prologue, a few moves | 27 |
| c3n_alu | register / immediate ALU ops, all sizes, flags, back-to-back dependencies | 98 |
| c3n_mov | MOV forms, MOVZX / MOVSX, moffs, SIB, LEA, CBW / CWDE / CDQ, Sreg, CR0 | 91 |
| c3n_mem | loads, stores, load-ops, read-modify-write, store-to-load overlaps, line / page crossing | 104 |
| c3n_stack | PUSH / POP, CALL / RET (direct, register, RET imm16), ESP-relative loads | 100 |
| c3n_branch | every Jcc taken / not taken, rel8 / rel32, JMP register / memory, loops, SETcc | 109 |
| c3n_shift | all shifts and rotates, counts 0 / 1 / 17 / 33, registers and memory | 71 |
| c3n_imul | IMUL forms, overflow, an LCG loop | 443 |
| c3n_misc | flag ops, OUT, SETcc to memory, a store / load loop | 247 |
| c3n_hazard | high-byte and shift-count operands from the micro-op just ahead, ESP after PUSH / POP | 66 |
| c3n_cache | the memory unit: line-crossing loads / stores, evictions, write misses, VGA-window stores | 523 |
| c3n_tput | throughput loops (below) | 31071 |

Random programs: `tools/lockstep/gen_rand.py` uses instructions outside step 1 within its first ~11300
records (POPF, INS, ...); those records match, then the core stops at the unimplemented instruction.
`tools/lockstep/c3_rand.py` (+ `c3_mk.py`) generates random programs from the step-1 set only: seeds 1-9
(400 operations each, ~570 instructions) all MATCH.

Core 2 (`DEFINES=` empty) still MATCHes after the shared file-list changes (c10_movsb, c25_rmidt, c26_tf, and
the core 3 c3n_cache / c3n_tput tests).

### Cycles (c3n_tput: 100 iterations of a 32-instruction body, post codes stamp the cycles)

Cycles per instruction, with the loop's overhead taken out (`dec ecx / jnz` alone: 12.7 cycles an iteration).
Core 2 is on the same test.

| Instruction | Core 3 | Core 2 |
|---|---|---|
| load (`mov r, [m]`) | 1.13 | 1.13 |
| store (`mov [m], r`) | 1.05 | 2.38 |
| load-op (`add r, [m]`) | 1.01 | 2.0 |
| push | 1.03 | 2.22 |
| pop | 1.11 | 3.05 |
| register ALU | 1.00 | 0.98 |
| taken JMP | 11.7 | 5.0 |
| store then load of the same address (per instruction) | 2.07 | 1.59 |
| load and store mixed | 1.08 | 1.99 |

Taken branches restart the front end (no prediction in step 1; the predecode / BTB front end is build step 4).
A load of the address a store just ahead writes waits until the store is in W (forwarding sources are
registers only: the store's data is E's result until then).

### Timing (out-of-context synthesis, xc7a100t-1, 13.333 ns)

`core3-work/tools/ooc_core3.tcl` (+ `ooc_core3_stages.tcl`, the per-module summary). Synthesis estimate:
WNS +1.63 ns; 12.4k LUTs, 5.2k registers, 20 block RAM tiles, 4 DSPs.

Most logic levels on a path ending in each module:

| Module | Max levels |
|---|---|
| fetch | 10 |
| dec (D1, D2, queue) | 10 |
| agu (A1) | 14 |
| dmem (A2, M, store queue) | 20 |
| exec (E) | 12 |
| commit (W) | 12 |
| regs | 4 |
| mem (c3_mem, cpu_icache) | 12 |

Every path over 12 levels is the same one: A1's forwarded operand (W's micro-op register -> the forwarding
compares and priority mux, about 9 levels) -> the address adder (8 CARRY4) -> A1's early result / linear
address registered into A2 (`dmem/a2_res`, `dmem/a2_lin`, `agu/a1_ea`: 14-20 levels). The fix belongs in
c3_agu (A1): the forwarding selects registered at the queue -> A1 edge (which stage holds the youngest writer
next cycle), leaving a one-level operand mux before the adder, as E's operands are now.

Fixed on the way: core 2's memory unit (TLB check -> dcache write data, 17 levels) replaced by c3_mem;
E's operand muxes and shift count (14 -> 12); D2's adders moved to the queue read (17 -> 10); D1's EIP and
the fetch count (16 -> 10); the IMUL overflow check (20 -> registered); the prefetcher's pointer / limit
(19 -> 12).

### Deviations from the spec and known gaps

- Paging, faults, interrupts, the TLB and page walker are not in step 1 (the memory unit stops the
  simulation if CR0.PG is set); the translation slot in c3_mem's accept cycle is where the TLB set read and
  compare go.
- No self-modifying-code check, no INVD / WBINVD, cache-disable bits ignored; the descriptor accessed bit is
  not written.
- Loads in the VGA window are uncached in c3_mem; they are not checked by lockstep (QEMU's reference reads
  differ there).
- The memory unit's tag compare for a store is in S; the write itself (enable, way, bytes, data) is R's
  registers; loads that read a set before such a write take the bytes through a one-level merge.
- A1's forwarding path is over budget (above).
- Taken branches cost about 11.7 cycles; a load right behind a store to the same address costs 2 extra cycles.

## Step 2: the integer instruction set and the microcode (December 2026)

### What changed

| Module | Change |
|---|---|
| c3_defs.vh | micro-op record rewritten (266 bits): 4-bit register numbers (0-7 the GPRs, 8-15 the microcode temporaries T0-T7), a general register step (SPW / SPR / SPD: ESP, ESI, EDI), the exit check kind (XC), classes for the slow unit, flags images, loops, strings, CMOV, CPUID, BOUND, DIVH, FARJ. Forwarding record `SW` = 76 bits |
| c3_decode.v | D1 also decides, from the same bytes, whether the instruction is microcoded and its routine (`d2_mc`, `d2_ent`, registered). D2: the one-micro-op table (now all simple forms), or the microcode sequencer: the first cycle reads the routine's first word from the ROM (block RAM, registered output), then one word a cycle is expanded with the instruction's parts (ModR/M registers, sizes, EA, EA + n, push / pop / string addresses with the step by DF, real-mode vector table, ENTER's frame copies, BT*'s bit address, descriptor loads) and queued. Next word: next address, a loop back (REP strings, until E's exit check flushes), or ENTER's counted repeat. D2 keeps its own DF (CLD / STD at decode, reloaded at a restart). No adder on D2's way to the queue (the stack steps are constant selects or values precomputed in the routine's first cycle) |
| tools/core3/ucode.py | the microcode source; writes c3_urom.v (198 words x 92 bits, 67 routines) and c3_uentry.vh (entry addresses, word fields) |
| c3_agu.v | the A1 forwarding fix (below); 16 registers; the register step for any register; the early ALU keeps MOV / ADD / SUB / AND / OR / XOR / INC / DEC (LEA is now E's) |
| c3_exec.v | E keeps the whole speculative EFLAGS image; fast ALU c3_alu (ADD..NOT, shifts and rotates without carry); c3_slow for the rest; results for MOVX, SIGN (CWD / CDQ), CMOV (CMPXCHG), CPUID, SALC, RDFL / WRFL (PUSHF / POPF / LAHF / SAHF / IRET), BOUND; loop / string exit checks (XC) as a taken branch to NXT |
| c3_slow.v (new) | the multi-cycle unit, registered in and out: cpu_alu for RCL / RCR / SHLD / SHRD / BCD / BT* / BSF / BSR / BSWAP (2 cycles); the multiplier for one-operand MUL / IMUL and AAD (5); the divider, one quotient bit a cycle, for DIV / IDIV / AAM (n + 7), divide error flagged (#DE delivery is step 3). `DIVH` latches EDX (the dividend's high half) or, for SHLD / SHRD r/m, r, CL, the count |
| c3_alu.v (new) | E's fast ALU (replaces cpu_alu in the single-cycle path) |
| c3_commit.v | writes any of the 16 registers and the step register; the full EFLAGS image every commit; IN no longer serializes (W takes the port data into its result; the record says "not ok" until then); an instruction ends at its LAST micro-op or at a taken exit (string, INTO) |
| c3_regs.v | 16 registers (GPRs + temporaries), the step port for any register |
| c3_mul.v | removed (c3_slow) |

The memory side is newcore's c3_mem / c3_dmem, merged in unchanged except for the record widths.

### Instructions

New in the table (one micro-op): all ALU forms (8 / 16 / 32, high bytes, register / memory / immediate),
TEST, NEG / NOT, SETcc, MOVZX / MOVSX, CBW / CWDE / CWD / CDQ, LAHF / SAHF, PUSHF / POPF, PUSH / POP r, PUSH imm,
PUSH Sreg, MOV Sreg, r, RET / RET n, JMP / Jcc / CALL near, LOOP / LOOPE / LOOPNE / JCXZ / JECXZ (16 / 32-bit
counts), shifts and rotates incl. RCL / RCR (slow unit), SHLD / SHRD imm, BT / BTS / BTR / BTC r and imm, BSF /
BSR, BSWAP, IMUL 2 / 3-operand, 8-bit MUL / IMUL / DIV / IDIV, AAM / AAD, DAA / DAS / AAA / AAS, SALC, IN / OUT
(imm / DX), STOS / LODS (no REP), WAIT, INVD / WBINVD (no-ops), 66 / 67 prefixes, segment overrides, LOCK
(ignored).

Microcoded (ucode.py): PUSH / POP / CALL m; XCHG (r, r / r, m / eAX); XADD; CMPXCHG; MUL / IMUL / DIV / IDIV
16 / 32 (and 8-bit memory); ENTER (levels 0 / 1 / n, the copy loop repeats), LEAVE; PUSHA / POPA; POP Sreg,
MOV Sreg, m, LDS / LES / LSS / LFS / LGS; far JMP / CALL (direct and memory) and RETF / RETF n; INT n / INT3 /
INTO / IRET (real mode, through the vector table at IDTR.base); MOVS / CMPS / SCAS / INS / OUTS (and REP /
REPE / REPNE of all string instructions); BT* m, r (any bit offset); SHLD / SHRD r/m, r, CL; BOUND; XLAT; CPUID.

Not in step 2 (they print UNIMPLEMENTED / EXCEPTION and stop, as planned): exception and interrupt delivery
(#DE, #BR, #UD, #GP ... and the protected-mode INT gates), task switches, LLDT / LTR / LAR / LSL / VERR / ARPL /
CLTS, paging, V86, the x87.

### Tests

72 programs, all MATCH QEMU (`tools/core3/lsrun.sh`, the parallel version of `tools/lockstep/run.sh`, Verilator once, one
line a program):

| Test | Content | Instructions |
|---|---|---|
| step 1's 12 c3n tests | (step 1 table) | unchanged |
| c3n_muldiv | MUL / IMUL / DIV / IDIV one-operand, all sizes, register / memory, signs; chains; DAA DAS AAA AAS AAM AAD SALC | 613 |
| c3n_str | REP MOVS / STOS / LODS, REPE / REPNE CMPS / SCAS, both directions, counts 0 / 1 / n, FS override, 67-prefixed REP STOSB with the 16-bit wrap, INS / OUTS | 346 |
| c3n_stack2 | PUSHA / POPA (16 / 32), ENTER levels 0 / 1 / 3 and 16-bit, LEAVE, PUSHF / POPF, LAHF / SAHF, PUSH / POP / CALL m, XCHG, XADD, CMPXCHG, LOCK | 120 |
| c3n_bits | BT* (register / immediate / memory with positive, negative and far offsets, 16 / 32), BSF / BSR, BSWAP, SETcc, RCL / RCR, SHLD / SHRD (imm, CL, memory), extends, XLAT, LOOP / LOOPE / LOOPNE / JECXZ / 67 JCXZ / 67 LOOP, BOUND, CPUID 0, IN / OUT, prefixes | 173 |
| c3n_real (real mode) | INT n / INT3 / IRET, far CALL / JMP / RETF direct / memory / 32-bit, LDS / LES / LSS, POP / MOV Sreg, 16-bit strings and wrap, LEA with 16-bit addresses, ENTER / LEAVE, PUSHA / POPA, XLAT | 112 |
| c3n_tput2 | throughput of microcoded instructions (below) | 14197 |

Random programs: `gen_rand.py --count 200`, seeds 1-20, `--mode pm32` and `--mode real`: all 40 MATCH (about
16.9k instructions each; they use POPF, INS / OUTS, string REPs, ENTER, BT*, CMPXCHG, XADD, far calls, INT /
IRET, BCD ...).

Older directed tests (core 1 / 2 era) that MATCH on core 3: c10_movsb, c27_pfx, c2_c1, c2_c2, c2_c3a, c2_c3b,
c2_mbr_movs, c2_mdmiss, c2_orph, c2_popad_add, c3_e2a_replay, c59_ldspec, cpl_after_pe, xms_call (14). Those
that do not, and why:

| Test | Why |
|---|---|
| c25_rmidt | the real-mode IVT limit check raises #GP: exception delivery (step 3) |
| c26_tf | single-step #DB (step 3) |
| c2_c3c | expects #DE to be delivered through the IVT (step 3); everything before it matches |
| c2_int20, c8_ret | INT n in protected mode (gates: step 3) |
| c2_movs_pf, c2_nullldt | stop at CR0.PG (paging: step 3) |
| c2_tlb_sets, c2_orph_pf, c2_orph_irq, c2_iopm*, c2_sysacc, c2_x87_*, c2_task*, c2_nm_after_gp, c2_c5dr, c2_c6dr, int_gp_ring3 | not run: paging, faults, interrupts, TSS, debug registers, x87 (steps 3+) |
| c2_smcrep, c8_ret_real, c9_ind | self-modifying code (the code in RAM is patched; detection is step 3's memory side) |

Test-side notes: the leaf-1 CPUID values are core 2's (486DX4 with FPU, as on the board), not QEMU's; SHLD /
SHRD of a 16-bit operand with a count over 16 is undefined on the 486 and is not tested; a LOOP to itself is
collapsed by compare.py like a REP run, so tests avoid it.

### Cycles

c3n_tput (step 1's loops, same method): unchanged.

| Instruction | Step 2 | Step 1 |
|---|---|---|
| load | 1.13 | 1.13 |
| store | 1.05 | 1.05 |
| load-op | 1.01 | 1.01 |
| push | 1.04 | 1.03 |
| pop | 1.12 | 1.11 |
| register ALU | 1.01 | 1.00 |
| taken JMP | 11.7 | 11.7 |
| store then load | 2.07 | 2.07 |
| load and store mixed | 1.08 | 1.08 |

c3n_tput2 (microcode; per element or per instruction, loop overhead out):

| Instruction | Cycles |
|---|---|
| REP MOVSD (256 dwords) | 2.60 / element |
| REP STOSD (256) | 1.12 / element |
| REP MOVSB (256) | 2.12 / element |
| REPNE SCASD (256) | 2.54 / element |
| LODSD (table) | 1.03 |
| XCHG r, r (3 micro-ops) | 4.0 |
| MUL r32 | 8.0 |
| PUSH [m] / POP [m] (2 micro-ops each) | 3.06 |

A microcoded instruction pays one cycle at its entry (D2 reads the ROM's first word). REP STOSD is one
micro-op an element (store with the EDI step and the ECX count / exit check folded in): about 1 a cycle.
REP MOVS and the compares are two micro-ops an element (load, then store / compare + count), and MOVS's load and
store share the one memory port, so 2-2.6 cycles an element - not the "near 1 a cycle" the plan asked for MOVSD;
that needs a load-store micro-op pair issued together (a second port or a fused string micro-op), left for later.

### Timing (out-of-context synthesis, xc7a100t-1, 13.333 ns)

`core3-work/ooc/s2` (`ooc_core3.tcl`): WNS +1.63 ns; 16.7k LUTs, 6.5k registers, 21 block RAM tiles (the
microcode ROM is one), 4 DSPs. No path over 12 logic levels:

| Module | Max levels (step 1) | Max levels (step 2) |
|---|---|---|
| fetch | 10 | 10 |
| dec | 10 | 12 |
| agu | 14 | 11 |
| dmem | 20 | 12 |
| exec | 12 | 12 |
| commit | 12 | 11 |
| regs | 4 | 6 |
| mem | 12 | 12 |

The A1 forwarding fix (step 1's 14-20-level paths, W's micro-op register -> A1's compares and priority mux ->
the address / early-ALU adder):
- The selects are registered at the queue -> A1 edge: for both micro-ops A1 can hold next (its own while it
  waits, the queue's head) the register numbers are matched against every stage's destination fields (all
  registers); the stages' hold signals, the late ones (the hold chain runs from W back), only pick among the
  matches at the end (next cycle stage k holds stage k-1's micro-op if that one goes, else its own), and
  `keep = a1_v && hold_a1` picks between the two micro-ops last. The register-file value (with W's write of the
  edge passed through) is registered the same way; while A1 waits, only W's writes are merged into it.
- In A1 an operand is a one-hot AND-OR of registers built as a two-level tree (`c3_ao`: three kept groups of
  three sources); A16's second step feeds `a1_ea` in as another source, and the address constant is a register
  (`a1_d`: DISP + base, then the base).
- The address is one carry chain with the carry-save step folded into its propagate LUTs (`c3_add3`: CARRY4
  primitives in synthesis); the scaled index is one LUT6 a bit (`c3_scl`). The early ALU's operand inversion
  and immediate are prepared at the queue read; the add and the other results meet in one LUT after the chain;
  the register step's 16-bit wrap is a carry-blocking bit in the adder instead of a mux after it.
- The YB form (XLAT's AL index) went to microcode (`T0 = EAX & FF`, then `[eBX + T0]`); LEA is no longer early.
Paths found and fixed on the way: the divider setup (64-bit negate: 18 levels -> split over two cycles, 32 bits
each), D2's expansion (an 18-bit adder for the stack step -> constants / precomputed), D1's EIP (the carry into
the upper bits now lands a cycle later).

### Deviations and known gaps

- REP MOVS is 2-2.6 cycles an element, not about 1 (above).
- LEA is computed in E (an LEA result used as an address right after it waits, as any E result does).
- XLAT is two micro-ops.
- INT n / IRET are real mode only; protected-mode gates, exceptions and interrupts are step 3 (the memory side of
  faults is the step-3 memory agent's; the microcode for delivery is mine).
- CPUID: leaf 1 as core 2 (QEMU differs).
- SHLD / SHRD r/m, r, CL take an extra micro-op (the count is latched in the slow unit first).

## Step 3 (memory side)

Branch `step3mem` (from `newcore` 329b96c). Paging (CR0.PG) for data and code, with A/D bits, protection
checks, CR2 and the error code, INVLPG, the CR3 flush, INVD / WBINVD, CR0.CD and self-modifying code.
A page fault is precise and reaches W, but it is not delivered yet: the simulation stops at W with a message.

### What was built

- **TLB** (c3_mem): 32 sets x 4 ways = 128 entries in LUT RAM, set = linear[16:12], valid bits in flops.
  Each entry is 39 bits: {tag = linear[31:17], physical page[19:0], U, W, D, UC}. There are three read ports:
  - port 1: the accept cycle (A2); hit, way, page and UC are registered every cycle as `t_ok / t_hit / t_way /
    t_pg / t_uc`; S compares cache tags with the registered `t_pg`;
  - port 2: a store as it enters W (registered at E -> W as `wl_ok / wl_pg / wl_pg2 / wl_smc`), and the code
    page.
  Victim: the first invalid way, else round-robin. CR3 write flushes all entries (`tlb_flush`). INVLPG drops the
  page's set (`tlb_inv`, `tlb_inv_a`).
- **Where the checks are registered.**
  - Loads: U/S and "translation good" are decided in the A2 lookup and registered in `t_ok`. A load whose
    translation is not good (miss, U/S, page-crossing second page) is answered `ld_slow`, and that is carried
    M -> E (`e_slow`) -> W (`w_slow`). W walks, then restarts the instruction at U_NXT - ILEN; nothing is
    committed.
  - Stores: W/D/U/S and CR0.WP are checked by the port-2 lookup at E -> W (`wl_ok`). If that is not OK, W walks
    and commits with the walk's physical page(s). After a store that walked, the front end restarts after it,
    because younger loads may have read a PTE or PDE the walk changed. The store queue holds physical pages.
  - Code: the fetch keeps one translated page (`cp_*`). On a page crossing or a restart elsewhere it asks
    port 2. On a miss it pushes FIFO marker 14, and D2 turns that into a `C_PFC` micro-op; at W, C_PFC walks
    `cm_lin` and restarts. An instruction that is complete in the ring before the marker is made serializing.
    The fast restart read uses the old page speculatively and is aborted (`fx_bad`, icache `pr_reset`) when
    the page differs.
- **Walker** (c3_mem, states K_IDLE..K_FILL): driven only by W, for the oldest micro-op.
  - W requests it with the store queue empty; the walker waits until the pipe is idle, then uses the engine for
    cached PDE/PTE reads and A/D writes.
  - A/D follow QEMU: PDE.A is set when the PDE is present; PTE.A and D are set only on success.
  - An access that crosses a page walks both pages (`wk_two`).
  - It returns fault, CR2 and error code {U, W, P}. W writes CR2 and stops the simulation
    ("[core3] PAGE FAULT at W: ... stopping").
- **SMC**:
  - A store that lands from the next instruction up to 512 bytes past it (`wl_smc`, registered) makes W restart
    after the store. `smc_hold` blocks fetch until the store is written and its icache invalidation is done.
  - Stores into pages code was read from invalidate icache lines through an 8-entry queue. A 256-bit page filter,
    indexed by pa[19:12]^pa[27:20], decides which stores are queued.
- **Cache control**: CR0.CD makes misses read uncached (no fills). INVD / WBINVD clear the caches; they are
  write-through, so nothing has to be written back.

### Tests

All tests below were run with `DEFINES=CORE3 tools/lockstep/run.sh FILE.S pm32` against QEMU.

- Paging off: c3n_alu, branch, cache, hazard, imul, mem, misc, mov, shift, smoke, stack, tput all MATCH.
  c3_rand.py seeds 1-9 (400 instructions) all MATCH.
- Paging on: all 12 c3n tests converted by the new `tools/lockstep/c3_paged.py` (identity map, PD 3F0000h) MATCH.
  c3_rand seeds 1-9 with paging and `--remap` (the stack, 30000h, 31000h and 70000h mapped to physical
  90000h-93000h) all MATCH.
- New `c3n_pg1.S` MATCH (49343 instructions). It covers loads, stores, push/pop and RMW through mapped pages,
  aliases, A/D bits read back, a read-only page under WP, INVLPG, a CR3 reload, code in mapped pages (including
  an instruction crossing into an untranslated page and one ending exactly at a page end), SMC with paging,
  WBINVD and INVD.
- New `c3n_smc.S` MATCH (SMC with paging off).
- Page-fault tests are sim-only, not lockstep, because delivery is not built. Each stopped with the expected
  values:

  | test | CR2 | error code |
  |---|---|---|
  | c3n_pgf_rd | 00408004 | 0000 |
  | c3n_pgf_wr (read-only, WP) | 00403010 | 0003 |
  | c3n_pgf_code | 00408000 | 0000 |
  | c3n_pgf_x (second page of a crossing store) | 00408000 | 0002 |

- Bugs found and fixed:
  - A/D and protection bit positions in the entry checks.
  - A load reading a PTE the previous store's walk had just set A/D in: fixed by the restart after a store that
    walked.
  - An icache filter alias between pages 3F0h and F0h: fixed by hashing in pa[27:20].

### CPI (c3n_tput)

| | load | store | load-op | push | pop | reg ALU | taken JMP | st+ld same | ld+st mixed |
|---|---|---|---|---|---|---|---|---|---|
| paging off | 1.13 | 1.05 | 1.01 | 1.04 | 1.12 | 1.00 | 11.74 | 2.07 | 1.08 |
| paging on (TLB hits) | 1.16 | 1.07 | 1.03 | 1.07 | 1.14 | 1.02 | 11.75 | 2.09 | 1.04 |

Paging off is unchanged from step 1. With paging on, the raw section cycle counts differ by +14 to +56 cycles in
sections of about 4500 cycles (0 in four sections, -156 in the last). The per-row difference of about 0.02 is
mostly the loop-overhead estimate (12.66 off vs 12.17 on) being subtracted differently. The +14..+56 is the size
of one TLB-miss walk on first touch. That a TLB hit costs nothing extra was not checked separately.

### OOC timing (core3-work/ooc/s3m, 75 MHz)

- WNS +1.619 ns; 14076 LUTs, 6367 FFs. c3_mem grew from 1874 to 3278 registers (TLB valid bits, the
  invalidation queue, the filter).
- mem: max 12 levels. The deepest paths:
  - lim_hi -> icache partial / state (12);
  - regs/sd -> lin_hi1 (12);
  - dmem/m_u -> t_uc (12);
  - tag RAM -> e_got (11);
  - port-1 lookup -> t_pg / t_ok (11);
  - e_n -> e_res (11).
- commit: max 12 (w_spv -> w_res / w_sd, as before). fetch: 10. exec: 12.
- dmem: 52 end points over 12, max 18. All of them start at `exec/e_u` and go through A1's forwarding and
  address adder into `dmem/a2_res`, `a2_lin` and `a2_spv`. This is the step 1 path (20 levels in s1), owned by
  c3_agu / step 2. None of the new paging logic is over 12.

### Changes outside my files (all marked "step 3")

- c3_defs.vh: `C_INVLPG 5'd30` (OP 0 = INVLPG, OP 1 = INVD / WBINVD) and `C_PFC 5'd31`.
- c3_decode.v:
  - `fpf` input; D1 `d1_pfz` issues a C_PFC micro-op for an empty ring at marker 14;
  - D2 registers `d2_cpf / d2_pfm / d2_cnt`;
  - the C_PFC override, or SER for a complete instruction taken under the marker;
  - decode of INVLPG (0F 01 /7), INVD (0F 08) and WBINVD (0F 09).
- c3_agu.v: `agu` includes C_INVLPG (its address goes through A1).
- c3_exec.v: inputs `me_slow`, `mp_ld_slow`; output `e_slow` (the load's slow flag to W).
- c3_fetch.v: output `fpf = fend && pc == 14`.
- c3_commit.v:
  - registers w_slow, w_cross, wk_dn, wk_f, pf_stop, wk_rpa, wk_rpa2;
  - the walk request `wk_req = wk_need && ~wk_dn && sq_n == 0`, and holding W (`own_w`) while it runs;
  - the restart (`w_rs`, rs_eip = U_NXT - ILEN), and the restart after an SMC store or a store that walked
    (`w_srs`, `blk_w`);
  - a taken jump made serializing restarts at its target;
  - tlbinv / tlbinv_a / cacheinv / smc_rs outputs;
  - CR2 and the error code written on a fault; the sim-only fault stop; +c3pg debug.
- cpu_core3.v:
  - wiring;
  - `hold_w = own_w || blk_w`;
  - `cpl3 = cr0[0] && (CS.RPL == 3 || EFLAGS.VM)`;
  - the e_go / e_st / e_u / e_lin / sq_n declarations moved up.

### Left to do

- **#PF delivery**: W already has the fault, CR2 and `pf_errc`; step 2's microcode must turn `pf_ev` into
  vector 14 with the error code instead of the `$finish`.
- **The restart point** is U_NXT - ILEN of the faulting micro-op. For multi-micro-op instructions whose first
  micro-ops committed state (e.g. PUSH m, string ops, CALL), the restart must instead go to the instruction
  start with the committed micro-ops undone, or the instruction must be split so that its memory accesses come
  first. Today only single-commit-point instructions are known correct after a walk.
- **CPL** is taken from CS.RPL / EFLAGS.VM; it should come from step 2's CPL register once there is one.
- **Limits**:
  - SMC detection is linear-distance based. A store through an alias to bytes already in the prefetch ring is
    not seen (icache lines are still invalidated by physical address).
  - Two walks for a page-crossing access take ~70 cycles.
  - The walker uses the dcache path (PDE/PTE lines get cached).
- **Not checked by these tests**: the tb's RESULT line (these ROMs report FAIL there; lockstep is the check).
  Also not covered: PSE / 4 MB pages (not a 486 feature), and the cached-PDE/PTE behaviour against a store from
  another master (no DMA test).

## Step 3: exceptions, interrupts, protection, task switches, V86 (December 2026)

Branch `step2` (worktree core3-step2), on top of the merged memory side. Commits 01cfec4 (WIP), ade76b6 and the
one this section is in.

### What was built

- **Events in microcode.** An exception, fault or interrupt (INTR, HLT wake) becomes an `INT vec` record in D2
  (`d2_b = {vec, CD}`) whose routine is EVP (protected mode: IDT gates, interrupt / trap gates, inner-level stack
  switch, V86 exit, task gates) or INT (real mode). The return address is `ev_rf` (the instruction start for a
  fault; a fault while a software INT is being delivered returns to the INT). IRET / IRETD: real, PM same level,
  outer level, to V86, and NT (task return).
- **Restart.** A fault undoes to the register checkpoint (`w_flt = w_v && ((w_exc && ~w_lslow) || pf_now)`: the
  fault of a load that walks is ignored, its data is garbage). After a load walk inside a microcoded routine
  (`U_MC`), only that micro-op restarts (`rsu` / `rsu_a`, kept across a C_PFC code walk in `rsu_lv`; D2 starts
  the ROM at `rsu_a0`, E reloads EFLAGS from the committed copy one cycle later, `rsu_d`). UBR op 13 is a
  checkpoint (the task switch's commit point).
- **ROM**: 1024 words (NXT 10 bits), 748 used, 104 routines. ucode.py: `jmp='@ROUTINE[+k]'` (shared tails);
  CHK / UBR micro-ops default to B32.
- **Micro-op record** (UW 279): `U_UA` (its ROM address), `U_MC` (restartable), `U_SYS` (a supervisor system
  access: IVT / descriptor / linear micro-ops, or the whole EVP / CALLFP / CALLFMP routine; c3_mem's user check
  is `cpl3 && ~sys`). New class `C_TBL`: the table's own micro-op after a microcode prefix (the I/O check).
- **Protection.** CPL register (MOVCR op 9). PM segment loads (POPSEGP, MOVSRMP, MOVSRRP, LXSP) with selector /
  descriptor checks (CHK 25-27, the accessed bit stored only when clear: `x_nost`). Far JMP / CALL / RET in PM:
  direct, through call gates (inner level with parameter copy), through task gates and TSS descriptors; RETF to
  an outer level. LLDT, LTR, LAR, LSL, VERR, VERW, ARPL, SGDT, SIDT. IOPL / CPL checks on CLI / STI / POPF /
  IRET (WRFL), PUSHF in V86 (`sens_f`, RDFL op 0 only).
- **I/O permission** (`iochk = pe && (vm || cpl > iopl)`): routines IOCI / IOCD (then the table's IN / OUT,
  C_TBL) and IOCINS / IOCREPINS / IOCOUTS / IOCREPOUTS (then the string routines). CHK 31: the map base
  (TSS + 66h), the byte offset (the TR base add is a micro-op), the bits by size.
- **Task switches** (routine TSW; JMP, CALL, INT through a task gate, IRET with NT): the old state to the old
  TSS, busy bits, TR, link, CR3, EIP / EFLAGS / GPRs, LDT, the V86 branch, raw selectors (MOVSR op 2), CR0.TS,
  EFLAGS (WRFL op 7), the UBR13 checkpoint, then the checked segment loads, the error code push for an event,
  and the far jump. 32-bit TSS only.
- **V86**: segment loads as selector * 16, far transfers real-style (now decided in the micro-op tables, not
  after the D2 mux), INT / IRET through the monitor, IOPL-sensitive instructions.
- **Single-step #DB** (`db_tk`: vector 1 after the instruction, DR6.BS, before INTR; not after MOV SS / an INT's
  own routine), **#NM** (ESC with EM or TS, WAIT with MP and TS; ESC is otherwise a NOP), **LOCK #UD** (LOCK on
  anything but a read-modify-write of memory: `d2_lkb`, registered in D1, the table's #UD in D2), **BOUND** (both
  loads before #BR), **#PF delivery** (vector 14, CR2, error code).

### Tests

`tools/core3/reg_par.sh OUT [JOBS]` (new): run_reg.sh's program list (every directed test with its run.sh mode;
seeds 1-5 x real pm32 pm32p sys ring3 task v86 pm16 smc, 3000 instructions) through lsrun.sh in parallel, with
run_reg.sh's output lines plus cycles. 114 programs in about 7 minutes at -j 14 (run_reg.sh: about 30 minutes for
its list serially).

Final RTL (`B=build2 tools/core3/reg_par.sh /tmp/claude-1000/regp 14`): **107 of 114 MATCH**. The others:
- c2_orph_irq: the known divergence (listed as expected in the step-3 task; diverges at instruction 387735, EIP f012f vs f010b).
- c2_x87_cmp, c2_x87_pc0, c2_x87_pc2, c2_x87_pc3, c2_x87_pf, c2_x87_si8: x87 programs. Core 3 has no FPU (ESC is
  a NOP), so these are out of scope.

All 45 generated programs MATCH (including task, v86, ring3, sys, smc). c3n_pgf_code / rd / wr / x are now
lockstep tests (an IDT with a #PF handler) and MATCH.

### Cycles

- c3n_tput: 137727 (unchanged by step 3).
- c3n_tput2: 156505.

### Timing (out-of-context synthesis, xc7a100t-1, 13.333 ns)

`core3-work/ooc/s3e`: WNS +1.619 ns; 20.0k LUTs, 8.7k registers.

| Module | Max levels (step 2) | Max levels (step 3) |
|---|---|---|
| fetch | 10 | 10 |
| dec | 12 | 12 |
| agu | 11 | 11 |
| dmem | 12 | 12 |
| exec | 12 | **13** (15 end points) |
| commit | 11 | 12 |
| regs | 6 | 8 |
| mem | 12 | 12 |

Paths over 12 found and fixed on the way (s3b -> s3e):
- dec, ring bytes -> `d2_ent` (13-14): the decoded entry is `d2_ent0` only; `d2_ent` holds an event's or a taken
  UBR's entry and `d2_us` picks at the ROM address; the restart picks there too (`d2_rsu`). The V86 rewrite of
  segment loads / far jumps moved from after the D2 mux into the u / x tables, and the LOCK check into D1
  (`d2_lkb`).
- commit `w_res` / `w_sd` (16 / 15, from `e_bas` through CHK's descriptor / TSS / I/O adders): those results are
  AND-ORed in after the CHK case with selects registered at M -> E (`k_da`, `k_ts`, `k_io`); the I/O check's
  second add (TR base) is a micro-op.
- `w_spv` / `w_u` -> `e_ef` / `e_bs` (13): `rsu_now` is registered (`rsu_d`) before it reaches E.
- mem `wl_smc` (15): the alias detection tried for SMC was taken out again.

Still over 12 (exec, 13 levels, 15 end points):
- `e_ao` -> `e_ef` (3): the ALU's ZF / PF through the slow-unit flag mux and the last select (undo / restart /
  go) on `e_ef`.
- `slow/r_op`, `r_a`, `r_sz` -> `slow/lo`, `slow/fl` (12): the slow unit's result mux. It was 12 at the end of
  step 2; c3_slow.v is unchanged, so this is placement of a larger design.

### Deviations and known gaps

- Data-segment limit and type checks on ordinary accesses are not built (QEMU does not check them, core 2 neither).
  **This hangs Windows 95 with MDM running** (23 Dec 2026, KNOWN_ISSUES.md): to be built.
- SMC through an alias: bytes already in the prefetch ring were not refetched; FIXED 23 Dec 2026 (`st_smc`, KNOWN_ISSUES.md).
- Task switches: 32-bit TSS only; the fault codes of the new task's segment checks are approximate (#GP / #NP where
  a 486 raises #TS); the CS checks are minimal; the task gate's DPL is not checked.
- No NMI, no debug breakpoints (DR0-3), no #AC (as core 2). x87 not built.
- Single-step inside REP: the trap comes after the whole instruction, not per element.
- CALLFP / EVP are supervisor accesses for the whole routine (the user stack pushes too; the page check is the
  supervisor one there).
- A walk during ENTER with a nesting level restarts the whole instruction (ENTERN is not restartable per micro-op).
- Stale processes: some qemu-system-i386 processes from earlier runs (/tmp/claude-1000/c3w/...) were left running;
  killing them was not allowed in that session.

## Step 4: the front end, branch prediction, timing leftovers (December 2026)

### What was built

- **F stage (c3_mem.v, new c3_icache.v).** The old prefetcher + cpu_icache (one line per 2 cycles) is replaced:
  - a linear fetch pointer `fp`; R: icache BRAM read and BTB read in the same cycle, the next `fp` chosen from
    registers (BTB / return stack / line + 16); C: tag compare, a hit pushes one FIFO entry
    {kind, predicted-taken, target EIP, start offset, byte count, line}. A miss cancels R's read, fills over the bus
    and pushes the bus line. One line a cycle on hits.
  - c3_icache: 4 ways x 256 sets (BRAM, {tag20, line128} a way), PLRU + valid in LUT RAM, write ports
    clear > fill > invalidate > touch; clears all sets after reset / INVD.
  - BTB: 128 sets indexed by `fp[10:4]`, **two ways per set** (two jumps of one 16-byte line), LUT RAM, valid bits in
    flops; entry {tag fp[22:11], end offset, type (Jcc / JMP / CALL / RET), 2-bit counter, linear target}. The
    prediction takes the first predicted-taken way whose end is >= the fetch offset. Per-way limit / count /
    page-crossing checks run beside each other, the way select last (timing).
  - Return stack: 8 entries, circular, pushed by predicted CALLs at F, popped by predicted RETs; no repair after a
    restart.
  - CS limit checked on linear addresses (`f_ll` = CS base + limit, registered): a fetch past it pushes the limit
    marker.
  - Training from W (`bt_*` registered at commit): second BTB read port, then rewrite; taken -> allocate
    (counter 2, the hit way, else an invalid way, else the set's replacement bit) or increment and write the
    target; not taken and the entry is this branch -> decrement.
- **Ring / D1 (c3_fetch.v, c3_decode.v).** Per byte: `mk` (a predicted-taken instruction ends here) and `st` (first
  byte at a predicted target). An 8-entry target queue with two read pointers: D1 loads its EIP from it at an `st`
  byte; D2 takes the predicted target (PTG) when it emits the jump. D2 checks: `mk` on the instruction's last byte ->
  the micro-op carries PT/PTG; `mk` elsewhere, on a prefix or on a microcoded instruction -> a front-end restart
  (`fe_rs`, registered) at the instruction and the BTB is cleared. D1 decodes from a short ring (fewer than 12
  bytes) when the target queue is full or a predicted jump ends inside the ring (no wait for 12 bytes there).
- **E check (c3_exec.v) / W (c3_commit.v).** Near jumps (table: not microcoded, class Jcc / JMP / CALL / RET /
  LOOP) compare the real next EIP with the predicted one (PTG if PT, else NXT); a mismatch is `x_rd` and W's
  registered flush restarts at `x_rdt`. Not-predicted jumps that are taken restart as before.
- **Self-modifying code with predicted fetch (c3_mem.v).** Fetched code can be anywhere now, so the 64-byte blocks
  read since the last restart are kept in a 256-bit hashed filter (`f_seen`, cleared at every restart); a store
  into one restarts after it (`wl_smc`, besides the old 512-byte window). While a store is between E->W and its
  commit, F does not read a block of its hash (`ws_blk`); after the commit the code-page filter (`smc_hold`)
  covers it as before.
- **Store -> load (c3_dmem.v / c3_exec.v).** A load right behind a store to the same address and size (store in M
  while the load is in A2) no longer waits for the store queue: E takes the data from W's store-data register one
  cycle after it arrives (`me_fe` / `e_fws`).
- **Timing leftovers.** exec: `C_ALU`'s flag write registered at M->E (`e_fa`), the slow unit's result / flags
  are `r_al ? a_* : m_*` (ALU result registers separate from MUL/DIV). commit: the I/O-bitmap limit check is one
  carry chain (`io_d` = A + B/8 - limit). dec: `e_hi1` at a target comes from the queue's registered high part.
  mem: `cp_ok`'s page-crossing clear after the code lookup.

### Tests

- New: `tools/lockstep/directed/c3n_bpred.S` (branch throughput, post codes 30-38, 1000 iterations a section):
  MATCH.
- Full regression (`B=build2 tools/core3/reg_par.sh OUTDIR 12`, 115 programs with c3n_bpred) on f07cb38:
  **108 of 115 MATCH**. The 7 others are the known ones: c2_x87_cmp, c2_x87_pc0, c2_x87_pc2, c2_x87_pc3,
  c2_x87_pf, c2_x87_si8 (x87 not built here) and c2_orph_irq (same divergence as at step 3).
- Bugs found by the regression on the way and fixed: deadlock when the target queue filled while D1 waited for 12
  bytes (c9_ind: a RET predicted to itself), D1 stopping after a short take before a wrong-path limit marker
  (c8_ret_real: real mode, a RET predicted to a ROM address past CS's limit), stale code after a store into a
  block fetched through a predicted jump (c9_ind).

### Cycles

c3n_tput (CPI = (section - loop overhead) / 3200; loop overhead per iteration of 100):

| Section | Before (step 3) | Step 4 |
|---|---|---|
| total cycles | 137727 | 92579 |
| loop overhead / iteration | 12.66 | 2.40 |
| loads | 1.13 | 1.13 |
| stores | 1.05 | 1.02 |
| add r,[m] | 1.01 | 1.05 |
| push | 1.04 | 1.06 |
| pop | 1.12 | 1.17 |
| register ALU | 1.01 | 1.00 |
| taken JMP | 11.74 | 1.00 |
| store then load | 2.07 | 1.83 |
| load + store | 1.08 | 1.08 |

c3n_tput2 (cycles per element / instruction, loop overhead included):

| Section | Before | Step 4 |
|---|---|---|
| total cycles | 156505 | 151680 |
| REP MOVSD | 2.60 | 2.56 |
| REP STOSD | 1.12 | 1.09 |
| REP MOVSB | 2.12 | 2.09 |
| LODSD | 1.42 | 1.11 |
| XCHG r,r | 4.38 | 4.08 |
| MUL r32 | 8.41 | 8.08 |
| PUSH [m] / POP [m] | 3.46 | 3.11 |
| REPNE SCASD | 2.54 | 2.51 |

c3n_bpred (cycles per iteration; before = commit 15ac2d3, no prediction):

| Section | Instructions / iteration | Before | Step 4 |
|---|---|---|---|
| 30 dec / jnz | 2 | 12.1 | 2.0 |
| 31 forward JMP in a loop | 5 | 25.0 | 5.1 |
| 32 CALL / RET | 5 | 36.2 | 6.2 |
| 33 nested CALL / RET | 9 | 61.1 | 10.2 |
| 34 indirect JMP reg | 4 | 24.1 | 4.1 |
| 35 alternating Jcc | 4.5 | 20.0 | 8.4 |
| 36 never-taken Jcc | 5 | 15.0 | 5.0 |
| 37 JMP chain over 32-byte lines | 5 | 45.1 | 5.2 |
| 38 8 ALU ops + loop | 10 | 20.0 | 10.1 |

A correctly predicted taken branch costs one cycle (its own issue slot, no bubble); loop back edges, CALL / RET
pairs (return stack) and a steady indirect JMP are predicted. Section 35 alternates (2-bit counters, no history):
every other iteration mispredicts, about 8 cycles a mispredict.

### Timing (out-of-context synthesis, xc7a100t-1, 13.333 ns)

`core3-work/ooc/s4d`: WNS +1.619 ns; 22.7k LUTs, 9.7k registers, 23 BRAM tiles.

| Module | Max levels (step 3) | Max levels (step 4) |
|---|---|---|
| fetch | 10 | 11 |
| dec | 12 | 12 |
| agu | 11 | 11 |
| dmem | 12 | 12 |
| exec | 13 (15 end points) | 12 |
| commit | 12 | 12 |
| regs | 8 | 8 |
| mem | 12 | 12 |

Paths over 12 found and fixed on the way (s4a -> s4d): exec `e_ao -> e_ef` and `slow/r_* -> slow/lo, fl`
(see above); dec ring `st` -> `e_hi1` (13); mem `fp` -> `cp_*` (13, 76 end points), BTB read -> `c_n` / `cp_ok`
(13, after the second BTB way); commit `w_res` -> `w_exc` (13, the I/O-bitmap add + compare). The commit path
`w_res -> w_res[0]` (through the CHK result mux) came out at 13 in s4c and 12 in s4d with the same RTL: it is
on the edge.

### Deviations and known gaps

- **Predecode at icache fill (spec section 4, P/D1) not built.** The D1 length decoder meets 12 levels (dec max 12)
  and was kept; a prefix byte still costs a D1 cycle.
- **D2 early redirect for unpredicted unconditional direct JMP / CALL not built.** A first-seen (or BTB-evicted)
  JMP / CALL is a full restart from W (about 8 cycles), then predicted.
- Two branches per 16-byte line at most; a third one in the same line thrashes the ways. No global history (an
  alternating branch mispredicts every other time). The return stack is not repaired after a mispredict.
- The BTB is cleared on every D2 mismatch (`fe_rs`): simple and safe after SMC / stale entries, but it loses all
  training; a per-entry invalidate would be better.
- Store -> load forwarding covers only the adjacent case (same address and size, store one stage ahead); other
  store -> load pairs still wait for the store queue (store-then-load 1.83 CPI, target about 1).
- Not done from the common-operation list: REP MOVSD (2.56 / element, target about 1), the microcode entry
  bubble, XCHG r,r (4.08), MUL r32 (8.08), PUSH / POP [m] (3.11), LEA used as an address. These need microcode
  / slow-unit work outside the front end.
- The SMC block filter is hashed (64-byte blocks to 256 bits): a store to data whose block hashes onto a fetched
  code block costs an unneeded restart (correct, slower).
- The x87 (step 5) is in another worktree; the 6 x87 tests and c2_orph_irq fail as before.

## Step 5 (x87)

The x87 FPU (hw/rtl/fpu/fpu.v, core 2's, unchanged but for one new output) runs in its own clock domain behind
an asynchronous interface, hw/rtl/cpu/core3/c3_fpu.v. Built in the worktree core3-step5 (branch `step5`) on top of
step 3; the lead merges.

### Interface and clock crossing

cpu_core3 has a new port `clk_fpu`; pc_soc.v ties it to the system clock for CORE3 (58.8 MHz today; the CPU moves
to 75 MHz in step 6). The two clocks are treated as unrelated: nothing crosses except through the structures below
(OOC: `set_clock_groups -asynchronous`).

- **CF** (command FIFO, CPU -> FPU), 32 x 128 bits, LUT RAM written in `clk`, read in `clk_fpu`. Entry: [0] START,
  [1] ABORT, [2] data valid, [3] op16, [4] protected mode, [15:5] opcode, [47:16] FIP (CS base + EIP), [63:48] CS,
  [95:64] operand offset, [127:96] data (a load piece). W writes it in program order. The pointer that crosses
  (Gray, two flip-flops) is the *commit* pointer: an instruction's entries become visible only when its last
  micro-op commits, so a fault or a restart (a load piece's page walk) rewinds the write pointer and the FPU never
  sees a partial instruction.
- **RF** (result FIFO, FPU -> CPU), 32 x 34 bits: PIECE (a store piece), SKIP (a store the FPU suppressed: write
  nothing), AX (FNSTSW AX), MARK (an ABORT was done). Pointers cross as Gray through two flip-flops.
- **Store-class instructions** (FST/FSTP/FIST/FISTP/FBSTP, FNSTCW, FNSTSW m, FNSTENV, FNSAVE) and FNSTSW AX need
  the FPU's answer at W: the first micro-op commits the START at once, then each piece's micro-op waits at W for
  its RF entry (W's store data, `w_sdok` keeps the store queue from forwarding it before it arrives). If a store
  piece then faults (#PF / #GP), W sends ABORT: fpu.v's abort restores its state at the instruction's start; the CPU
  drops the RF entries up to MARK. The restarted instruction is sent again from the start.
- **Snapshot** (FPU -> CPU): {instructions done (6 bits), ES, all six exceptions masked} in a register with a
  req / ack toggle handshake (two flip-flops each way). "Done" is updated only when the FPU side has been quiet for
  two cycles. The CPU counts instructions it committed into CF (`sent`); `caught` = snapshot count == sent.
- **#MF / FWAIT**: a waiting (non-control) ESC instruction or FWAIT needs to wait only if an unmasked error could be
  pending: `safe` = no "wild" instruction (FLDCW, FLDENV, FRSTOR, ABORT) sent since the FPU caught up, and the
  last snapshot has ES = 0 and all exceptions masked. If not safe it holds at W until `caught`; then with
  CR0.NE = 1 and ES it raises #MF (vector 16, no error code, return address = the instruction). With NE = 0 the
  FPU's ES goes to IRQ 13 (`fpu_irq13`, synchronized) as on core 2. FNINIT / FNCLEX / FNSTENV etc. are control
  instructions (never wait). #NM for EM / TS / (MP and TS on WAIT) is step 3's, unchanged.
- **FPU side** (`c3_fpx`): a head register on CF, `fpu_decode` on it, a small sequencer: START (with the first
  dword of a one-dword load in the same cycle), load pieces streamed one a cycle, store pieces one every other
  cycle (fpu.v's next piece shows the cycle after the acknowledge), AX, ABORT -> MARK. RF writes are decided and
  written in the same cycle.
- **CPU side, W's hold** (`fp_hold`): one register (`hr`, the hold function evaluated on the next cycle's state
  for the micro-op E hands over, or W's own if it stays) ANDed with W's valid bit, so it adds no logic levels to
  the pipeline's hold chain. The "may go" / "#MF" verdicts behind it are registered too (`go_r` / `mf_r`).

Decode: an ESC instruction becomes one C_FPU micro-op per memory piece (e.g. FLD m64: 2, FSAVE 32-bit PM: 27;
register forms: 1). D1 runs `fpu_decode` to know the piece count (`fx_rem`), D2 emits the pieces with their
displacement (piece 0's displacement + a 7-bit running offset; 16-bit addressing wraps at 64K) and size (word / dword
from fpu_decode's word mask). Only the piece micro-ops touch memory; the register stage does nothing for them.
FNSTSW AX writes AX at W through `w_res`. The IMM layout of C_FPU is documented in c3_defs.vh.

### Instructions and formats

Everything fpu.v implements (the same set core 2 runs): all D8-DF register and memory forms; memory operands m16int,
m32int, m64int, m32real, m64real, m80real, m80bcd; FLDCW / FNSTCW, FNSTSW m16 / AX, FLDENV / FNSTENV and FRSTOR /
FNSAVE in all four layouts (16 / 32-bit operand size x real / protected mode; V86 as real), FNINIT, FNCLEX,
FWAIT / WAIT, FINCSTP / FDECSTP / FFREE, transcendentals as fpu.v has them. FIP / FCS / opcode are kept as core 2
does (FIP linear in real mode; the data pointer offset; FDS = 0).

### Tests (final RTL unless noted)

| Test | Result |
|---|---|
| lockstep regression `B=build6 tools/core3/reg_par.sh` (115 programs: step 3's 108 + 6 x87 + c3n_fpt) | 114 of 115 MATCH; the one divergence is c2_orph_irq, step 3's known divergence, at the same instruction (387735, EIP f012f vs f010b) |
| the 6 x87 programs (c2_x87_cmp, pc0, pc2, pc3, pf real, si8) | all MATCH; also all MATCH with an unrelated FPU clock in simulation (`C3_FPCLK=12.75`: FPU 39.2 / CPU 50 MHz, the step 6 ratio, final RTL; earlier also at `C3_FPCLK=13.1`); fpu_cpu_rom --paging also PASS at 12.75 |
| sim/fpu/regress.sh (DEFINES=CORE3) steps 1-3 (fpu.v alone) | all PASS (transcendental INFO lines as before) |
| step 4, fpu_cpu ROM | PASS (one #MF, #NM handlers) |
| step 4, fpu_cpu_rom.py --paging (40 programs, 609 instructions) | PASS, 0 failures (143 ABORTs, 1045 dropped RF entries, 6 skipped stores) |
| step 4, fpu_cpu_rom.py --switch | PASS, 0 failures |
| tools/lockstep/run_x87irq.sh 256 1 (IRQs landing on x87 code, lazy TS / #NM switching, FNSAVE / FRSTOR, FNSTENV / FLDENV, demand paging) | PASS: 23 passes, 4235 IRQs, 3989 #NM, 295 #PF landing on 64 of the 65 loop instructions, 0 mismatches |

Note: the regress.sh run itself reported fpu_cpu and --switch FAIL on an intermediate RTL (a deadlock in the first
version of the registered "go" verdict: a waiting instruction right after FLDCW never went). Fixed (`go_s`, the
"W stays" case); the three step-4 runs above were redone on the final RTL by hand (same ROMs / generators).

### FP cycle costs (tools/lockstep/directed/c3n_fpt.S)

Ten timed loops of 100 iterations (post codes 0x10-0x1b); cycles per instruction (or per group) after the loop
overhead (12.2 cycles an iteration on core 3, 3.4 on core 2). "Same clock": FPU clock = CPU clock (pc_soc as tied
today). "75 / 58.8": `C3_FPCLK` gives the FPU 17 ns against the CPU's 13.33 ns (the step 6 ratio). Core 2 for
reference (its FPU in the CPU clock).

| Loop body | core 3, same clock | core 3, 75 / 58.8 | core 2 |
|---|---|---|---|
| FADD st, st(1), dependent chain (= FADD latency) | 4.15 | 5.50 | 4.80 |
| FMUL st, st(1), dependent chain (= FMUL latency) | 6.19 | 8.10 | 6.74 |
| FADD st(i), st alternating st(1) / st(2) (throughput) | 1.83 | 2.55 | 2.38 |
| FADD m64 | 4.20 | 5.56 | 8.11 |
| FLD m64, FSTP m64 pairs (per pair) | 20.1 | 23.0 | 18.4 |
| 4 x FLD m64 then 4 x FSTP m64 (per instruction: FLD / FSTP m64 throughput) | 9.6 | 11.0 | 9.1 |
| FADD + 3 integer ADDs (per group) | 4.15 | 4.15 | 4.87 |
| 12 integer ADDs (per instruction, reference) | 1.01 | 1.02 | 0.92 |
| FADD + FNSTSW AX (per pair) | 21.0 | 24.2 | 14.8 |
| FLD m64, FSTP m64, MOV r32 from the stored address, ADD (per group) | 22.9 | 25.5 | 22.8 |

Overlap works: three integer instructions after each FADD of a dependent chain cost nothing (4.15 per group, the
same as FADD alone). Anything that needs an answer from the FPU at W (FST/FSTP, FNSTSW, FIST) costs a round trip
through both crossings: about 18-20 CPU cycles at the same clock (START committed, the FPU's result, the RF entry
back through two flip-flops), so FSTP m64 is the slow case (it waits at W, and the integer pipeline behind it waits
with it).

### OOC timing (core3-work/ooc/s5f; tools/ooc_core3_s5.tcl: clk 13.333 ns, clk_fpu 17.0 ns, asynchronous groups)

| Group | max levels | end points > 12 | worst slack (ns) |
|---|---|---|---|
| fetch | 11 | 0 | 4.226 |
| dec | 11 | 0 | 2.843 |
| agu | 12 | 0 | 4.125 |
| dmem | 12 | 0 | 4.257 |
| exec | **13** | 15 (step 3's `e_ao` -> `e_ef` and c3_slow, unchanged) | 2.113 |
| commit (without c3_fpu) | 12 | 0 | 2.697 |
| fpif (c3_fpu, CPU side) | 10 | 0 | 4.878 |
| regs | 7 | 0 | 6.912 |
| mem | 12 | 0 | 1.619 |
| **FPU domain** (c3_fpx + fpu.v, 17 ns) | 39 (fpu.v's adders) | 1279 of 2000 | **1.963** (met) |

CPU clock worst slack 1.619 ns (mem, as step 3); FPU clock worst slack 1.963 ns at 17 ns (fpu.v `top` ->
`pend_d` / `tg_d`), i.e. the FPU domain closes at about 66 MHz OOC. Size: cpu_core3 36388 LUTs, 13344 flip-flops;
c3_fpu 17272 LUTs (fpu.v ~15.8k of it, as core 2's), 4519 flip-flops, 16 DSP, 1 + 1 BRAM. The fpif group's 10
levels include the CF write and the Gray pointers; nothing in the CPU groups starts in c3_fpu at more than 12.

Paths over 12 levels found and fixed during the step (s5 -> s5e):
- W's FPU hold (`snt` / `wildp` -> `fp_hold` -> own_w -> the hold chain; 14 levels into agu / exec / dmem / mem):
  now one register (`hr`), see above.
- dec `fdisp` (14, from the operand-size / D-bit decode through fpu_decode's word mask and a 32-bit add): piece
  displacements are piece 0's displacement plus a 7-bit running offset; the 16-bit wrap select is a register.

### Changes outside the FPU interface (for the merge)

New files: hw/rtl/cpu/core3/c3_fpu.v (`c3_fpu` CPU side, `c3_fpx` FPU side), tools/lockstep/directed/c3n_fpt.S,
core3-work/tools/ooc_core3_s5.tcl (outside the repository: the step 3 script plus the FPU sources, the second clock
and the groups fpif / fpu).

- hw/rtl/fpu/fpu.v: new output `control` (= cw). Core 2 leaves it unconnected.
- hw/rtl/cpu/core3/c3_defs.vh: `C_FPU 6'd39` and its IMM layout (block marked step 5).
- hw/rtl/cpu/core3/c3_decode.v (blocks marked step 5): D1 `fpu_decode fdec1` + `f1_multi`; `fx_rem` / `fx_more`;
  `d2_end` uses `~fx_more` for non-microcoded instructions (`d2_mc ? f_last : ~fx_more`); D2 `fpu_decode fdec2`,
  `fk`, `fbase` / `fxo` / `fz`, `fx_disp`, `fx_wild`; the WAIT table arm (C_FPU, IMM bit 17 instead of C_NOP) and
  the D8-DF arm (C_FPU micro-op per piece, memop, DISP, LAST, FNSTSW AX writes AX) replacing step 3's no-op.
- hw/rtl/cpu/core3/c3_commit.v: ports `clk_fpu`, `fpu_irq13`, `w_sdok`; `fp_mf` in `w_flt` (vector 16, no error
  code, fault return address: `ev_err` / `ev_herr` / `ev_ret`); `fp_hold` in `own_w`; `~fp_axp` in `s_w`'s result
  valid bit; `w_res` / `w_sd` / `w_nost` loaded from the RF (`fp_ld`); the `c3_fpu` instance.
- hw/rtl/cpu/core3/c3_dmem.v: `c3_sqchk` input `wok` (`wex` needs it), `c3_dmem` input `w_sdok` to both checks.
- hw/rtl/cpu/core3/cpu_core3.v: port `clk_fpu`; `C3_FPCLK` simulation option (with a `timescale` under it); wires
  `w_sdok`, `fpu_irq13` (the old `assign fpu_irq13 = 1'b0` is gone).
- hw/rtl/top/pc_soc.v: `.clk_fpu(clk)` under `ifdef CORE3`.
- hw/rtl/pc_soc.f: c3_fpu.v added.
- fetch, branch, exec / ALU: no changes.

### Known gaps

- An unsafe state (an unmasked exception possible, or after FLDCW / FLDENV / FRSTOR until the FPU catches up) makes
  every waiting ESC instruction and FWAIT wait for the FPU to catch up: a full round trip each. Code that runs
  with unmasked exceptions is slow (correct, not fast). FWAIT waits in that state even with NE = 0.
- (first round; changed in the second round below) FST / FIST / FNSTSW to memory and FNSTSW AX stall W for a round trip.
- A fault on a multi-piece load (a page walk on piece k) restarts the whole instruction (its entries were never
  committed, so the FPU is not affected).
- FDS is 0 and FIP is linear in real mode, as core 2. CR0.NE = 0 has IRQ 13 but no IGNNE# / freeze behaviour.
- The FPU domain in hardware runs at the system clock today (same frequency, unrelated phase is assumed); the
  FPU-domain OOC worst slack is reported separately above (fpu.v itself has paths of up to 39 levels: it was built
  for 17 ns, not for 12 levels).

### Second round: the common x87 operations (pending store data, FNSTSW AX from the snapshot)

Goal (lead): x87 code such as MP3 synthesis filters (FLD m32/m64, FMUL m32, FADDP, FSTP m64, FXCH, FCOM + FNSTSW AX
+ SAHF + Jcc) should cost the CPU as little as the FPU allows; stores should not hold W for a round trip.

What changed:
- **Store pieces commit without their data.** An x87 store piece (FST/FSTP/FIST/FBSTP, FNSTCW, FNSTSW m16,
  FNSTENV, FNSAVE) now commits at W at once and goes into the store queue as a *pending* entry. c3_fpu fills the
  oldest pending entry from the RF (in order: RF pieces and pending entries are both in program order); a SKIP
  (the FPU suppressed the store) makes the entry *dead*: its overlap masks are cleared and it is popped without a
  memory write. The queue does not drain past a pending head; a load that overlaps a pending entry is a conflict
  (`qok` in c3_sqchk: no forwarding from it) and waits as for any unforwardable store. W keeps the control rule: it
  only holds for a full queue (as before), never for store data. After an ABORT the CPU first fills the pieces
  that did commit, then drops the rest of the RF up to MARK.
- **FNSTSW AX is not sent to the FPU.** The snapshot now carries the whole status word ({done, status word, all
  masked}); it is sent only when the FPU has been quiet for a cycle (so it is never an intermediate state that would
  delay the next one). FNSTSW AX waits at W until the FPU has caught up (snapshot count == instructions sent) and
  takes the snapshot's status word. The cycle a snapshot arrives its data (stable in the handshake register) is
  used at once for "caught" / #MF / go.
- Fix found by regress.sh step 4 (fpu_cpu hung after FNSTCW): a store-class START now goes out in the same cycle
  as its first piece commits; `snt` / `open` must not stay set when that piece is also the last.

Before / after (c3n_fpt, CPU cycles per instruction after loop overhead; "before" = 85fe73e, the first round):

| Loop body | same clock, before | same clock, after | 75 / 58.8, before | 75 / 58.8, after |
|---|---|---|---|---|
| FADD st, st(1) dependent (latency) | 4.15 | 4.16 | 5.49 | 5.51 |
| FMUL st, st(1) dependent (latency) | 6.19 | 6.20 | 8.11 | 8.12 |
| FADD independent (throughput) | 1.83 | 1.85 | 2.55 | 2.56 |
| FADD + 3 integer ADDs (per instruction) | 1.04 | 1.05 | 1.04 | 1.05 |
| FLD m64 + FSTP st(0) (per instruction) | 2.71 | 2.72 | 3.65 | 3.67 |
| FLD m32 + FSTP st(0) (per instruction) | 1.74 | 1.75 | 2.42 | 2.43 |
| FADD m64 (dependent on st) | 4.20 | 4.21 | 5.56 | 5.57 |
| FMUL m32 (dependent on st) | 6.14 | 6.15 | 8.04 | 8.05 |
| filter: FLD m32, FMUL m32, FADDP st(1) (per instruction) | 2.87 | 2.88 | 3.87 | 3.88 |
| FXCH st(1) | 1.27 | 1.28 | 1.83 | 1.84 |
| FLD m64 + FSTP m64 (per instruction) | **10.08** | **4.92** | **11.50** | **6.35** |
| 4 x FLD m64, 4 x FSTP m64 (per instruction) | **9.62** | **5.34** | **10.97** | **6.52** |
| FLD m64, FMUL m64, FSTP m64 (per instruction) | **10.37** | **6.89** | **12.34** | **8.98** |
| FST m64 + 3 integer ADDs (per instruction) | **5.99** | **2.52** | **6.77** | **3.41** |
| FLD m64, FSTP m64, MOV from it, ADD (per instruction) | 5.72 | 5.74 | 6.38 | 6.25 |
| FADD + FNSTSW AX (per instruction) | 10.49 | **10.00** | 12.09 | **11.42** |
| FCOM, FNSTSW AX, SAHF, JA (per instruction) | 8.35 | **7.87** | 8.99 | **8.30** |

Reading it:
- FLD m32 / m64, FADD / FMUL m32 / m64, FXCH, FADDP never make the CPU wait (the CF FIFO takes them; integer work
  beside them costs nothing - "FADD + 3 ADDs" is the FADD chain's own latency). Their numbers above are the
  FPU's throughput / latency for these loops, not CPU stalls.
- FSTP m64 no longer holds W: a load / store loop now runs at the FPU's pace. What limits "FST m64 + 3 ADDs" is the
  store queue's depth: 4 entries = two FST m64 in flight while each waits a round trip (CF crossing, the FPU,
  RF crossing) for its data. A load of the stored data (row "MOV from it") still waits for the data - that is
  latency, unchanged.
- FNSTSW AX: about 20 cycles after the FADD's START at the same clock: CF crossing and FPU start 5, FADD 7, the
  quiet check 2, the snapshot crossing 3, W 3. The rest of the old cost (the START through CF, the FPU's AX, the RF
  crossing) is gone; what remains is mostly the FPU instruction's own latency and one crossing each way.

Tests on this RTL: lockstep regression 114 of 115 MATCH (c2_orph_irq as before); sim/fpu/regress.sh run through the
script with DEFINES=CORE3: all PASS including step 4 (fpu_cpu, --paging 40, --switch 40); run_x87irq.sh 256 1
PASS; c3n_fpt MATCH at both clock ratios.

OOC (core3-work/ooc/s5h): levels unchanged from s5f except where noted - fetch 11, dec 11, agu 12, dmem 12 (1423 registers, was 1375),
exec 13 (the same 15 step-3 end points), commit 12, fpif 10 (worst slack 4.738), regs 7, mem 12; CPU worst slack
1.619 ns (mem), FPU domain worst slack 1.963 ns at 17 ns (met).

Changes outside the FPU interface (in addition to the list above):
- c3_dmem.v (block marked step 5): `q_pnd` / `q_dead` per entry, `q_fi` (oldest pending), the fill write into
  `q_dat` (and `q_sc` cleared for a dead entry), `q_dpop` (a dead head popped without a write), `sel_d` excludes a
  pending / dead head; ports `sq_fill`, `sq_fskip`, `sq_fdat`, `sq_pend`; c3_sqchk input `qok` (no forwarding from
  a pending entry).
- c3_commit.v: ports `sq_fill`, `sq_fskip`, `sq_fdat` (out), `sq_pend` (in), passed to c3_fpu; the `fp_ld` arm
  only loads `w_res` (FNSTSW AX) now.
- cpu_core3.v: the four wires between c3_commit and c3_dmem.

Known gaps after this round: the store queue (4 entries) bounds back-to-back FST m64 to two per round trip; FNSTSW
AX waits until every earlier FP instruction is done and the FPU has been quiet a cycle; the FPU side
starts a CF head one cycle after it is read (a bypass would save a cycle per round trip).

## Step 6 (integration): the CPU in its own 75 MHz clock domain (December 2026)

Branch `step6` (from newcore 2946924, step 5 merged at 401704f). The CPU (core 3 with its caches, TLB, store queue
and the CPU side of the FPU interface) runs on `clk_cpu` = 75 MHz; the x87 FPU on `clk_fpu` = 66.667 MHz; the system
(bus, DDR3 bridge, VGA, peripherals) stays on `clk_sys` = 58.824 MHz (SYS59).

### Clocking (hw/rtl/top/arty_pc_top.v)

- A new PLL (`pll_c`, PLLE2_BASE) on the board clock (`clk100_v`, the BUFG'd 100 MHz LiteDRAM and `mmcm_v` also
  use), VCO 1200 MHz: CLKOUT0 / 16 = **75.000 MHz** `clk_cpu`, CLKOUT1 / 18 = **66.667 MHz** `clk_fpu`.
  Defines `CPU_DIV` / `FPU_DIV` change the dividers (e.g. `FPU_DIV=20` 60 MHz, `=17` 70.6 MHz). Only with `CORE3`;
  without it both are `clk_sys`. Its LOCKED joins the board reset (`rst_req_n`, `rst_cause` bit 0).
- The main MMCM (VCO 1000 MHz, clk_sys / 17) is unchanged: its CLKOUT0 is free but integer / 0.125-step dividers
  give no 75.000 (13.375 = 74.77 MHz), and a different VCO would move clk_sys, 25 MHz Ethernet, 12 MHz USB and the
  40 MHz SVGA clock.
- pc_soc.v has two new input ports, `clk_cpu` and `clk_fpu` (core 2 builds leave them unused).

### The crossing (hw/rtl/cpu/core3/c3_cross.v, new)

c3_cross sits between cpu_core3's three external interfaces and pc_soc's (the same signals core 2 drives), so
nothing inside the core changed for it:

- **One ordered command channel** (async_fifo, 8 x 110 bits LUT RAM, CPU -> system): memory read { address, burst
  1-4 }, memory write { address, 1-2 beats with byte enables and data }, I/O read, I/O write, interrupt acknowledge.
  Everything the CPU does reaches the system in program order: a posted memory write is on the system bus before
  a later I/O access (the core starts I/O when its write buffer is empty; a write leaves it when the FIFO takes it).
- **Response channel** (async_fifo, 16 x 34 bits, system -> CPU): read beats, I/O read data, I/O write done,
  interrupt state. The CPU side pops one entry a cycle into registers (readdatavalid etc. are registered).
- Memory writes are **posted** (2 beats collected on the CPU side first); reads are taken at once, the system side
  issues a read only when the response FIFO has room for its beats; **I/O writes are not posted** (waitrequest
  until the device took it); I/O reads are taken at once and answered from the response FIFO. The system side runs
  one transaction at a time (as the core's bus master does) and drives io_* exactly as cpu_io did.
- **Interrupts.** pic_pair acknowledges the vector it showed the cycle before `interrupt_done`; across a crossing
  the CPU decides several system cycles later, so the PIC gets a new input `interrupt_hold` (pic8259.v): while a
  request is offered to the CPU its vector (and the cascade / spurious state it came from) is held. The system side
  sends { do, vector } as a response entry; the CPU side drops its request at once on the core's acknowledge, sends
  the acknowledge through the command FIFO, ignores interrupt entries until the echo; the system side pulses
  irq_done, lets the PIC settle 8 cycles, sends the new state with the echo. An I/O access to the PIC (20h / A0h)
  releases the hold for 8 cycles after it and sends the new state before the access completes, so an OUT that masks
  an IRQ or sends ICW1 has updated the CPU's view before the next instruction boundary. Consequence: while a
  request is offered (e.g. IF = 0 for a while) a higher-priority IRQ waits behind it, and a request whose line went
  away is still delivered with its vector (core 2 would get the spurious IR7).
- **Reset:** the system's CPU reset (`cpu_rst_n`, clk_sys) resets the system side; a 3-flop synchronizer
  (asynchronous assert, synchronous release on clk_cpu) resets the CPU side and the core. Both FIFO sides are in
  reset together; the CPU side leaves it last.
- Other CPU outputs into clk_sys: `shutdown` (triple fault -> board reset), `fpu_irq13`, `dbg_if` through 2-flop
  synchronizers; the diagnostics (`dbg_linear_ip`, regs, CS, SS base, CR3, PG, user) sampled on clk_sys
  (quasi-static, may be torn - debug monitor / snapshot only). `dbg_extra` (zero in core 3) is wired directly.
- **DMA coherence:** (changed 26 Dec 2026: DMA writes now invalidate the dcache set and the icache line, KNOWN_ISSUES.md.) Then: as core 2 - none. The dcache is write-through and not snooped; DMA writes into cached lines
  stay stale until replaced (docs/CPU_DIFFERENCES.md P3). The crossing changes nothing there (ISA DMA, the blitter
  and the CPU still meet at avm_dma_arb in clk_sys).
- Size (C3n1 post-route): c3_cross 665 LUTs (98 as LUT RAM), 424 flip-flops.

Constraints (hw/scripts/build_pc.tcl, CORE3 in DEFINES): `set_max_delay -datapath_only 10.0` both ways between
clk_cpu and clk_sys, and between clk_fpu and clk_cpu / clk_sys (gray pointers skew-bounded, the LUT-RAM words
written well before their pointer is seen - the same scheme as clk_sys <-> ui_clk); `set_clock_groups -asynchronous`
of clk_cpu and of clk_fpu against the video, USB and DDR clocks. `report_cdc` (C3n1): every clk_cpu <-> clk_sys path
is "Safely Timed" (max delay datapath only); the Critical items listed there are the FIFOs' LUT-RAM read paths
(CDC-1 / CDC-15 / CDC-26, the async_fifo pattern ddr3_bridge also uses), the PIC state register loads from the
response FIFO, and the sampled diagnostics - no unconstrained crossing.

### Simulation

The testbench (sim/pc_soc/tb_pc_soc.v) gives core 3 its own clocks at the board's ratios: clk_sys stays 50 MHz
(20 ns), `clk_cpu` 15.686 ns (75 / 58.824 of it), `clk_fpu` 17.647 ns (66.667 / 58.824), phases drifting against
each other. That is the default with CORE3; `TB_CPU_SAME` runs all three on clk_sys (the crossings still in). The
retire trace (+rtrace) and +itrace sample on clk_cpu. sim/pic_race ties the PIC's new hold input to 0.

- **Lockstep regression** (`B=build2 tools/core3/reg_par.sh OUTDIR 7`), real clock ratio:
  before the step 5 merge 108 of 115 MATCH (the 6 x87 tests and c2_orph_irq, as step 4);
  after the merge (step6 e127d47) **115 of 116 MATCH** - only c2_orph_irq (the known divergence, same instruction
  387735 as before). The merge needed one fix: step 4's store-to-load forward from W's store data (`a2_fe`) took
  an x87 store piece whose data is still pending (step 5's `w_sdok` did not cover it): FNSTSW / FST m followed by a
  load of the address read stale data (c2_x87_si8, c2_x87_cmp). c3_dmem.v: `a2_fe` excludes `C_FPU` stores.
- **FPU regression** (`DEFINES=CORE3 sim/fpu/regress.sh`): every step PASS (fpu_arith / fpu_fpipe vectors, fpu.v
  programs incl. overlap / core 2 timing / store rounding edges, fpu_cpu, generated CPU programs --paging and
  --switch, 40 each); transcendentals INFO 2 of 2000 and 200 of 1722 edge cases outside 2 ulp (fpu.v alone, not
  affected by core 3).
- **BIOS boot** (`make bios DISK=test` equivalent: our BIOS + VGA BIOS, boot_config with `--quick-boot` - without
  it the logo holds 5 s = 250 M cycles - and the boot-sector disk test on the SD card model; it exits PASS by
  itself), same image for both cores:

  | core | result | cycles (clk_sys) | console |
  |---|---|---|---|
  | core 2 | PASS | 27,832,898 | reference |
  | core 3 + crossing, no FPU (before the merge) | PASS | 27,881,876 | same text except "CPU 486, no x87" |
  | core 3 + crossing + FPU (e127d47) | PASS | 27,875,182 | same text as core 2 (373 chars) |

  The run time is dominated by the 0.5 s logo wait (9 timer ticks). POST, the 8042 / keyboard / mouse init, the
  memory count (130688 KB), the hard disk (LBA), INT 13h reads / writes and the boot from the disk all pass. Core 3's
  idle checker prints "no instruction retired for 20000 cycles" three times (W at a long string / I/O instruction);
  the run continues normally. No DOS image is available to the simulation here (no FreeDOS image on the machine;
  the Windows images are too large for the SD model): not run.
- Cost of the crossing in cycles (pre-merge, clk_sys cycles at 50 MHz including ~56k cycles of boot loader):
  baseline newcore (no crossing, CPU at 50 MHz) / step 6 with TB_CPU_SAME (crossing, CPU at 50 MHz) / step 6 at the
  real ratio:

  | test | newcore | crossing, same clock | crossing, CPU 75:58.8 |
  |---|---|---|---|
  | c3n_tput | 92,579 | 99,453 | 94,008 |
  | c3n_tput2 | 151,680 | 158,260 | 143,211 |
  | c3n_mem | 57,378 | 57,757 | 57,600 |
  | c3n_pg1 | 111,720 | 113,036 | 101,499 |
  | c2_mdmiss | 960,989 | 979,277 | 790,600 |

  At one clock the crossing costs 2-19 % (fills and uncached reads wait ~3 cycles each way for the gray pointers);
  with the CPU at its real clock the memory-bound runs are 10-20 % faster in time.

### Builds (BUILD=release DEFINES="SYS59 CORE3", fpga/build/ck_C3n*)

| build | contents | clk_cpu 75 MHz WNS / WHS | clk_fpu 66.667 MHz | clk_sys 58.824 MHz | slices | LUTs | BRAM | result |
|---|---|---|---|---|---|---|---|---|
| C3n1 | step 6, no FPU (15866d9 = 80a8ce1) | +0.347 / +0.046 | - | +0.620 / +0.028 | 13,034 (82.2 %) | 39,414 (62.2 %) | 116.5 | met, bitstream |
| C3n2 | step 6 + step 5 x87 (e127d47) | +0.273 / +0.015 | **+0.003** / +0.038 | +0.385 / +0.033 | 15,577 (**98.3 %**) | 54,385 (85.8 %) | 118 | met, bitstream |

Inter-clock (datapath-only 10 ns), C3n2: cpu -> sys +2.500, sys -> cpu +2.533, fpu -> cpu +3.097, cpu -> fpu
+4.767; ui (main_clkout1) <-> sys +1.528 / +1.736. Each build took ~25-30 min.

Worst paths (C3n2, post-route):
- clk_cpu: `cpu/mem/e_n_reg[0]` -> `cpu/mem/e_res_reg[61]` (the slow engine's result assembly), 12 levels, +0.273.
  C3n1's was `cpu/fetch/ring[25].rb` -> `cpu/dec/e_lo` (D1, 14 levels after opt / phys_opt replication), +0.347.
- clk_fpu: `fpu_inst/core/r_reg[66]` -> `fpu_inst/pb_reg[1][2]` (fpu_arith result into the FPU's register
  write), 20 levels, +0.003: 66.667 MHz meets, with nothing to spare; 58.8 MHz (`FPU_DIV=20` gives 60) is the
  fallback if a later build misses.
- clk_sys: C3n2 `sb/mx_reg` -> `sb/div1024_return0__0` (SB16 mixer DSP), +0.385; C3n1 `periph/dma_inst/b_address`
  -> `dbgmon/c_rr` (18 levels), +0.620.

Utilisation by block (C3n2): cpu_core3 36,785 LUTs / 14,304 FFs / 20 BRAM (C3n1 without the FPU: 21,722 /
9,595), c3_cross 664 LUTs / 424 FFs. The board is at 98.3 % of slices with the FPU - the same fill as core 2's
builds; it placed and routed without the agreed area cuts. If a later change does not fit: `NO_NE2000` exists as a
define; the debug monitor (debug_monitor.v, the UART POST / heartbeat locator) has no define to drop it (DEBUG_SNAP
and DEBUG_TRACE are already off in release) - one would have to be added. Note: in C3n2 the FPU_ARITH_AREA strategy
did not reach core 3's fpu_arith (the path given was wrong; fixed afterwards in build_pc.tcl to
`soc/cpu/commit/fpu/fpx/fpu_inst/core`) - the next build will be a little smaller and its FPU domain may get slower.

**Bitstreams:** fpga/build/ck_C3n2/arty_pc.bit (core 3 + x87, the current one), fpga/build/ck_C3n1/arty_pc.bit
(no FPU). Not programmed / not flashed. rom.hex / cfg.hex in those directories are ck_C3f's (the board BIOS image).

### Known gaps

- Not run on the board.
- Interrupt delivery differs from core 2 in two corner cases (held vector, above): a higher-priority IRQ waits
  behind an offered one; a request that went away is delivered with its own vector instead of IR7.
- c3_cross runs one transaction at a time on the system side (like the core's bus master); a fill pays ~3 CPU +
  ~3 system cycles for the two pointer crossings.
- The diagnostics into clk_sys (`dbg_linear_ip`, regs, ...) are sampled without a handshake (may be torn).
- No DMA snooping (as core 2).
- Other testbenches that instantiate pc_soc (sim/pc_soc_b, pc_soc_c, sysbios, sysbios_b, vgabios) do not drive
  clk_cpu / clk_fpu: fine for core 2, they need the two clocks for a CORE3 run.
- The FPU clock meets 66.667 MHz by 3 ps.

### Changes outside my files (for the merge)

New: hw/rtl/cpu/core3/c3_cross.v. Changed:
- hw/rtl/top/arty_pc_top.v: `pll_c` (PLLE2_BASE), `clk_cpu` / `clk_fpu` (`CPU_DIV` / `FPU_DIV` defines), `locked_c`
  in the reset request and `rst_cause`, pc_soc's two new clock ports.
- hw/rtl/top/pc_soc.v: ports `clk_cpu`, `clk_fpu`; the CORE3 block: cpu_core3 on clk_cpu / clk_fpu with c_* wires,
  `c3_cross xcross`, 2-flop syncs (shutdown, IRQ 13, IF), sampled diagnostics; `irq_hold` to pc_peripherals
  (0 for core 2); core 2's instance unchanged (and step 5's `.clk_fpu(clk)` removed from it - it had merged into
  the core 2 instance).
- hw/rtl/port/pic8259.v (pic_pair): input `interrupt_hold` (vector / v_* registers kept while 1).
- hw/rtl/port/pc_peripherals.v: input `interrupt_hold`, passed to pic_pair.
- sim/pic_race/tb_pic_race.v: `.interrupt_hold(1'b0)`.
- sim/pc_soc/tb_pc_soc.v: clk_cpu / clk_fpu (TB_CPU_SAME), rtrace / itrace on clk_cpu.
- hw/rtl/pc_soc.f: c3_cross.v (and step 5's c3_fpu.v).
- hw/scripts/build_pc.tcl: CORE3 clock constraints (max delay datapath-only, asynchronous groups);
  FPU_ARITH_AREA also for core 3's fpu_arith.
- hw/rtl/cpu/core3/c3_dmem.v: the merge fix (`a2_fe` not from a `C_FPU` store).
- .gitignore: sim/pc_soc/build[0-9]*/.
- Merge of step5 (401704f): conflicts resolved in pc_soc.f, cpu_core3.v (step 5 wires + step 4's `me_fe`), c3_dmem.v
  (step 4's `a2_fe` + step 5's `sel_d`), CORE3_BUILD.md (both sections); everything else merged cleanly.

## Board (7 Dec, C3n2 over JTAG: CPU 75 MHz, FPU 66.7 MHz, system 58.8 MHz)
- DOS boots; **TOPBENCH 235** (core 2 T59f3 at 58.8 MHz: 221; evolved core 3 C3f: 214); **3DBench 62.5** (C3f: 55.5).
- Windows 95 stops at "While initializing device IOS: Windows protection error" (core 2 boots it). Under investigation
  with a DEBUG_SNAP build of core 3 (branch dbg).

## Cycle work (after step 4) (December 2026)

Branch `cyc` (worktree core3-cyc), on top of 2946924. Goal: fewer cycles for common instructions without
breaking the stage rules (every path at most 12 logic levels at 75 MHz; holds, advances and commits decided from
registers; forwarding sources are registers). Commits: b3e6746 (the work), 8b79819 (timing back to 12 levels),
then the routine-ending segment load (below).

### What was done, item by item

1. **D2 early redirect (unpredicted JMP / CALL / RET).** An unconditional direct JMP (EB / E9) or CALL (E8)
   that F did not predict is redirected by D2 itself to its target (`fe_rs` with `fe_eip` = NXT + displacement,
   an add on one carry chain: `c3_add3`) one cycle after decode, instead of a W restart about 8 cycles later. A
   RET is redirected to the top of a D2 return stack (8 entries, pushed by CALL / FF /2 as D2 sends them, popped
   by RET); F's return-stack pointer follows D2's at every restart, and a D2-redirected CALL pushes its return
   address on F's stack. The micro-op carries `U_PJ` (PT whose target is TGT) so E checks it like a prediction.
   A JMP to the next instruction (displacement 0) is not redirected.
2. **Global history.** gshare in F: a pattern table of 4 banks x 64 2-bit counters (bank = the jump's last byte
   [1:0], the way's end offset; row = fp[9:4] ^ history), stored as counter ^ 2 so LUT RAM's 0 means weakly
   taken. The history is a taken-only path history (6 bits, 2 bits of each taken jump's last byte); F shifts it at
   each predicted-taken read, D2 at each predicted / redirected taken jump it sends, E at each taken table jump
   that goes (E is in order: it is the architectural history). A W restart takes F and D2 back to E's, a D2
   restart takes F to D2's. E trains the table (registered: E -> linear address -> read-modify-write). The BTB's
   own counter no longer predicts direction. Prediction only: a mismatch between the copies costs accuracy, never
   correctness.
3. **BTB: per-set invalidate, 4 ways.** A D2 mismatch (`fe_bad`) invalidates the two sets of the instruction's
   lines in all ways (was: the whole BTB). The BTB is 64 sets x 4 ways (was 128 x 2) with an 8-bit LFSR
   replacement; dense code (three jumps in 8 bytes) no longer thrashes.
4. **Store -> load forwarding.** From W or any queue entry (the youngest overlapping one) when the store is the
   same address and size, or both are within one dword and the store's bytes cover the load's (data shifted
   down). The adjacent case (store in M while the load is in A2) does the same (E shifts W's store data). A
   32-bit MOV / ALU store followed by a MOV / ALU load of the same dword: E takes W's result register in its
   first cycle (`me_ff`, no hold).
5. **REP MOVSD:** not changed (see below).
6. **Microcode entry bubble:** not changed (see below).
7. **Common instructions.**
   - XCHG r32, r32 and XCHG eAX, r32: one table micro-op (the result early in A1 from Y, the other register by
     A1's register step) instead of the 3-micro-op routine.
   - LEA base + displacement and base + index (scale 1, no displacement): early in A1 (the early ALU's adder,
     the displacement from DISP), so dependent LEA chains and an LEA used as an address no longer wait for E.
   - MUL / IMUL: the slow unit prepares the operands at `start` (one state less); E leaves a slow operation as
     `done` rises (a register, `e_swt` cleared by the unit's `dnx`).
   - MOV to DS / ES / FS / GS (real / V86 table op, and the last micro-op of the protected-mode routine) and
     POPF: still serializing in D2, but W lets D2 go on (`ubr_go`) instead of restarting the front end (the
     fetched bytes do not depend on them; the micro-ops after them take the new base / DF at D2). `U_SOFT` is
     set by D2 only when D1 did not stop behind the instruction and the fetch did not stop at a page marker
     (there the serialization is the restart the page rule needs).
8. **Other fixes found on the way.** A C_PFC (no bytes: page marker) after a predicted-taken jump took the jump's
   NXT as its EIP instead of the target (`tqp`: c3_fetch says a target has not started) - sys / task / ring3
   programs went to the wrong EIP at page crossings once the 4-way BTB kept the entry. The SMC block filter
   uses two hashes (Bloom); a REP STOSD to data whose block hashed onto a fetched code block restarted every
   element (rep stosd 12.9 -> 1.3 cycles per element). D1 takes an instruction from a short ring when a
   predicted jump ends in it (`mka`).

### Tests

- New: `tools/lockstep/directed/c3n_cyc.S` (post codes 40-4b, 20 iterations a section): dense CALL / JMP /
  RET, JMP over two NOPs, store then load, ADD [m], r, PUSH / POP, XCHG (32 / 16 / 8-bit, memory), MUL, partial
  store / load overlaps, LEA chains, alternating Jcc, short REP MOVSD / STOSD loops, a CALL loop. MATCH.
- Full regression (`B=build2 tools/core3/reg_par.sh OUTDIR 6`, 116 programs with c3n_cyc) on 8b79819:
  **109 of 116 MATCH**; the 7 others are the known ones (c2_x87_cmp, c2_x87_pc0 / pc2 / pc3, c2_x87_pf,
  c2_x87_si8, c2_orph_irq), unchanged. (Two programs once came out SHORT / ASSEMBLY FAILED when /tmp hit its
  quota; rerun: MATCH.)
- Again with the routine-ending segment loads (the commit after 8b79819): 109 of 116 MATCH, the same 7.
  (c3n_hazard's QEMU reference died in a machine out-of-memory event; rerun alone: MATCH, 56956 cycles.)

### Cycles

cpu_bench_pm (cycles per instruction; core 2 / step 4 / after):

| Row | Core 2 | Step 4 | After |
|---|---|---|---|
| lea dep chain | 1.7 | 4.0 | 1.3 |
| add [m],r32 | 4.1 | 3.4 | 2.5 |
| push/pop r32 | 2.3 | 1.8 | 1.1 |
| call/ret near | 4.1 | 12.5 | 3.7 |
| cmp+jcc taken fwd | 1.8 | 4.6 | 1.8 |
| ret only | 4.2 | 12.2 | 3.5 |
| xchg r32,r32 | 2.6 | 4.0 | 1.1 |
| imul r32,r32 | 5.4 | 7.0 | 5.1 |
| mul r32 | 5.4 | 7.9 | 6.0 |
| rep stosd x64 | 2.3 | 12.9 | 1.3 |
| rep movsb x256 | 1.3 | 4.4 | 2.1 |
| pushf/popf | 4.7 | 7.5 | 4.9 |
| jmp short, 1 per 8 bytes | 3.5 | 2.8 | 2.3 |
| jmp short +2 (skips 2 nops) | 3.3 | 12.8 | 1.7 |
| call r32/ret | 3.2 | 9.2 | 3.3 |
| movzx r32,r8 | 0.9 | 2.2 | 2.2 |
| mov ds,r16 (protected mode) | 8.4 | 30.9 | 30.6 (27 with the routine's soft end) |
| cmp+jcc not taken / shl r32,imm / shl r32,cl | 1.1 / 1.3 / 0.9 | 1.0 / 0.8 / 1.0 | 1.2 / 1.0 / 1.2 |

The rest of the table is within 0.1. Whole programs (cycles): cpu_bench_pm 842436 -> 374397, cpu_bench_mem
349322 -> 340244, cpu_bench_fpu 63858 -> 63815, mp3dec 1472671 -> 1415001 (-3.9 %).

c3n_tput2 (cycles per element / instruction): XCHG r,r 4.08 -> 1.08, MUL r32 8.08 -> 6.08, REP STOSD 1.09 ->
1.08, REP MOVSD 2.56 -> 2.55, REP MOVSB 2.09 -> 2.08, PUSH [m] / POP [m] 3.11 -> 3.10, LODSD 1.11, REPNE SCASD
2.51 (same). c3n_tput: store then load 1.83 -> 1.08 CPI, the rest the same. c3n_bpred: 35 alternating Jcc 8.4
-> 4.6 cycles per iteration (gshare), the rest the same.

c3n_cyc (section cycles, 20 iterations; step 4 -> after): 40 dense CALL/JMP/RET 12096 -> 3635, 41 JMP over
NOPs 8170 -> 1144, 42 store/load 1189 -> 1173, 43 ADD [m] chains 1185 -> 927, 44 PUSH/POP 1370 -> 1209, 45 XCHG
mix 1399 -> 881, 46 MUL 2154 -> 1696, 47 partial overlaps 1203 -> 1008, 48 LEA chains 1143 -> 821, 49
alternating Jcc 706 -> 489, 4a short REP 1404 -> 1387, 4b CALL loop 1445 -> 886.

### Timing (out-of-context synthesis, xc7a100t-1, 13.333 ns)

`core3-work/ooc/cyc6` (8b79819): WNS +1.619 ns; 23.8k LUTs (1276 as memory), 9.9k registers, 23 BRAM tiles.
`core3-work/ooc/cyc7` (with the routine-ending segment loads): the same, WNS +1.619 ns, no end point over 12.
Max levels: fetch 11, dec 12, agu 12, dmem 12, exec 12, commit 12, regs 7, mem 12 - no end point over 12.
Paths that went over on the way and how they came back: fp -> PHT -> fp (16: the synthesizer folded fp's
next-value select into the `r_lin` add; `r_lin` and `fp_s` kept), exec `e_bs` / `e_as` (14: me_ff now meets the
selects in a term of registers), the W restart decision (the soft-serialization bits registered at E -> W:
`w_hser`, `w_ubg`), E's slow-op wait (`e_swt`), D2 `mdn` (13: one 32-bit add and a mask, not two chains), the
micro-op IMM for the early LEA (A1 reads DISP instead), and the port request from the hold chain (dmem's
`a2_iss` / `m_iss` without the stage's own wait for the port: the same takes, one level less to c3_mem's `s_v`).

### Not done, and why

- **REP MOVSD at about 1-1.5 per element.** Two accesses per element on one memory port (a load and a store);
  1 per element needs 64-bit accesses (8-byte loads exist for descriptors, but the store queue and its
  forwarding are 32 bits) or a second port. Left at 2.55.
- **The microcode entry bubble.** The ROM's first word is read in D2's first cycle; reading it in D1 makes the
  ring -> entry -> BRAM address path about 13 levels (D1 is at 12 now).
- **The 0F prefix's D1 cycle (movzx 2.2).** Taking 0F with the opcode needs the length decoder and the entry on
  a window one byte later (a mux after ring -> entry, which is at 12 levels).
- **PUSH [m] / POP [m] (3.1).** Two micro-ops, both on the memory port, plus the entry bubble.
- **mov ds in protected mode (27-30).** The routine (descriptor load, checks) dominates; only its final restart
  is gone.
- **MUL r32 (6.0 vs core 2's 5.4).** The DSP product is two registers deep plus the flags state; not shortened.
- Small changes against step 4: cmp+jcc not taken 1.0 -> 1.2, shl r32,imm 0.8 -> 1.0, shl r32,cl 1.0 -> 1.2 in
  cpu_bench_pm (the same loops alone, c3n-style, are cycle-identical before and after: the difference comes
  from the BTB / history state left by the blocks before them).
- Not in this branch's areas: the store throughput (mov [m],r32 1.5: the write side of c3_mem), x87.
- c3_commit was touched outside the FPU interface: the restart / go-on decision for U_SOFT (w_hser, w_ubg).

## Fix: uncached load ordering (VGA)

Board symptom (C3n2, Wolfenstein 3D): the status bar's digits, face and weapon (LatchDrawPic: latch copies in write
mode 1, REP MOVSB A000 -> A000) drawn as repeated / smeared glyph columns; core 2 draws them right.

### Two bugs, both needed for the symptom

1. **Ordering / forwarding (c3_dmem).** A load only waited for an older store it overlapped; a covering one was
   forwarded (queue / W / `a2_fe`). A VGA read has side effects (it loads the four latches; a write mode 1 write
   stores them), so in a latch copy the read of byte i+1 reached the VGA before the write of byte i (which then
   stored byte i+1's latches), and a store then a read of the same address returned the stored byte instead of the
   read-map plane.
2. **Byte enables (c3_mem).** The slow engine read uncached memory with byteenable 4'hF: vga_core takes every
   enabled lane as a planar read, so a byte read at A000:8000 loaded the latches from 8003. Core 2 enables only the
   bytes asked for (cpu_memory rb_be).

### The rule (marked `(vga)` in the sources)

- **c3_dmem:** a load whose linear address is in A0000-BFFFF (`a2_ucl`, A2's address register; core 2's test,
  cpu_mpipe r_fwd) is checked like a `big` load: it conflicts with any older store (M, E, W, the queue - x87
  pending entries included) and is never forwarded (`a2_fe` off too). While an older store is there it is not
  issued from A2 at all (`a2_nx` = window && any older store: registers only); it waits in M (`m_ucl`, M's check
  repeated from registers) and M issues it once the last older store has gone to the pipe. From there the order
  holds: the pipe keeps request order, c3_mem's bus writes the write buffer before a read, c3_cross is one ordered
  channel.
- **c3_mem:** a load of the window reached through another linear address (paging) is sent with `ucw` (= an older
  store was still there when it was issued, from c3_dmem's checks); S answers it `slow` (`s_ucw && pg && physical
  page in A0000-BFFFF`, registers), so W restarts it as the oldest micro-op with the store queue empty.
- **c3_mem:** an uncached read within one dword enables only its bytes (`eb_be`); reads over several dwords keep
  4'hF (as core 2).
- Not applied to the rest of c3_mem's uncached memory (E0xxxxxx = the linear frame buffer in DDR3, PCD pages): no
  read side effects there, so the normal rules (and their speed) stay.
- Already right, checked: IN / OUT wait for `sq_n == 0` and c3_mem `busy` (S, R, engine, replay, write buffer,
  `avm_write`: no gap between a store leaving the queue and the write buffer); c3_cross sends a posted write
  before a later I/O access; REP MOVS uses the ordinary load / store micro-ops (covered by the test).

### Tests (not lockstep: QEMU's VGA read model differs; core 2 vs core 3 rtrace, tools/core3/vga_cmp.sh)

- tools/core3/c3v_vga.S (real mode, mode Y): a source pattern with map-mask OUTs between stores; latch copies in
  write mode 1 (REP MOVSB up and down, a MOV AL,[SI] / MOV [DI],AL loop, an interleaved loop, a word-copy loop);
  stores then reads of the same address (one plane written, another read; write mode 1; set/reset; bit mask);
  every plane read back and hashed. `--defsym SKIP3=1` leaves out the store-then-read part (latch copies only).
- tools/core3/c3v_vgapg.S (paging, `--defsym VB=0x400000`: the window at linear 400000h; `VB=0xA0000`: identity).

| run | before (newcore 53e9db2) | ordering fix only | byte enables only | both |
|---|---|---|---|---|
| c3v_vga (all) | differs at the first store-then-read (forwarded A5h, core 2 EEh) | differs (latch copies) | differs (forwarding) | **same as core 2** (128830 records) |
| c3v_vga SKIP3 (latch copies) | differs (plane 0 of the copy: 51h, core 2 00h) | differs | differs | **same as core 2** (128696 records) |
| c3v_vgapg VB=400000h | hashes differ | | | same hashes as VB=A0000h and as core 2 |

Cycles of c3v_vga (system-clock cycles to the exit port): core 2 733,982; core 3 before 1,033,902; after 899,735
(the byte enables: one VGA lane read instead of four).

### Regression, cycles, timing

- `B=build2 tools/core3/reg_par.sh`: 115 of 116 MATCH (only c2_orph_irq, as before).
- c3n_tput 94,008 cycles, c3n_tput2 143,211: unchanged (every post-code stamp the same as before the fix).
- OOC (core3-work/ooc/vga, tools/ooc_core3_s5.tcl): every CPU-domain module <= 12 levels (fetch 11, dec 12, agu 11,
  dmem 12, exec 12, commit 12, fpif 10, regs 7, mem 12); worst slack mem +1.619 (unchanged), dmem +4.364. The FPU
  domain (17 ns) as in s5h.

### Left as it was (noted)

- Uncached reads still start speculatively (c3_mem's engine, not W as the spec's section 6 says): a VGA read on a
  wrong path (after a mispredicted branch) can load the latches between a correct-path read and write. It is now
  ordered after every older store, so only a wrong-path read between the two can do it; core 2 had the same
  exposure (its orphaned reads).
- An uncached read over more than one dword (a word / dword at an unaligned VGA address crossing a dword) still
  enables every byte of each dword, as core 2: the VGA reads the extra planar bytes and the latches end at the last.

### Build C3n3 (fpga/build/ck_C3n3, snapshot of this branch's hw/ + third_party/, C3n2's rom.hex / cfg.hex)

- First run, `BUILD=release DEFINES="SYS59 CORE3"` (FPU 66.667 MHz): clk_fpu missed, WNS **-0.088 ns** (23
  endpoints; `fpu_inst/top_reg[0]` -> `fpu_inst/pend_d_reg[19]`, 19 levels, inside the FPU - not this fix's logic);
  clk_cpu +0.402 / +0.052, clk_sys +0.584 / +0.053; no bitstream (reports in ck_C3n3/fpu66_fail/). C3n2 met 66.667
  MHz by 3 ps, and FPU_ARITH_AREA now reaches fpu_arith (the path fix noted under C3n2): the FPU domain got slower,
  as expected there.
- Second run, `DEFINES="SYS59 CORE3 FPU_DIV=20"` (FPU 60 MHz, the fallback named under C3n2): met.

| build | clk_cpu 75 MHz WNS / WHS | clk_fpu 60 MHz | clk_sys 58.824 MHz | slices | LUTs | BRAM |
|---|---|---|---|---|---|---|
| C3n3 | +0.542 / +0.061 | +0.097 / +0.058 | +0.604 / +0.053 | 15,646 (98.7 %) | 54,838 (86.5 %) | 118 |

Inter-clock (datapath-only 10 ns): fpu -> cpu +3.366, sys -> cpu +1.765, cpu -> fpu +1.197.
Bitstream: fpga/build/ck_C3n3/arty_pc.bit (not programmed / not flashed).

## Merge: cyc + vga (December 2026)

newcore 39ac828 (steps 1-6) + `cyc` (920cb3f) + `vga` (586ab42, 536fe23) + `modesw` (ec4783b, added by the lead),
then two fixes the merged tree needed. Commits: 4d98b2d (cyc), 26425a0 (vga), 6fde556 (modesw), 51d5feb (PIC),
2b111fb (vga's build notes), cf8a1d4 + 24eb663 (timing).

### Forwarding rules after the merge (c3_dmem.v)

Every store -> load forward cyc added is gated by "the store's data is there" (step 5's x87 pieces) and by "not a
VGA-window load" (vga):

| path | x87 piece whose data is pending | VGA-window load (A0000-BFFFF, `a2_ucl` / `m_ucl`) |
|---|---|---|
| c3_sqchk, W's store, exact or covering (`wex`) | `wok &&` over both cases -> overlap = conflict, wait | checked as `big`: any older store = conflict, `fwd` = 0 |
| c3_sqchk, queue entry, exact or covering (`qx[g]`) | `qok[g] &&` over both cases (youngest overlapping pending entry = conflict) | as above (`big`) |
| adjacent store in M, exact (`a2_fx`) and covering (`a2_fc`) -> `a2_fe` / `me_fe` | `m_nfp` (M's store not `C_FPU`) in both | `~a2_ucl` in both |
| the fast case `a2_ff` / `me_ff` (E takes W's result) | from `a2_fx` (and MOV / ALU only) | from `a2_fx` |
| stores in M / E for the M-stage recheck (c0 / c1) | conflict only, never forwarded (unchanged) | conflict (`big`) |

A load overlapping a pending x87 entry waits as for any unforwardable store; a VGA-window load with any older store
is not issued from A2 (`a2_nx`, kept explicit in cyc's `a2_iss = ... ~(m_v && hold_m)`), waits in M until the last
older store has gone to the pipe. Both sides' timing changes kept (cyc's `a2_iss` / `m_iss` without the stage's own
wait, step 5's `sel_d` skipping pending / dead heads and `q_dpop`).

Other conflicts: cpu_core3.v (step 5's store-queue wires + cyc's `hold_e` / `e_vv` / `me_ff`), c3_exec.v (cyc's
history block + modesw's `x_x` MOVCR -> Bop), CORE3_BUILD.md (sections appended in branch order).
reg_par.sh / run_reg.sh skip directed programs whose first line is `# Self-checking simulation test` (modesw's
ms_irq_pm / ms_irq_modes: run them alone, `[post] b0` = pass).

### Fixes the merged tree needed

- **pic_pair (hw/rtl/port/pic8259.v): `interrupt_do` does not rise while `interrupt_hold` keeps the vector.** Found
  by sim/fpu/regress.sh step 4 (fpu_cpu hung after the cyc merge; it passes on 39ac828 - the merge changed the
  timing, not the logic): an IRQ 0 arriving in the cycle c3_cross's S_SAMP held the vector set `interrupt_do` with
  the old vector 0Fh; c3_cross sent "do 1, vector 0Fh", the CPU took a spurious IRQ 7 through a zero IVT entry.
  Do and vector now change together. Core 2 (hold = 0) is unchanged; sim/pic_race PASS. A step 6 bug: it can hit
  the board (C3n2 / C3n3) whenever an IRQ arrives as the PIC's state is resampled (after a PIC port access or an
  acknowledge) - a spurious IRQ 7 to DOS / Windows.
- **Timing** (OOC after the merges: agu / exec / commit / mem / dmem had 13-level end points):
  c3_fpu `fp_mf` (#MF at W -> `w_flt` -> `own_w` -> the hold chain) is one register `mfq` (the next cycle's
  mfchk && ne && mf_r, as `hr`); c3_dmem `m_use` from c3_sqchk's new `touch` (= conflict || fwd, no address
  compares), `m_ri` / `m_have` from `fwd` alone (fwd excludes conflict); c3_exec the class compares of the fault
  checks (`x_ev` -> `w_ev`) registered with `e_u` (`k_ms`, `k_chk`, ...). All cycle-identical.

### Tests (final RTL unless noted)

| test | result |
|---|---|
| reg_par.sh after cyc (4d98b2d) | 116 of 117 MATCH (c2_orph_irq) |
| reg_par.sh after vga (26425a0) | 116 of 117 MATCH (c2_orph_irq) |
| reg_par.sh after modesw + fixes (cf8a1d4; 127 programs: + 10 ms_* lockstep, real mode) | **125 of 127**: c2_orph_irq (known, same instruction 387735) and ms_lss_tf (known: LSS holds off the single-step trap like MOV SS - c3_commit `sh_set` / `db_tk` for any MOVSR to SS incl. the LXSP tail; not fixed) |
| 24eb663 (m_ri), 13 memory / x87 / cycle programs | all MATCH |
| ms_irq_pm, ms_irq_modes (self-checking) | PASS (`[post] b0`) |
| sim/fpu/regress.sh (DEFINES=CORE3) | after cyc: fpu_cpu **FAIL** (the PIC bug above), the rest PASS; after the fix: all PASS (transcendentals INFO 2 / 200 as before) |
| vga_cmp.sh c3v_vga, c3v_vga SKIP3 | same as core 2 (128830 / 128696 records); c3v_vga 894,372 cycles (vga branch: 899,735) |
| c3v_vgapg VB=A0000 / VB=400000 | core 3 the same hashes at both (and = core 2 at A0000; core 2 itself differs at 400000: its window test is on the linear address) |

Note for the record (modesw): core 2 stores 0 for SLDT m16 (ms_sysmem record 56); core 3 matches QEMU.

### Cycles (system-clock cycles in the step 6 testbench; "before" = newcore 39ac828)

Whole programs (core3-work/tools/bench_all.sh): cpu_bench_pm **718,073 -> 370,978**, cpu_bench_mem 388,355 ->
381,531, cpu_bench_fpu 193,071 -> 193,029, mp3dec **1,190,892 -> 1,145,718** (-3.8 %). The cyc report's numbers
(374,397 / 340,244 / 1,415,001) are from its own tree (CPU = system clock, no crossing, no FPU) and are not directly
comparable; the relative gains are the same (pm -56 %, mp3dec -3.9 % there). cpu_bench_mem is the crossing's
store throughput (c3n_tput's store loop is 2x step 4's since step 6; not changed here).

Lockstep programs (cycles to the end): c3n_tput 94,008 -> 92,658; c3n_tput2 143,211 -> 130,670; c3n_bpred
101,750 -> 98,593; c3n_cyc 84,614 -> 70,274. Per section (before -> after):
- c3n_tput: store then load 4938 -> 3603; the other sections within 3 cycles.
- c3n_tput2: XCHG r,r 10283 -> 2728, MUL r32 20304 -> 15304; the rest within 20.
- c3n_bpred: alternating Jcc 6601 -> 3675; the rest within 90.
- c3n_cyc: dense CALL/JMP/RET 9819 -> 3052, JMP over NOPs 6536 -> 1022, ADD [m] 1050 -> 907, PUSH/POP 1173 ->
  1020, XCHG 1139 -> 708, MUL 1745 -> 1387, partial overlaps 1001 -> 894, LEA 940 -> 725, alternating Jcc 596 ->
  424, CALL loop 1214 -> 735; store/load 1041 -> 1062 and short REP 1211 -> 1193 about the same.

### OOC timing (tools/ooc_core3_s5.tcl; clk 13.333 ns, clk_fpu 17 ns)

| run | fetch | dec | agu | dmem | exec | commit | fpif | regs | mem | CPU WNS | FPU WNS |
|---|---|---|---|---|---|---|---|---|---|---|---|
| ooc/merge (6fde556) | 11 | 12 | 13 (25) | 13 (1) | 13 (5) | 13 (11) | 11 | 8 | 13 (3) | +1.619 | +1.513 |
| ooc/merge2 (cf8a1d4) | 11 | 12 | 12 | 13 (1) | 13 (1) | 13 (2) | 10 | 7 | 12 | +1.619 | +1.513 |
| ooc_merge3 (24eb663, build PC) | 11 | 12 | 12 | 12 | **13 (1)** | **13 (2)** | 10 | 7 | 12 | +1.619 | +1.513 |

(max levels, in parentheses the end points over 12.) Left: `commit/w_u[4]` -> `exec/e_stl` (W's hold -> E's
go -> E's stall select, slack +3.6 ns) and `commit/w_res[2]` -> `commit/w_res[0], [8]` (W's result -> E's operand ->
compare -> x_res -> W's result mux with step 5's FNSTSW AX load, slack +3.9 ns). cpu_core3 40.8k LUTs, 14.6k FFs.

### Build C3n4 (fpga/build/ck_C3n4; snapshot of cf8a1d4's hw/ + third_party/, C3n2's rom.hex / cfg.hex)

`BUILD=release DEFINES="SYS59 CORE3 FPU_DIV=20"` (FPU 60 MHz, as C3n3), built on the build PC (remote_build.sh).
Met: WNS +0.094 ns, WHS +0.016 ns.

| clk_cpu 75 MHz WNS / WHS | clk_fpu 60 MHz | clk_sys 58.824 MHz | slices | LUTs | BRAM | DSP |
|---|---|---|---|---|---|---|
| +0.346 / +0.022 | +0.094 / +0.049 | +0.508 / +0.016 | 15,607 (98.5 %) | 55,926 (88.2 %) | 118 | 38 |

Inter-clock: fpu -> cpu +3.190, sys -> cpu +1.578, cpu -> fpu +1.068, cpu -> sys +1.989.
Bitstream: fpga/build/ck_C3n4/arty_pc.bit (not programmed / not flashed). 24eb663's change (m_ri) is logically
equivalent and not in this bitstream.

## Board results: C3b1, C3n3, C3n4 (7-8 Dec)

| build | contents | TOPBENCH | 3DBench | other |
|---|---|---|---|---|
| T59f3 (core 2, 58.8 MHz) | reference | 221 | | |
| C3n2 | step 6 (core 3 75 MHz, memory system 58.8 MHz, FPU 66.7) | 235 | 62.5 | Doom hangs, Win95 IOS error, Wolf3D status bar garbled |
| C3n3 | C3n2 + VGA ordering / byte-enable fix (FPU 60) | | | Wolf3D status bar correct |
| C3b1 | C3n2 + memory system, PIC, blitter on clk_cpu (bus75 WIP) | 227 | 66.6 | |
| C3n4 | newcore 6118b01-equivalent: cycle work + VGA + LMSW + PIC race fix (FPU 60) | **244** | 66.6 | Doom still hangs |

C3d1 (DEBUG_SNAP) captured the Doom hang: the core dead-stops on a 16-bit protected-mode RETF at 0090:001162b6 to
0088:0489 (nothing retires, a timer IRQ pending: INTR 1, irq_hold 1, IRR 01) - see "Fix: Doom / DOS4GW hang".
C3b1 vs C3n2: the 75 MHz memory system helps 3DBench (+6.6 %) but TOPBENCH drops (device accesses now cross
clk_cpu -> clk_sys separately) - hence the decision to put the devices on clk_cpu too (one 75 MHz system clock).
## Memory system at 75 MHz (branch bus75, December 2026) - intermediate result

Branch `bus75` (from newcore 53e9db2). With `CORE3`, the memory system, the PIC and the 2D blitter move from
`clk_sys` (58.8 MHz) to `clk_cpu` (75 MHz). The devices (VGA, timers, keyboard, IDE, SB16, NE2000, RTC, ISA DMA
controllers, UART, debug monitor) stay on `clk_sys`. Core 2 builds (no `CORE3`) keep the old structure under
`ifdef`s; nothing in a core 2 build changed (the testbench's `clk_mem` is `clk` there).

### Domain map

| clock | what |
|---|---|
| `clk_cpu` 75 MHz | cpu_core3; the bus arbiter `arb` (CPU, blitter port) and `parb` (DMA in front of the blitter); `mem_map`; `avm_slice2 dslice`; `vga_mem_mux`; `ddr3_bridge` with its L2 (its ui_clk side unchanged); the PIC pair (`cpic`) behind an `io8_adapter`; blt2d with its register / FIFO interface, `bslice` and the cursor-page logic `mm`; the reset `rst_n_c` |
| `clk_fpu` 66.7 MHz | x87 FPU (unchanged) |
| `clk_sys` 58.8 MHz | all devices; `darb` (ISA DMA byte / word masters + debug snapshot reader); the boot loader; our VGA's DDR3 master; the hardware-cursor registers; pc_peripherals with `PIC=0` |
| ui_clk | LiteDRAM / MIG side of ddr3_bridge (unchanged) |

### Crossings

1. **c3_cross** (hw/rtl/cpu/core3/c3_cross.v, CPU -> system, one ordered command FIFO 8 x 109 bits + response FIFO
   16 x 33 bits). Carries, in program order: mem_map's *device port* (the VGA window A0000-BFFFF and the
   hardware-cursor register page E0FFF000h, reads and posted writes; 3-4 beat write bursts go as single writes) and
   the CPU's I/O accesses to every port except the PIC's (20h/A0h dwords) and the blitter's (2A0h-2BFh). The
   interrupt-acknowledge kind, the interrupt state machine (`interrupt_hold`, S_WIN/S_SAMP/S_PUSHI) and the irq_*
   ports are removed. I/O writes still complete (ack through the response FIFO) before the CPU continues.
2. **avm_cross xdev** (hw/rtl/port/avm_cross.v, new; system master -> clk_cpu slave; 8 x 71 command, 16 x 33
   response): the ISA DMA byte / word masters and the debug snapshot reader, merged on clk_sys by `darb`, into
   `parb` (DMA first, then the blitter) on clk_cpu. Writes are posted with credit flow control (`cred` <= 14);
   a burst is issued on the slave side only when all its beats are in the FIFO (`rd_count`). `s_np` makes the
   ISA DMA writes non-posted (waitrequest held until the write is acked on clk_cpu), so a DMA "transfer done"
   and the following IRQ are never seen before the data is in memory.
3. **avm_cross xvga**: our VGA's DDR3 master (or the boot loader before `bl_done`) into vga_mem_mux port b.
   `s_pend` (writes outstanding) holds the CPU in reset until the boot loader's writes are in DDR (only before
   the first start: `bl_in` latch; later VGA writes do not touch the reset).
4. **ddr3_bridge -> ui_clk**: its own async FIFOs and reset synchronizer, now from clk_cpu
   (`ddr_clk = clk_cpu`, `ddr_rst_n = rst_n_c`).
5. **Device IRQ lines -> PIC**: pc_peripherals exports `irq_lines[15:0]` (its PIC inputs); two flops on clk_cpu
   (`x_irq1/x_irq2`); IRQ13 (`c_fpu_irq13`) is already on clk_cpu and goes straight in. Every source is a level
   held until software clears it (PIT out0, the 8042's OBF, IDE INTRQ register, RTC flags, SB16 irq8|irq16, NE2000
   ISR&IMR, FERR#), so nothing is shorter than a clk_sys cycle and no stretching is needed; pic8259 drops IRR when
   the line falls before the ack, as before.
6. **Control levels clk_sys -> clk_cpu**: ASVGA `win_en`, `win_bank`, `wc_disable`: 2-flop synchronizers. A bank
   switch is synchronized before c3_cross can report the OUT that wrote it as done.
7. **clk_cpu -> clk_sys, diagnostics only**: PIC state for the debug monitor (`x_pst`), interrupt handshake
   (toggle + sync) for the monitor's irq_* view, last CPU read address for the monitor's memory tap, activity LED,
   L2-hit toggle. Quasi-static samples; nothing functional depends on them.

Ordering: the device port and I/O share c3_cross's one FIFO, so a posted VGA-window write is in the device before
a later I/O access and before a later device read; memory (DDR) accesses no longer cross at all (the CPU and
the bridge are in one domain). The cursor-register page is split: reads and the 2 KB from E0FFF800h stay on
clk_cpu (blitter page, `mm_hit`), cursor writes 020h-7FFh go through mem_map to the device port
(`mem_map #(.MMV(1))`: page E0FFFxxx -> T_VGA) and are decoded on clk_sys.

### Changes outside the bus files

- hw/rtl/port/async_fifo.v: new output `rd_count` (registered; used by avm_cross).
- hw/rtl/cpu/core3/c3_cross.v: memory side = mem_map's device port; interrupt machinery removed (see 1).
- hw/rtl/port/mem_map.v: parameter `MMV` (default 0 = unchanged).
- hw/rtl/port/pc_peripherals.v: parameter `PIC` (default 1 = unchanged; 0 = no PIC, `interrupt_do` 0, PIC ports
  read FFh), new output `irq_lines`.
- hw/rtl/top/pc_soc.v: the CORE3 clock structure above; core 2 paths under `else`.
- hw/rtl/pc_soc.f: avm_cross.v.
- sim/pc_soc/tb_pc_soc.v: memory statistics / `+watch` on `clk_mem` (clk_cpu with CORE3).
- hw/scripts/build_pc.tcl: clk_cpu <-> ui_clk become datapath-only 10 ns max delays (were in the async group).
- Not touched: cpu_core3 and everything under hw/rtl/cpu/core3 except c3_cross, the FPU, ddr3_bridge.v, avm_dma_arb,
  vga_mem_mux, blt2d, pic8259 (its `interrupt_hold` is tied 0).

### Verification

| test | result |
|---|---|
| lockstep `B=build2 tools/core3/reg_par.sh` | **115 of 116 MATCH**; c2_orph_irq diverges at the same instruction as before (387735, EIP f012f vs f010b): the PIC move did not change it |
| sim/pic_race (`make`) | PASS (20000 ops, 2793 interrupts, 0 errors) |
| x87 across interrupts (run_x87irq.sh's steps on sim/pc_soc with clk_cpu / clk_fpu, CORE3 L2_CACHE L2_256K TLB_LEAN) | RESULT: PASS, 23 passes, 0 mismatches |
| `DEFINES=CORE3 sim/fpu/regress.sh` | all PASS lines; transcendentals INFO 2 failures of 2000 (informational line, as before) |
| BIOS + disk boot (`--quick-boot`, CORE3) | PASS, 27,870,106 sim cycles (newcore 27,875,182); same console text |
| SB16 DMA (sim/sb16 sb_cpu, sb_cpu_noinvd, wolfdet) | PASS (base: PASS) |
| blitter (sim/blt2d blt_soc, blt_soc2, blt_copy, blt_mmio, blt_text) | all end at POST B0 (pass), as base; cycles 2.98 M / 8.73 M / 3.03 M / 2.98 M / 3.59 M vs base 3.75 M / 10.50 M / 3.82 M / 3.75 M / 4.22 M (-20 %). (The testbench prints RESULT: FAIL for these on both trees: they report on POST, not on the console.) |
| blt_pgread, blt_rd16 (ID read flat / paged / PCD / 16-bit) | every read returns 00 06 42 2D (blitter version 6), POST B0; the programs halt without exiting |
| Verilator lint pc_soc CORE3 / core 2 | no new warnings of concern |

### Miss latency (sim, L2 256 KB, CORE3)

Pointer chase over 64 KB (stride 16 = one load per line, 4096 dependent loads) in sim/pc_soc. Sim cycles are
clk_sys cycles; clk_cpu runs at the board ratio (x 1.2755). The loop's own cost (3.15 clk_sys per load, measured
over 16 L1-resident lines) is subtracted. ns = clk_sys cycles x 17.0 ns. The DDR is the testbench model, not
LiteDRAM, so the DDR-miss numbers are only relative.

| | newcore (bus on clk_sys) | bus75 |
|---|---|---|
| L1 miss, L2 miss (DDR) | 42.5 clk_sys = 54.3 CPU cycles = 723 ns | 32.6 clk_sys = 41.5 CPU cycles = 553 ns |
| L1 miss, L2 hit | 21.3 clk_sys = 27.2 CPU cycles = 362 ns | 12.5 clk_sys = 16.0 CPU cycles = 213 ns |

sim/cpu_bench/cpu_bench_mem (report.py, same units both trees): RAM load new line 44.4 -> 34.6, LFB load
(uncached, through c3_cross) 39.4 -> 30.5, RAM rep movsd new 13.2 -> 10.5 per dword, LFB rep stosd 2.2 -> 1.2;
total 419,297 -> 331,360 cycles.

### Build C3b1 (fpga/build/ck_C3b1, commit 068f36e, `BUILD=release DEFINES="SYS59 CORE3"`, local Vivado)

Timing met on every clock: overall WNS +0.007 ns, WHS +0.033 ns.

| clock | WNS | WHS |
|---|---|---|
| clk_cpu 75 MHz (13.333 ns) | +0.284 | +0.036 |
| clk_fpu 66.7 MHz | +0.007 | +0.062 |
| clk_sys 58.8 MHz | +0.460 | +0.033 |
| ui_clk (main_clkout1) | +0.298 | +0.035 |
| inter-clock (datapath-only) | worst +1.596 (clk_cpu -> clk_sys) | |

Worst clk_cpu paths are inside the core (c3_mem way[3] tag RAM -> e_got, 12.95 ns). Worst path per moved block
(clk_cpu setup slack, ns): ddr3_bridge 1.034 (L2 tag RAM -> L2 data enable, 3 levels); mem_map 1.308; arb 0.885;
parb 0.826 (-> blt row); vga_mem_mux 1.336; dslice 1.860; blt2d 0.826 / 1.300 (16 levels internal); bslice 0.851;
PIC 2.091; io8_adapter 4.179; xdev 0.986; xvga 1.153; c3_cross 0.913. Nothing needed restructuring; NO_NE2000 was
not needed. Utilization: 15,586 slices (98.3 %), 55,301 LUTs (87.2 %), 118 BRAM tiles (87.4 %), 38 DSPs.

CDC report: the new crossings appear in the same categories as the existing FIFO crossings (LUT-RAM reads of
async_fifo, CDC-1 / CDC-13). Two real findings were fixed in bf4a250 (not yet in C3b1): combinational IRQ lines
(NE2000 isr & imr, SB16 irq8 | irq16, RTC flags & register B, 8042 aux) and the ASVGA window / write-combining levels
fed the clk_cpu 2-flop synchronizers directly (CDC-10; a glitch could look like an edge to the PIC); they are now
registered on clk_sys first. With the extra register the bank-switch synchronizer still settles >= 2 clk_cpu cycles
before c3_cross can report the OUT done. Remaining: `x_lip` / `x_ackv` (debug-monitor samples, CDC-1 / CDC-4).

### Board (C3b1 over JTAG, by the lead)

- **3DBench 66.6** (C3n2: 62.5, +6.6 %); **TOPBENCH 227** (C3n2: 235, -3.4 %).

### Device path, bus75 vs newcore (sim, same defines as the board build)

A device-path bench (16 accesses x 20 per block; sim clk_sys cycles per access, loop cost subtracted; clk_cpu at the
board ratio; 1 clk_sys = 17.0 ns on the board):

| access | newcore (C3n2) | bus75 |
|---|---|---|
| A0000 byte store | 4.0 | 3.9 |
| A0000 dword store | 8.0 | 7.9 |
| A0000 rep stosd (per dword) | 8.3 | 8.3 |
| A0000 rep movsd from RAM (per dword) | 8.4 | 8.3 |
| A0000 byte load | 34.2 | 35.5 |
| A0000 dword load | 55.5 | 60.6 |
| in 40h (PIT) | 17.0 | 16.9 |
| in 3DAh (VGA status) | 23.5 | 22.8 |
| in 21h (PIC) | 27.0 | 6.9 |
| out 3D4h | 18.6 | 18.1 |
| out 21h (PIC) | 23.1 | 3.8 |
| RAM -> RAM rep movsd (per dword) | 2.1 | 1.8 |

VGA writes are limited by the VGA core (one plane byte per clk_sys, posted, one command at a time) on both. VGA
reads are slower in bus75 (+1.3 / +5.1 clk_sys): our VGA's DDR3 reads now cross twice more (xvga, clk_sys ->
clk_cpu -> clk_sys). The sim does not show a device-path loss that would explain TOPBENCH's -3.4 %; this was not
pursued further: the lead's next step moves the devices onto clk_cpu as well (SYS75: no CPU <-> system crossing).


### Known gaps

- The debug monitor's memory counters (writes, stall, last_20) are zero with CORE3; it sees only the last CPU read
  address (sampled) and the L2-hit toggle. The PIC state it shows is sampled across clocks.
- The SB16 / blitter tests report pass on POST or console; their testbench RESULT line is not meaningful for them.
- Not run on the board (no programming in this task).

## SYS75: one 75 MHz clock for the CPU, the memory system and the devices (branch bus75, December 2026)

User, 8 Dec: no CPU <-> system crossing at all; everything on `clk_cpu`. Build define `SYS75` (with `CORE3`);
newcore 6118b01 merged first (67f3f68). Domain plan: CORE3_PIPELINE.md section 9.

### What changed

- arty_pc_top.v: `SYS75` -> `SYS_HZ` = 75 MHz, `clk_sys` = `clk_cpu` (pll_c CLKOUT0); the main MMCM keeps SYS59's
  settings for 25 MHz (Ethernet), 200 MHz, USB 12 MHz and SVGA 40 MHz (its CLKOUT1 is unused).
- pc_soc.v (`ifdef SYS75`): the CPU's I/O (but the PIC's / blitter's ports) and mem_map's device port go straight to the
  devices (no c3_cross); the ISA DMA / debug masters and our VGA's DDR3 master straight into the arbiters / vga_mem_mux
  (no avm_cross); IRQ lines, ASVGA window / write-combining levels, IRQ 13 / shutdown / IF and the monitor's interrupt
  view without synchronizers. The CPU's reset is `cpu_rst_n`.
- pic8259.v / pc_peripherals.v / pc_soc.v: `interrupt_hold` removed (core 2 always tied it 0).
- Counters too narrow for 75 MHz widened (no change at <= 60 MHz): sb16 `fm_acc` (27 bits) and `us_div` (7);
  debug_monitor `hb_cnt` (27); ide_sd / sd_host read / busy timeouts (25 / 26 bits, tick counters 10). The 8042's
  output pace is 0.9 ms from CLK_HZ above 60 MHz (45000 clocks below, as before). Everything else that counts time
  already took CLK_HZ (PIT, RTC, UART baud, OPL timers, SB16 rates, SD clock, key repeat, gameport).
- build_pc.tcl: with SYS75, `clk_sys` is pll_c CLKOUT0 and the clk_cpu <-> clk_sys datapath-only limits are not
  written (same clock, timed normally).
- tb_pc_soc.v: with SYS75, clk_cpu = clk, clk_fpu at the 66.7 / 75 ratio, pc_soc CLK_HZ = 75 MHz (one sim clock =
  one 75 MHz cycle for the devices' time base as well).

Crossings left: DDR3 controller (LiteDRAM, ui_clk), pixel clocks, USB, Ethernet MII, x87 FPU.

### Verification (SYS75, sim)

| test | result |
|---|---|
| lockstep `DEFINES="CORE3 SYS75" tools/core3/reg_par.sh` (127 programs incl. newcore's ms_* / c3n_cyc) | **125 of 127 MATCH**: c2_orph_irq (same instruction 387735) and ms_lss_tf (newcore's known LSS single-step difference) - as newcore |
| `DEFINES="CORE3 SYS75" sim/fpu/regress.sh` | all PASS lines; INFO lines as newcore |
| sim/pic_race | PASS (20000 ops, 2793 interrupts, 0 errors) |
| BIOS + disk boot (`--quick-boot`) | PASS, same console text; 41,570,400 cycles (the BIOS's waits are in PIT ticks, now 62.9 cycles each instead of 41.9, so the count is not comparable with the 27.9 M of SYS59) |
| timekeeping (timer_chk: PIT ch0 mode 2 divisor 1193, RTC periodic rate 6, polled) | PIT 74,983-74,999 cycles per period (expected 74,989 = 1193 / 1.193182 MHz x 75 MHz); RTC 73,233-73,249 (expected 73,242 = 75 MHz / 1024) |
| SB16 DMA: sb_cpu, sb_cpu_noinvd, wolfdet | PASS |
| x87 across interrupts (before SYS75, bus75 bf4a250) | PASS |

### Access times: newcore (C3n2) vs bus75 vs SYS75 (sim, release defines)

Per access, loop cost subtracted. newcore / bus75: clk_sys cycles x 17.0 ns; SYS75: CPU cycles x 13.33 ns.

| access | newcore | bus75 | SYS75 |
|---|---|---|---|
| A0000 byte store | 68 ns | 66 ns | 55 ns |
| A0000 dword store | 136 | 134 | 111 |
| A0000 rep stosd (per dword) | 141 | 141 | 107 |
| A0000 rep movsd from RAM (per dword) | 143 | 141 | 107 |
| A0000 byte load | 581 | 604 | 297 |
| A0000 dword load | 944 | 1030 | 660 |
| in 40h (PIT) | 289 | 287 | 119 |
| in 3DAh (VGA status) | 400 | 388 | 217 |
| in 21h (PIC) | 459 | 117 | 119 |
| out 3D4h (VGA index) | 316 | 308 | 155 |
| out 21h (PIC) | 393 | 65 | 65 |
| L1 miss, L2 hit (pointer chase) | 27.2 CPU cycles, 362 ns | 16.0, 213 ns | 16.0, 213 ns |

(The SYS75 sim clocks the CPU at 20 ns against the DDR3 model's fixed 81.25 MHz, so DDR-miss times are not
comparable across the columns and are left out.)

### Build C3b3 (fpga/build/ck_C3b3, 9c5b020, `BUILD=release DEFINES="SYS75 CORE3 FPU_DIV=20"`, the build PC)

Timing met on every clock: WNS +0.025 ns, WHS +0.051 ns.

| clock | WNS | WHS |
|---|---|---|
| clk_cpu 75 MHz (CPU, memory system, devices) | +0.025 | +0.051 |
| clk_fpu 60 MHz (`FPU_DIV=20`, as newcore's builds since C3n3) | +0.681 | +0.062 |
| ui_clk (LiteDRAM) | +0.500 | +0.059 |
| inter-clock (datapath-only) | worst +1.491 (ui_clk -> clk_cpu) | |

Worst clk_cpu paths: sb16's mixer into its DSP multiply (`mx` / `out_r` -> `div1024_return0`, +0.025 .. +0.13 ns),
then c3_mem `e_n` -> `e_res` (+0.122). No device path needed restructuring for 13.333 ns. Utilization: 15,577
slices (98.3 %), 54,422 LUTs (85.8 %; C3b1 55,301), 118 BRAM tiles, 38 DSPs. CDC report: no clk_sys domain; fewer
entries than C3n2 (CDC-1 1219 vs 1445, CDC-13 212 vs 212, CDC-10 43 vs 52).

Earlier builds of this branch: C3b1 (bus75, 068f36e, SYS59 CORE3, FPU 66.7) met - board: 3DBench 66.6, TOPBENCH
227; C3b2 (bf4a250, the CDC fix, same defines) missed only clk_fpu (-0.187 ns at 66.7 MHz).

### Known gaps

- Not run on the board.
- The sb16 mixer path is the critical path at +0.025 ns; a register stage before its DSP would give margin.
- The debug monitor's memory counters (writes, stall, last_20) still come from the CORE3 taps (last CPU read
  address, L2-hit toggle), as in bus75.

### Board: C3b3 (SYS75, one 75 MHz clock) - 8 Dec

TOPBENCH **290** (C3n4 244, C3n2 235, core 2 T59f3 221), 3DBench **71.4** (C3n4 66.6, C3n2 62.5). Doom still hangs
(the doomfix branch is not in C3b3).

## Fix: Doom / DOS4GW hang

Board (C3d1, DEBUG_SNAP): Doom's DOS/4GW stopped dead at start - four snapshots 2.7 s apart identical: IP 001162b6
(16-bit PM, CS 0090, CPL 0, IF 1, not halted), the committed-transfer and interrupt counts frozen, a timer IRQ
pending and never taken (INTR 1, vector 08, c3_cross irq_hold 1). The instruction there is a RETF back to 0088:0489
(the stack holds it), right after `pop si; pop di; leave`.

### Cause

DOOM.EXE (DOS/16M "BW" image at file offset F2A4h, GDT image after the header): 0080 / 0088 / 0090 are DOS/4GW's
16-bit code segments, laid out back to back (0090: file 208B4h, limit 56Fh; base 115D50h on the board). The
function that hangs is 0090's last: `... lcall 0080:0AFC (sets an interrupt handler); add sp,6; mov ax,0; jmp $+3;
pop si; pop di; leave; retf` - the RETF at offset 566h, **9 bytes before the segment's limit**.

The fetch stops at the CS limit (the limit marker after the last line, cut at the limit). D1 decodes from a ring
of fewer than 12 bytes only once a marker is at the FIFO's head, and after such a short take it stops (`d1_stop`)
until a restart. For the page marker the instruction is made serializing (W restarts after it, the walk may bring
more bytes); for the limit marker nothing did that. So at offset 565h (11 bytes left) LEAVE was taken short, D1
stopped, LEAVE committed, the RETF was never decoded: no micro-op ever reached W again, and the pending interrupt
(taken only where an instruction commits) waited for ever - the board's state exactly. Any code in the last 11 bytes
of a code segment that is not a serializing instruction did this (real mode too: the last 11 bytes of a 64K CS).

Not the cause: the descriptors' accessed bits (RETF does not write them; the test below has them clear), the PIC /
`irq_hold` handshake (51d5feb is already in this base; the hang reproduces in simulation with no interrupt at all -
INTR 1 / hold 1 on the board is only an interrupt waiting for a commit).

### Fix (c3_decode, `(doomfix)`)

D2 registers that its instruction was taken short before the **limit** marker (`d2_lim`); once D2 holds it and it
is complete (`d2_L <= d2_cnt`, registers), `d1_stop` is cleared and D1 goes on with the rest of the ring - no byte
will come after the limit marker anyway, so there is nothing to restart for. The decoded micro-op is not touched.
(A first version made the instruction serializing and an incomplete one #GP(0) in D2, 061edae: it pushed the D2 ->
queue path to 13-14 levels and was replaced.) Left as it was: an instruction crossing the CS limit, or execution
running off its end, raises no #GP (D1 decodes the partial bytes / waits) - QEMU does not check it either.

### Tests

- New `tools/lockstep/directed/ms_cslim.S` (real; in reg_par's list by its directory): 16-bit code segments whose
  limit ends 9 bytes after a RETF (the Doom function, reached by a far CALL), exactly at a RETF, after a run of
  one-byte instructions, a loop (JMP / Jcc) inside the tail, a 32-bit segment's tail (RETFD), a JMP FAR as the last
  instruction; 16- and 32-bit callers, 16- and 32-bit stacks; the GDT rewritten each round with accessed bits clear.
  Base (2b111fb / 6118b01): stops at 0028:0028 (the RETF after LEAVE; "SHORT: 52 of 488 records"). Fixed: **MATCH**
  (61,549 cycles).
- `B=build2 tools/core3/reg_par.sh` on 1472c73 (newcore 6118b01 merged): **126 of 128 MATCH**; the two others are
  the known ones (c2_orph_irq; ms_lss_tf, which fails the same way on the unmodified base). c3n_tput 92,658 /
  c3n_tput2 130,670 cycles: unchanged.

### OOC (build PC, tools/ooc_core3_s5.tcl, 1472c73)

fetch 11, dec 12, agu 12, dmem 12, exec 13 (1), commit 13 (2), fpif 10, regs 7, mem 12; worst slack mem +1.619 -
the same as newcore's (build PC ooc_merge3, 24eb663: the exec / commit end points are the known ones, same slacks).

On newcore 4e1c617 (bus75, SYS75) merged (d4bb184): `remote_reg.sh` on the build PC with DEFINES="CORE3 SYS75": **126 of 128
MATCH** (the same two known ones; ms_cslim MATCH); OOC on d4bb184: the same as above.

### Board builds (build PC; DEBUG_SNAP record = branch doomfix_dbg: dbg 9a94480 a7ab78a on doomfix; not programmed)

| build | base | clk_cpu 75 MHz WNS / WHS | clk_fpu 60 MHz | clk_sys 58.8 MHz | slices | LUTs |
|---|---|---|---|---|---|---|
| **C3d4** (fpga/build/ck_C3d4) | d4bb184 (SYS75), doomfix_dbg a69cea2 | +0.105 / +0.050 | +0.039 / +0.071 | - (one clock) | 15,685 (99.0 %) | 55,945 |
| C3d3 (fpga/build/ck_C3d3) | 1472c73 (SYS59), doomfix_dbg 145150d | +0.104 / +0.026 | +0.235 / +0.048 | +0.402 / +0.022 | 15,802 (99.7 %) | 57,460 |

DEFINES `SYS75 CORE3 DEBUG_SNAP UART_KBD FPU_DIV=20` (C3d3: SYS59). Bitstreams: fpga/build/ck_C3d4/arty_pc.bit (the one
for the board), fpga/build/ck_C3d3/arty_pc.bit. Under bus75 the snapshot's PIC dwords come from `pic_dbg_m` (the
PIC is on clk_cpu) and its "hold" bit is 0 (no irq_hold handshake any more). ck_C3d2: stopped (FPU_DIV was not
passed: FPU at 66.7 MHz); its try_A_061edae/ is the superseded first fix variant.


### Board: C3d4 (SYS75 + Doom fix + DEBUG_SNAP) - 8 Dec

Doom runs (past the DOS/4GW banner into the game) - the CS-limit decode stop (doomfix 1472c73) was the hang.
`doom -timedemo demo3`: 3863 gametics in 3217 realtics = **42.0 fps** (C3d4: SYS75, FPU 60 MHz, DEBUG_SNAP).

## Quake (DOS, CWSDPMI) fails at startup (branch quake, 8 Dec)

Board (C3d4 / C3w2 old FPU 60 MHz, C3f2 FPU3N 75 MHz): `quake +timedemo demo1 +exec mode0.cfg -nosound -nocdaudio`
from DOSBench printed its start-up lines and hung after "Playing shareware version.", once returned to DOS; on C3w2
the banner read "Quake v0009009090.00" (printf "%4.2f" of 1.06). C3w2's capture (core3-work/runs/quake/board_q2,
decoded in q2_decode.txt) holds two runs: run 1 took #NM (CWSDPMI's lazy TS) at 1005425B (the `fldl` of the banner's
printf, _doprnt), then a NULL dereference #PF (EIP 1000743E, CR2 10000000 = the client base) and back to DOS; run 2
spent its last snapshots in the 61 MB page-touch loop of dos_getmaxlockedmem (10044D60-10044D7E: slow, not a hang).

### What Quake / CWSDPMI do

QUAKE.EXE is DJGPP COFF (.text at 10A8h, file offset 8A8h; linear = 10000000h + offset: CWSDPMI 0.90+ r1 maps the
client at 10000000h). CWSDPMI runs the client as a TSS task (`ljmp 0060:0`) and reflects every interrupt to real
mode (task switch back, PE / PG off, the real-mode handler, PM again, `ljmp` into the client: TS set each time); its
#NM handler (16-bit ring 0, 40A3h in CWSDPMI.EXE's image) is only `mov eax, cr0; and al, F3h; mov cr0, eax; iretd`
(no FNSAVE / FRSTOR). So the x87 state itself is never switched, but on every timer tick the core runs real-mode code
(CWSDPMI, DOS, BIOS) at linear addresses below A0000h - and Quake's code runs at 10000000h + 0 ... 5B200h.

### Cause: the BTB prefix alias (fa6c249, found on winfix for Windows 95)

The BTB set is linear bits 9:4 and the tag bits 22:10: a taken jump at linear X in low memory and Quake's code at
10000000h + X share an entry (bits 22:0 equal). When the alias's end offset falls on a prefix byte of a Quake
instruction, D1 took the prefix and the opcode from the predicted target; D2 saw the bad prediction and restarted at
`target - prefixes` - an unchecked restart into the low-memory code (real-mode DOS bytes run as client code). DJGPP's
x87 helpers are full of 66h-prefixed word moves next to FNSTCW / FLDCW (modfl, the rounding of _doprnt's digit loop),
so the "v0009009090.00" banner (wrong integer / fraction steps) and the NULL dereference fit: a few wrong instructions
executed silently. Which jump aliases which prefix depends on where DOS / CWSDPMI / TSRs sit and on what trained the
BTB last (the timer tick), hence intermittent. Core side (c3_decode), not the FPU: the old FPU path has it too.

Evidence: new directed test `tools/lockstep/directed/c3q_btb_hi.S` - a taken jz ending at linear 2849h is trained,
then a "client" routine at 10002840h (paged to 202840h) with DJGPP's modfl idiom (fnstcw / fwait / `mov ax,[ebp-4]`
with its 66h prefix at 10002849h / or / mov / fldcw / fld / frndint / fldcw / fistp), alternating 8 rounds.
The build PC, `DEFINES="CORE3 SYS75 FPU3N"` and `"CORE3 SYS75"` (old FPU):

| tree | c3q_btb_hi |
|---|---|
| fpu3n 73950cd + winfix 1da37e4 (no fa6c249) | DIVERGENCE at instruction 4240: eip rtl=289D (low memory) ref=1000284D |
| + fa6c249 (branch quake) | MATCH (4588 instructions), both FPU paths |

No #NM / TS / FNSAVE / FRSTOR or c3_fpu problem was found: the #NM path (decoded in D2 as C_EXC; CLTS / MOV CR0 /
task switches restart the front end) never hands the FPU a partial instruction, and x87_irq's lazy-switch passes
already cover FNSAVE / FRSTOR.

### Changes on branch quake

- Merged winfix 1da37e4 (DEBUG_SNAP tooling, tb options) and fa6c249 (the fix, c3_decode 14 lines).
- c3_decode (simulation only): `[c3 pfxbad]` - a bad prediction on a prefix whose restart differs from the pre-fix
  one (the cases fa6c249 changed).
- New directed test c3q_btb_hi.S (in reg_par's list by its directory).

### Tests

- Lockstep regression (remote_reg.sh on the build PC, DEFINES="CORE3 SYS75 FPU3N"): **130 of 132 MATCH**; the two others are
  the known c2_orph_irq and ms_lss_tf (baseline 126 of 128 + c3w_btb_alias / _pfx / _pfx_pg + c3d_exc_r0).
- `sim/fpu/regress.sh` with DEFINES="CORE3 SYS75 FPU3N" (build PC): every step PASS; store rounding edges 30 known UE
  differences (3 programs), transcendentals 2 of 2000 and edge cases 200 of 1722 outside 2 ulp (the baselines).

Board: ck_C3g1 (fix1 6569487 = fpu3n + winfix with fa6c249) - Quake starts (banner, start-up, the first level drawn):
the BTB prefix alias was the start-up failure. Then a second bug (below).

### Second bug: hard stall at FWAIT with CR0.NE = 0 (c3_fpu, `(quake)`)

C3g1 (core3-work/runs/winfix/board_g1, decoded in runs/quake/g1_decode.txt): after the first frame every snapshot
reads IP 1004ED71, transfers 0716F725 and 9018 interrupts unchanged, IF = 1, IRQ 0 pending (PIC IRR 01, INTR 1),
CR0 80000011h (NE = 0, TS = 0). 1004ED71 is the FWAIT of DJGPP's floor() (`fnstcw [ebp-4]; fwait; mov ax, [ebp-4];
and / or; fldcw; fld; frndint; fldcw`). Just before: IRQ 13 (vector 75h) at 10019FB9 - an x87 error, sent as IRQ 13
because NE = 0 - then DJGPP's IRQ 13 handler (4D7CCh: OUT F0h, EOI, the DPMI segment-limit trick that raises SIGFPE
later), the #NM at 10019FBF (TS from CWSDPMI's task switch), and the call of floor().

Cause: c3_fpu lets FWAIT go when the FPU has caught up **and ES = 0** (or nothing can be pending). With NE = 1 a
pending error becomes #MF; with NE = 0 nothing ever clears ES while W holds the FWAIT - interrupts are only taken
where an instruction commits, so not even the timer ran again. A 486 in a PC goes on (the IRQ 13 handler's OUT F0h
drives IGNNE#), core 2 waits for the FPU to be idle only, QEMU never stops on it. In both FPU paths (FPU3N and the
old FPU) and on fpu3c (c89052e): the CPU side's `go` (c3_fpu.v).

Fix: with NE = 0, FWAIT's `go` needs only the FPU to have caught up (`x_ok = ~x_es || ~ne` in go_n / go_s). The
IRQ 13 still goes out (fpu_irq13). The registered / direct (fpu3c C3_FPX_DIRECT) fpx modes both feed the same
snapshot, so the fix is the same for both.

Not found: why the x87 error happened at all. Quake masks all exceptions (MaskExceptions 458F0h: FNSTENV, OR 3Fh,
FLDENV; Sys_SetFPCW 45926h) and QEMU (the same image, `-d int`) raises no IRQ 13 in the whole timedemo. The stalled
frame's slot at [EBP-4] (floor's FNSTCW) reads 0000h in the snapshot's stack words (0x047F above it, the previous
call's CW (007Fh & F3FFh) | 0400h) - a control word of 0000h (all exceptions unmasked) would explain the error, but
whether that slot was really written with 0 is not proven. With the fix the board should no longer freeze: DJGPP's
handler then raises SIGFPE and Quake would exit with DJGPP's dump (EIP, x87 control / status words) - the next clue.
Directed tests of every candidate sequence MATCH QEMU (below).

Tests (build PC, DEFINES "CORE3 SYS75 FPU3N" and "CORE3 SYS75" = old FPU):

| test | before (fix1) | fixed |
|---|---|---|
| c3q_nm_floor (the board's exact sequence: NE = 0, TS, Quake 10019FB1h-FE2h with the #NM on FLDCW into CWSDPMI's handler (CLTS-like CR0 AND F3h, IRETD), then floor(); rounds 0-3 masked, 4-7 PM unmasked) | masked rounds MATCH (the FPU is not left busy after FNSTCW / the #NM); SHORT at floor's FWAIT in the first unmasked round - the board's state (fpu3c c89052e the same) | MATCH (both; fpu3c merged too) |
| c3q_fwait_ne0 (NE = 0, unmasked PE pending, FWAIT alone / after FNSTCW as floor() / twice, FNCLEX) | SHORT: stalls at the first FWAIT (both FPUs; fpu3c c89052e too) | MATCH (both FPUs; merged with fpu3c too) |
| c3q_fnstcw_ld (FNSTCW / FNSTSW m16 then overlapping 8/16/32-bit loads, offsets 0-7, Quake's addresses) | - | MATCH (both) |
| c3q_x87_p66 (66h FLDCW / FNSTCW / FNSTSW, FRNDINT / FISTP under each rounding control) | - | MATCH (both) |
| c3q_maskenv (MaskExceptions + Sys_SetFPCW, the RMW on the pending FNSTENV image) | - | MATCH (both) |

QEMU differences met on the way (not core bugs; the tests avoid them): C1 after an inexact result (QEMU leaves it 0);
FNSTENV's reserved upper halves (FFFFh on Intel and our FPU, 0 in QEMU); FLDCW unmasking an already set flag sets ES
(Intel, our FPU) - QEMU does not; FDIVP with an unmasked zero divide pops in QEMU, not on a 486 / our FPU.

More directed tests (all MATCH QEMU with FPU3N, the old FPU and quake merged with fpu3c c89052e, the direct fpx mode):
c3q_x87_flt (x87 loads / stores whose operand faults - #GP on a DS limit as DJGPP's SIGFPE trick sets it, #NM - and
are retried, sticky PE set), c3q_x87_pf (the same on absent pages: the store ABORT and the FPU's state restore,
page-crossing m64 / m80 / FNSTENV / FNSAVE images, FLDCW / FLD from absent pages). The x87 error's origin is still open.

### LOCK #UD committed instead of faulting (c3_decode `ud`, `(quake)`)

c3_decode's `ud` task set C_UD but kept U_OP / MEM / WR from the instruction's earlier decode; c3_exec raises #UD only
for C_UD with U_OP = 0, so a LOCK prefix on a non-RMW instruction after a full decode (step 3's `if(d2_lkb) ud;`,
e.g. F0 0B 00 `lock or ax, [bx+si]`) committed: on the board silently dropped / executed, in sim "NOT BUILT YET".
`ud` now clears U_OP, MEM, WR, SPW and FW. Test c3q_lock_ud (real mode: register / memory / MOV / NOP forms with LOCK,
valid LOCKs, o32): SHORT before, MATCH now.
(The full-system DOS boot sim that met it read zeros for most of the disk: +sd_bin loads 32 MB only, and the Quake
image's IO.SYS / COMMAND.COM / QUAKE.EXE lie at 92-214 MB - such runs need +sd_file.)

### Board instrumentation for the x87 error (DEBUG_SNAP)

- c3_dbg: a run-time freeze on a hardware interrupt (cfg[14]; board_run.py --freeze "vec=75,irq": the first IRQ 13
  under CWSDPMI) - the commit trail then holds the 2048 micro-ops before the error's interrupt.
- The trail's value of an x87 load micro-op is now its data (FLDCW / FLDENV / FRSTOR / FLD operands).
- Sim only: c3_fpx prints `[c3 ferr]` when ES rises (status, control, the last 8 starts / aborts with opcode, IP, data).
- tb_pc_soc: 64-bit cycle counters (+max_cycles past 2^31).

### The x87 error's cause: x87 pieces lost at a page end (c3_decode, `(quake)` 394c217)

Board proof: ck_C3q3 (`--freeze "vec=75,irq"`, runs/quake/board_q3irq) froze its commit trail at the first IRQ 13
(vector 75h, return EIP 10019FB9). The trail's end:
- 10019FA8 `fstpt [esp+14h]` commits ONE store micro-op, then "W restart serializing" at 10019FACh (the next
  instruction; the following call goes to floor() on a code page that needs a walk).
- floor(): `fnstcw [ebp-4]`, FWAIT, `mov ax, [ebp-4]` reads 0000h; FLDCW 0400h, FRNDINT, FLDCW [ebp-4] = 0000h.
- Back at 10019FB1 `fnstcw [esp+24h]`; `mov edx, [esp+24h]` reads ....4003h (an 80-bit value's exponent word).

D2 marks an instruction whose bytes end before an untranslated code page serializing (d2_pfm: W restarts after it,
so the next page is fetched again). The table path set U_SER on every micro-op it emitted; an x87 memory instruction
is one table micro-op per piece, so the first piece's commit restarted at the next instruction and the other pieces
were dropped. The FPU had already made all three store pieces: two stayed in the result FIFO and the next store-class
x87 instructions took them (floor's FNSTCW: 0000h, the mantissa; then 4003h, the exponent). floor() loaded CW 0000h -
all exceptions unmasked - and its FRNDINT raised PE: ES, IRQ 13 (NE = 0), then the FWAIT freeze (C3g1) or, with the
FWAIT fix, wrong FP results and a wild pointer (C3g3: #PF in D_PolysetDrawSpans8 at 1002DE96). Lost load pieces drop
a load the same way. Fix: U_SER only on the instruction's last micro-op (the microcode path already had UF_LAST).

Test c3q_x87_pgend (FSTP m80, FST m64, FLD m80 / m64, FNSTENV, FSAVE, FRSTOR, each ending at a page end with the next
page's TLB entry invalidated; FNSTCW / FNSTSW and results read back): DIVERGES before (the instruction's end record
lost) with FPU3N and the old FPU, MATCH after; MATCH on quake2 (fix3 + quake: fpu3c's direct fpx mode) too, with
c3q_nm_floor, c3q_fwait_ne0, c3q_x87_pf, c3q_x87_flt, c3q_lock_ud.

## Fix: Windows 95 after login - VMM "fatal exception 0E" and a hard stall (branch stallw)

After the VXDLDR fix Windows 95 reached the login screen, but after login the desktop never appeared (Mprexe "not
responding"). Two board runs on C3g3 then showed:

- a blue screen before login, "A fatal exception 0E has occurred at 0028:C0002473 in VXD VMM(01) + 00001473", after a
  nested VMM #PF at C000282C (CR2 780334DB);
- a hard stall: the core at 0117:00014371 (16-bit Win16 code, `66 64 A3 20 1A` = mov fs:[1A20h], eax). Nothing
  committed, and no interrupt was taken even though INTR = 1 and IF = 1.

### Cause: a mark inside an incomplete instruction (c3_decode `bad_now`, 6819934)

The VMM code (read from QEMU) is `C0002829 8B 75 30 mov esi,[ebp+30h]; C000282C 66 8C E1 mov cx,fs` and
`C0002471 8B 09 mov ecx,[ecx]; C0002473 E3 F3 jecxz`. Neither faulting instruction touches memory. In both faults
CR2 is a ring-3 msvcrt address (78000000h + ...).

- msvcrt code at 7800xxxxh aliases the VMM's code at C000xxxxh in the BTB: the tag is linear bits 22:4, so bits 31:23
  are ignored.
- A msvcrt jump's mark landed inside a VMM instruction: on the 8C at C000282D, or on the E3 at C0002473.
- The bytes after the mark were the predicted target's, and the target's page was not present. So the instruction was
  incomplete, and D2 made it a C_PFC (`pfc_now`).
- `bad_now` was off for incomplete instructions (`~pfc_now`), so the C_PFC went out. W then walked the code fetch's
  stopped page (`cm_lin`), which is the wrong-path target. The result was a #PF at the instruction with CR2 = the
  target, which matches both board faults exactly.
- A walk that succeeds while the fetch still cannot go on (for example a supervisor target reached from ring 3)
  restarts the same C_PFC for ever. Then nothing commits and no interrupt is taken, which is the stall's signature.

Fix: if an incomplete instruction has a mark on any byte it holds (`mk_have`, the bytes below `d2_cnt`), or on a
prefix (`d2_pbad`), the prediction was bad. A mark at the instruction's true end would make it complete. D2 now
restarts at the instruction with the BTB lines cleared, as it does for a complete instruction.

### C3_BTB_STRESS (simulation only, c3_mem)

A real alias needs code 8 MB apart, and the lockstep programs never have that. With `C3_BTB_STRESS` defined, F's lookup
ignores the BTB tag, so every entry of a set predicts in every 1 KB block. Stale or aliased predictions then land on
arbitrary bytes all the time, and they must stay invisible. The regression under
`DEFINES="CORE3 SYS75 FPU3N C3_BTB_STRESS"` found two more recovery bugs:

- x87 PT on every piece (3f19343). A predicted-taken x87 instruction of several pieces (fld m64 ...) carried PT on
  every piece. E saw a non-jump PT on the first piece and restarted at NXT, so the rest of the instruction was lost.
  D2's target queue was also popped once per piece (c3n_fpt). Fix: PT on the last piece only. This is the same class
  as the quake2 fix 394c217 (U_SER on the last micro-op only).
- DF after E's redirect (3dbe89c). D2 reloads its DF copy from EFLAGS at a flush. When E redirected on a
  predicted-taken STD / CLD (a non-jump PT), that micro-op was still in W, not committed, so later string instructions
  ran in the wrong direction (smc 2 / 3: rep outsw with DF = 1 stepped up). Fix: c3_commit flags E's redirect
  (`rs_dfw`), and D2 takes W's micro-op's DF (`w_df`).

### Board instrumentation (DEBUG_SNAP, c675c50)

A core that retires nothing takes no interrupt, so no freeze rule could fire on a hard stall. c3_dbg now also freezes
the trail in two cases:

- when nothing has committed for 2^26 clocks while the core is not halted (about 0.9 s at 75 MHz). Entry 0 is then
  "exception 0xff". cfg[15], the `--freeze nowd` term, turns this off.
- on cfg[24], the `--freeze now` term, at once. Entry 0 is then "exception 0xfe". With `--no-load` this dumps the trail
  of a running or stuck core.

### Tests

- c3w_btb_cpf_mid: the two VMM sites, with the marks on the 8C and on the E3 and the targets' page not present. Before
  the fix: #PF, then shutdown. Now: MATCH.
- c3w_btb_cpf_np: a non-jump PT into a not-present target page.

## Windows 95 normal mode to the desktop: C3h9 - C3h11 (branches picack, faultrs, rsucpf, 9 Dec)

Three fixes, one per board build (build PC / local, DEFINES `SYS75 CORE3 FPU3N DEBUG_SNAP UART_KBD`, BUILD=release).
The commit messages hold the details and the tests.

| build | commit | fix | clk_cpu 75 MHz WNS / WHS |
|---|---|---|---|
| C3h9 (fpga/build/ck_C3h9) | c29ed67 | picack: c3_commit delivers the vector the PIC acknowledges (`int_vec` in the take cycle, not the registered `int_v`). C3h8 left IR0 / IR1 in service under DISKTST (keyboard dead) | +0.065 / +0.011 |
| C3h10 (ck_C3h10) | c635aca | faultrs: far CALL / INT same-level accesses at CPL 3 are user accesses (ucode SUP bit, ROM word 96 bits). Test c3x_fault_restart (124 faults) | +0.062 / +0.020 |
| **C3h11** (ck_C3h11) | 9fd8ea7 | rsucpf: a code-TLB-miss walk (C_PFC) right after a microcoded walk restart undid the routine's committed GPRs: `rs_mc = U_MC \|\| (C_PFC && rsu_lv)`. KERNEL32 QT_Thunk's `66 CB` RETF lost 4 bytes of ESP - the GDI / Explorer #GP after login (C3h8 - C3h10). Test c3x_walk_refetch | +0.111 / +0.012 |

### Board: C3h11 - 9 Dec

- Windows 95 normal mode boots to the desktop; Explorer runs; Start > Restart works (C3h8 hung at "Please wait while
  your computer shuts down").
- Winamp plays 48 kHz stereo MP3 without skipping (core 2's best was 44 kHz mono).
- Quake (DOS) runs: `timedemo demo1` at 320x200 = **12.1 fps**.
- DISKTST / DISKTST 4 / DISKTST2 (IRQ14 reads and writes, READ / WRITE MULTIPLE, fast IRQ0): PASS; the keyboard stays
  alive.

MP3 synthesis loop (sim/fpu_bench/gen_mp3.py, Winamp's 24-instruction inner loop; 9fd8ea7, `SYS75 CORE3 FPU3N`):
2.2 cycles / instruction = **53 cycles per loop body** (x87 instructions alone: 20 x 2.54 = 51). Core 2's best was 50
cycles at a lower clock; a 486 about 180.

### Known, not fixed

- REP string I/O (REP INSW / OUTSW) takes interrupts only at the end of the whole string; core 2 and a 486 take them
  between iterations. Long REP INSW at high interrupt rates produces genuine spurious IR7s (DISKTST: 35 - 91 counted
  by its IR7 handler) - harmless with an IR7 handler, but the latency is not a 486's.

### Board: C3r1 (no DEBUG_SNAP) - 9 Dec

ck_C3r1: newcore 9380de3 (C3h11's RTL), `BUILD=release DEFINES="SYS75 CORE3 FPU3N UART_KBD"`, the build PC. WNS / WHS
+0.119 / +0.017 ns; 47,987 LUTs, 29,046 FFs, 122.5 BRAM, 14,749 slices (93.1 %) - against C3h11's 50,766 / 37,536 /
129 / 98.6 %. Loaded over JTAG with the VGA BIOS fix (vbeclr: a VBE mode set clears all 2 MB of video memory) flashed:
PC Player benchmark (640x480 VESA) shows clean status bars (before: leftover memory behind them on the second page).
## FPU3N phase 2 on the board: C3p1 (9 Dec)

ck_C3p1: fp2 44b9f6c (FPU3N phase 2, docs/CORE3_FPU.md "phase 2 RTL: as built") on newcore 9380de3, otherwise C3r1.
`BUILD=release DEFINES="SYS75 CORE3 FPU3N UART_KBD"`, the build PC. Gate on 44b9f6c: p2 model check 0 / 1,297,280, tb_p2pass,
tb_ex, --p2 replay (12,000 programs), regress.sh 13 / 13, run_x87irq PASS, reg_par 170 / 172 (the known two).

| | C3r1 | C3p1 |
|---|---|---|
| WNS / WHS | +0.119 / +0.017 ns | +0.183 / +0.028 ns |
| LUTs | 47,987 | 47,810 |
| FFs | 29,046 | 28,220 |
| c3_fpu (in place) | 10,078 LUTs | 9,735 |
| endpoints failing at 12.5 ns (80 MHz) | 435, worst -0.71 ns | 306, worst -0.65 ns |

The 80 MHz list on C3p1 (core3-work/runs/clk80/ends_C3p1.txt): DMA arbiter -> blitter / debug monitor (-0.65), the
Sound Blaster mixer multiply (-0.63) and FM output (-0.31), CPU I/O address -> device registers (SB -0.49, sector RAM
-0.31), the SD timeout (-0.38), FPU urom -> fcs / fds / fdp / fop / fip (-0.09 .. -0.32), the CPU's fetch -> D2
(-0.46), c3_mem tag -> e_got (-0.31) and smaller ones in c3_mem / c3_slow (<= 0.2), VGA font RAM (-0.15).

## 80 MHz: SYS80 (branch clk80, 9 Dec)

`SYS80` (with `SYS75`): the single clock at 80 MHz (pll_c VCO 1200 MHz / 15); SYS_HZ / CLK_HZ follow, so every device
time base scales (checked: every CLK_HZ-derived counter fits its register at 80 MHz). The SD clock is clk / 4 above
75 MHz (CLK4 in sd_host: 20 MHz at 80, within SD default speed; clk / 3 gave 26.7 MHz).

| build | RTL | WNS / WHS | LUTs | slices |
|---|---|---|---|---|
| C3k1 (trial) | C3p1 + SYS80 (0a76d6c) | +0.006 / +0.022 ns | 48,053 | 93.2 % |
| **C3k2** | + SD clk / 4 (07b9abd) | +0.026 / +0.024 ns | 47,890 | 93.7 % |

`BUILD=release DEFINES="SYS75 SYS80 CORE3 FPU3N UART_KBD"`, the build PC. Targeting 80 MHz closed the paths that a 75 MHz
build showed up to 0.65 ns short at 12.5 ns (C3p1's list above); the margin is thin, so further changes may need the
path fixes from that list.

Board (C3k1 / C3k2, 9 Dec), against 75 MHz:

| test | 75 MHz | 80 MHz | |
|---|---|---|---|
| TopBench | 289 | 310 | +7.3 % |
| 3DBench 1.0c | 71.4 | 75.2 fps | +5.3 % |
| Doom (Phil's Computer Lab build, max detail) | 38.1 | 40.79 fps | +7.1 % |
| Quake timedemo 320x200 | 12.1 | 13.1 fps | +8 % |

CrystalMark Retro (C3k1): CPU 32 / 32, Disk SR 87 RR 1 SW 58 RW 13, 2D Text 1 Square 99 Circle 44 Image 29, 3D
Title 86 Break 86. C3k2 with the driver reinstalled: All 15, CPU 32 / 32, Disk SR 93 RR 27 SW 62 RW 14, 2D Text 1
Square 103 Circle 46 Image 30, 3D Title 86 Break 86 (C3k1's RR 1 was the test running behind the VGA splash). C3k2 boots Windows; CrystalMark's CPU / disk tests run without dropping to the VGA splash once the
driver was reinstalled from C:\ARTYDRV (the registry had lost `minivdd` again after a switch to the standard VGA
adapter and back, from an old INF copy in WINDOWS\INF\OTHER - KNOWN_ISSUES, 22 Nov).

## 85 MHz: SYS85 (branch clk85, then mem; 9 Dec)

`SYS85` (with `SYS75`): pll_c VCO 850 MHz (x17 / 2) / 10 = 85.0 MHz; SD clock clk / 4 = 21.25 MHz. Trial C3k3 (C3k2's RTL
at 85 MHz): WNS -0.769 ns, 805 endpoints. Fixed (each an equivalent rewrite or a register stage, each with a test):
the SB mixer's multiply chain (three register steps; tb_sb16 mixer check), cpu_io's unmapped-port decode (registered
at address load; sim/cpu_io/tb_cpu_io_eq.v), the blitter's port-write acknowledge (constant), c3_mem's byte mask
(per-byte compares). Margin, after C3k4: ide_sd's read limit registered (run_sd_host.sh LIMREG run), debug_monitor
snoops the I/O bus one clock late (sim/debug_monitor/tb_dbgmon_eq.v).

Memory (memlat study, LITE_SIM): ddr3_lite_app's bank = line bits 9:7 ^ 12:10 ^ 18:16 (memcpy 1 MB apart -8.5 %,
copy to A0000 -2 %, the rest equal). A 4-entry write-data queue was tried (256 writes to one row 1,340 -> 521 ui in
tb_lite_rw / tb_lite_lat) and dropped: ~1 % in the full system, scanout reads waiting behind queued writes.

| build | RTL | WNS / WHS | LUTs | slices |
|---|---|---|---|---|
| C3k3 (trial) | C3k2 + SYS85 | -0.769 / +0.028 ns | | |
| C3k4 | clk85 6460930 (the four fixes) | +0.008 / +0.024 ns | 48,621 | 92.8 % |
| **C3k5** | mem c4f27d7 (+ margin fixes, bank mapping) | +0.001 / +0.050 ns | 48,473 | 93.8 % |

`BUILD=release DEFINES="SYS75 SYS85 CORE3 FPU3N UART_KBD"`, the build PC. Gate: reg_par 170 / 172 (the known two),
tb_sb16, tb_cpu_io_eq, run_sd_host.sh, tb_dbgmon_eq, tb_lite_rw (34,261 writes / 30,347 reads, 0 errors).

Board: C3k4 TopBench 325 (80 MHz: 310). C3k5 TopBench 325, Doom (Phil's Computer Lab, max detail) 42.66 fps (80 MHz:
40.79), 3DBench 1.0c 79.8 fps (80 MHz: 75.2), PC Player 18.2. The bank mapping shows no change on the board (TopBench and PC Player as C3k4): programs rarely copy between buffers a multiple of 16 KB apart, the case it fixes.

## 90 MHz trial: SYS90 (branch clk90; 10 Dec)

`SYS90` (with `SYS75`): pll_c VCO 900 MHz (x9) / 10 = 90.0 MHz; SD clock clk / 4 = 22.5 MHz. Sources: margin 9a11ac5
(C3k6: 85 MHz, WNS +0.038) + SYS90.

| build | placement | WNS / WHS | LUTs | slices |
|---|---|---|---|---|
| C3x1 | ExtraTimingOpt (default) | -0.038 / +0.016 ns (16 endpoints) | 48,701 | 94.2 % |
| C3x2 | AltSpreadLogic_high | -0.089 / +0.008 ns | | |
| C3x3 | ExtraPostPlacementOpt | -0.755 / +0.020 ns | | |

C3x1's failing groups (all within 38 ps): FPU urom -> stack top, dmem sq_n -> TLB t_ok, SB LED, mem s_a -> dmem
m_data, DMA arbiter -> arb / dma, fetch -> D2. Board (C3x1, bitstream written from the failing checkpoint, user's
test only): TopBench 341 (85 MHz: 325), Quake 14.5 fps (85 MHz: 13.8), 3DBench 1.0c 84.1 fps (85 MHz: 79.8).

## Clock defines: one of SYS75 / SYS80 / SYS85 / SYS90, on its own (11 Dec 2026)

Each clock is now one define: `DEFINES="CORE3 ... SYS90"` builds 90 MHz (before, it took `SYS75 SYS90`: SYS75 switched
the single clock on and SYS80 / 85 / 90 only changed its frequency). `hw/rtl/cpu/core3/c3_sysclk.vh` sets `SYS1CLK`
(one clock for the CPU, the memory system and the devices) from any of the four; pc_soc.v, arty_pc_top.v and the
tb_pc_soc benches test `SYS1CLK`, arty_pc_top.v picks the PLL and `SYS_HZ` from the one given. build_pc.tcl stops with
an error if two are given; a sim with two takes the fastest (old scripts' `SYS75 SYS90` still simulate 90 MHz).
Check: the preprocessed pc_soc.v, arty_pc_top.v and both tb_pc_soc.v are identical, old `SYS75 SYSnn` against new
`SYSnn`, for 75 / 80 / 85 / 90 and for no / SYS59 / SYS60 (verilator -E -P).

| Clock | DEFINES (with CORE3) |
|---|---|
| 75 MHz | `SYS75` |
| 80 MHz | `SYS80` |
| 85 MHz | `SYS85` |
| 90 MHz (the board's flash since 11 Dec 2026) | `SYS90` |
| 95 MHz (trial, the 100 MHz fallback: VCO 950 MHz = x19 / 2, / 10) | `SYS95` |
| 100 MHz (the SD clock is then 25.0 MHz; settings that met timing: "100 MHz: build settings that met timing" below) | `SYS100` |
| 100 MHz, the CPU on the DDR3 controller's clock | `SYS100 DDR1CLK` |

## CPU586: the Pentium personality, a build define (#65, 11 Dec 2026)

`DEFINES="CORE3 ... SYS90 CPU586"` builds core 3 as a P54C (spec: core3-work/runs/pentium_spec.md). Without the
define the RTL is today's 486: every touched file preprocesses (verilator -E -P) identically to newcore 3caf372
(core3-work/runs/p5/equiv.sh). build_pc.tcl prints `CPU: 486` or `CPU: Pentium (CPU586: ...)`.

- CPUID family 5 model 2 stepping C (EAX 052Ch, EDX 0131h: FPU TSC MSR CX8); EDX = 052Ch after reset.
- CR4: TSD only (other bits: #GP(0)). RDTSC: 64-bit counter in c3_commit, +1 every clock, read at D2 (high half
  latched with the low, no tear); CR4.TSD at CPL > 0: #GP(0). RDMSR / WRMSR: MSR 10h only, CPL 0.
- CMPXCHG8B m64: microcode, both halves loaded with write intent (SDB on a load) before anything is stored; ZF only;
  LOCK allowed; register form and /n != 1: #UD.
- Entered by a trampoline (an always-taken C_UBR from D2's table): ment() and ring -> d2_ent0 unchanged.
- The BIOS names the CPU from CPUID ("CPU 486" / "CPU Pentium"), one BIOS for both builds.
- Not done: debug-register breakpoints (D10), MMX (#66).

Tests: p5_cpuid / p5_cx8 / p5_tsd (lockstep against QEMU's family-5 CPU, lsrun.sh picks it for a CPU586 model),
p5_cr4 / p5_msr / p5_tsc / p5_cx8s (self-checking: QEMU differs, CPU_DIFFERENCES P5-1..6), p5_df_task / p5_idt_ro
(both builds); gen_rand --p5. 22 mutants (runs/p5/muts.py), all caught. Gate at SYS90: reg_par 181 / 183 (CPU586)
and 178 / 180 (486), with and without C3_JITTER, the known two (c2_orph_irq, ms_lss_tf); x87 jitter 50 / 50 both.

Build ck_P5a (`BUILD=release DEFINES="SYS90 CORE3 FPU3N UART_KBD CPU586"`): WNS 0.000 / WHS +0.018 at 90 MHz,
51,736 LUTs, 96.3 % slices (ck_T85c, an older tree: 52,330 / 96.9 %).
## 100 MHz work: SYS95 / SYS100 and DBGMON_LITE (branch sys100, 11-12 Dec 2026; spec core3-work/runs/sys100_spec.md S0 / S1)

`SYS95` (95.0 MHz: pll_c VCO 950 = x19 / 2, / 10) and `SYS100` (100 MHz: VCO 1000 = x10, / 10) join the clock
defines. Check (core3-work/runs/sys100/ident/pp.sh): verilator -E -P of arty_pc_top.v, every pc_soc.f source and both
tb_pc_soc.v for SYS75 / 80 / 85 / 90 / none / SYS59 / SYS60, release and debug define sets, newcore and p5 + CPU586:
identical before and after, stderr empty; SYS100's top is identical to the T100a trial's. ck_S100b (SYS100, newcore)
came out identical to T100a (WNS -0.910, 4,545 failing, 52,816 LUTs, 97.6 % slices).

`DBGMON_LITE` (build option, not in the release preset): the debug monitor keeps port E9h, POST codes, the 8042 /
port 92 / IDE command bytes, snapshot text and PROFILE; the heartbeat (counters, sampled addresses) and the I/O trace
go. dbgmon 315 -> 116 LUTs, 690 -> 134 FFs; the whole design -271 LUTs, -761 FFs, -123 slices (97.6 -> 96.9 %).
Tests: tb_dbgmon_eq -DLITE (every clock equal to newcore's monitor, trace off, FIFO filling) PASS, full monitor with
and without heartbeats PASS, five mutants caught (core3-work/runs/sys100/dbgmon/run.sh); BIOS tick test and disk test
at SYS100 PASS, consoles byte-identical to the full monitor's once its heartbeat lines are removed.

| build | DEFINES (release, + CORE3 FPU3N UART_KBD) | WNS | failing | TNS | WHS | LUTs | slices |
|---|---|---|---|---|---|---|---|
| ck_S100b | SYS100 | -0.910 | 4,545 | -1,488.6 | +0.052 | 52,816 | 15,475 (97.6 %) |
| ck_S100p | SYS100 CPU586 | -0.750 | 3,132 | -746.7 | +0.009 | 52,308 | 15,323 (96.7 %) |
| ck_S100c | SYS100 DBGMON_LITE | -0.723 | 3,015 | -796.3 | +0.016 | 52,545 | 15,352 (96.9 %) |
| ck_S100q | SYS100 CPU586 DBGMON_LITE | -0.871 | 3,941 | -1,211.4 | +0.009 | 52,037 | 15,253 (96.2 %) |
| ck_S100d (experiment) | SYS100 DBGMON_LITE NO_NE2000 | -0.798 | 2,794 | -705.5 | +0.034 | 51,700 | 15,222 (96.0 %) |
| ck_S100r (experiment) | SYS100 CPU586 DBGMON_LITE NO_NE2000 | -0.776 | 3,100 | -836.5 | +0.019 | 51,230 | 15,215 (96.0 %) |
| ck_S95a | SYS95 DBGMON_LITE | -0.148 | 202 | -12.5 | +0.027 | 52,678 | 15,348 (96.8 %) |
| ck_S95p | SYS95 CPU586 DBGMON_LITE | -0.157 | 130 | -7.4 | +0.022 | 52,109 | 15,287 (96.5 %) |

NE2000 stays in shipping builds (S100d / S100r only measure it). Placement noise between builds is about ±0.2 ns.

### S2 and the SYS95 fixes (12 Dec 2026)

Zero CPU cycles each (D5); V3 / V4 add the IDE / VGA-read clocks D4 accepted. Every fix has its own test and mutants
(the commit messages give the numbers); B1 / B5 / F1 / C5 also passed the CPU gate (pc_soc lockstep, SYS95 L2_CACHE
C3_JITTER C3_BTB_STRESS: reg_par 176 / 178 = the known c2_orph_irq / ms_lss_tf, x87_sys + wchain 50 / 50 with the
stall checker, 0 shadow errors; CPU586: 181 / 183, the same two); BIOS tick test and disk test at SYS100 PASS (S2 + B1).

- V4: avm_slice2 on the VGA's DDR3 master (gslice) and on mem_map's VGA window (vslice), SYS1CLK only.
- V1: OPL3 phase increment over operator steps 10-12 (still 14 clocks per operator), sample-identical.
- V3: 1F0h-1F7h through avalon_wait1r (inputs registered; a port read +1 clock).
- B1: ddr3_bridge S_L2CHK loads the cached line unconditionally.
- B5: blt2d keeps bytes-left-in-row as a register (no row_end subtract in front of last_dw).
- F1: five copies of fpu3n_ex's h_v for the operand selects.
- C5 (part): the decoder's microcode-entry select reads window bytes 0 / 1 / 3 from ring muxes of its own.

| build | tree | DEFINES (release, + CORE3 FPU3N UART_KBD DBGMON_LITE) | WNS | failing | TNS | WHS | LUTs | slices |
|---|---|---|---|---|---|---|---|---|
| ck_S95b | S2 | SYS95 | +0.004 | 0 | 0 | +0.015 | 52,645 | 96.7 % |
| ck_S95q | S2 | SYS95 CPU586 | -0.155 | 207 | -11.7 | +0.050 | 52,244 | 96.3 % |
| ck_S100e | S2 | SYS100 | -0.738 | 2,610 | -682.6 | +0.042 | 52,676 | 97.1 % |
| ck_S100s | S2 | SYS100 CPU586 | -0.719 | 3,396 | -760.2 | +0.046 | 52,259 | 96.5 % |
| ck_S95c | all | SYS95 | +0.003 | 0 | 0 | +0.024 | 52,022 | 96.2 % |
| ck_S95r | all | SYS95 CPU586 | 0.000 | 0 | 0 | +0.035 | 52,444 | 96.3 % |
| ck_S95d | all | SYS95, PLACE_DIRECTIVE=ExtraPostPlacementOpt | -0.017 | 6 | -0.03 | +0.024 | 51,919 | 94.3 % |
| ck_S95s | all | SYS95 CPU586, ExtraPostPlacementOpt | -0.428 | 870 | -129.6 | +0.007 | 52,052 | 92.6 % |
| ck_S100f | all | SYS100 | -0.305 | 642 | -64.0 | +0.004 | 52,123 | 96.8 % |
| ck_S100t | all | SYS100 CPU586 | -0.635 | 1,657 | -318.7 | +0.024 | 52,348 | 97.2 % |

SYS95 meets on both variants with the default placer directive (ExtraTimingOpt), with no margin; the D7 second
builds (another placer directive) miss, so SYS95 is not yet repeatable. What is left at 95 MHz: FPU ctl (top / urom ->
fcs / fop / fip / fdp: the s_go cone; the spec's F2 / F3 groups have 0 failing end points at 95), the dcache way tag
-> e_data / m_data (C3), cpu/mem t_pg / fp (C4), gslice -> gslice / dslice and darb -> blt in the worse placements.
Path tables: core3-work/runs/sys100/<build>/.

## 100 MHz: build settings that met timing (branch sys100r, 24-26 Dec 2026)

**Use these for a 100 MHz build with the Sound Blaster and the network card** (build ck_M100B4; Vivado 2025.2, xc7a100t-1):

```
make -C sim/pc_soc image ROM=bios          # build/rom.hex, build/cfg.hex (needs the BIOSes: make -C bios/sys, bios/vga)
mkdir -p build/pc && cd build/pc
BUILD=release PLACE_DIRECTIVE=ExtraTimingOpt PLACE_OVER=0.15 \
DEFINES="SYS100 DDR1CLK CORE3 FPU3N UART_KBD EXTBOARD AUDIO_I2S I2S_XSMT DBGMON_LITE" \
vivado -mode batch -source ../../hw/scripts/build_pc.tcl
```

The bitstream (arty_pc.bit) is only written when timing is met. ck_M100B4 ran with `set_param general.maxThreads 8` (in a
two-line script that then sources build_pc.tcl) and took 18 minutes on the build PC.

- `DDR1CLK`: the CPU, the devices and the DDR3 controller on one clock (LiteDRAM's PLL), without the asynchronous FIFOs
  between them: a DDR3 read is ~6 clocks shorter. Needs `SYS100`. Leave it out for the two-clock version.
- `PLACE_OVER` (ns): extra setup uncertainty on the CPU clock during placement only; it is taken off before routing.
- `EXTBOARD AUDIO_I2S I2S_XSMT` are this board's add-ons (the extension board, an I2S DAC with a mute pin): leave them out
  without that hardware. `NO_SB16` / `NO_NE2000` leave the cards out. `CD_AUDIO` adds CD audio (needs the
  Sound Blaster): ck_M100C3 below, repaired after the routing.

All builds of these sources (release, ExtraTimingOpt, the DEFINES above but for the column "options"):

| build | options | PLACE_OVER | WNS | failing | WHS | timing |
|---|---|---|---|---|---|---|
| ck_M100V | no DDR1CLK, NO_SB16 NO_NE2000 | 0.1 | -0.043 | 24 | +0.022 | missed |
| ck_M100U | no DDR1CLK, NO_SB16 NO_NE2000 | 0.2 | -0.005, repaired +0.001 | 0 | +0.020 | **met** after the repair |
| ck_M100A2 | no DDR1CLK, both cards | 0.2 | -0.263 | 106 | +0.032 | missed |
| **ck_M100A3** | no DDR1CLK, both cards | **0.1** | **+0.008** | 0 | +0.051 | **met** |
| ck_M100B3 | DDR1CLK, both cards | 0.05 | -0.266 | 57 | +0.013 | missed |
| ck_M100B1 | DDR1CLK, both cards | 0.1 | -0.099 | 77 | +0.051 | missed |
| **ck_M100B4** | DDR1CLK, both cards | **0.15** | **+0.015** | 0 | +0.038 | **met** |
| ck_M100B2 | DDR1CLK, both cards | 0.2 | -0.196 | 172 | +0.019 | missed |

| **ck_M100C3** | DDR1CLK CD_AUDIO, both cards | **0.15** | -0.114 (93), repaired **+0.028** | 0 | +0.007 | **met** after the repair |
| ck_M100C4 | DDR1CLK CD_AUDIO, both cards | 0.1 | -0.098 (100), repaired -0.074 | 71 | +0.044 | missed |
| ck_M100C5 | DDR1CLK CD_AUDIO, both cards | 0.2 | -0.020 | 6 | +0.033 | missed |
| ck_M100F1 / F2 | DDR1CLK CD_AUDIO FLOPPY, both cards | 0.15 / 0.1 | -0.325 / -0.419 | 430 / 276 | | missed |
| ck_M100G1 / G2 | same, 3,385 LUTs less (docs/LUT_AUDIT.md) | 0.15 / 0.1 | -0.301 / -0.392 | 338 / 431 | | missed |
| **ck_M100H1** | DDR1CLK CD_AUDIO FLOPPY, both cards | **0.15** | -0.002 (2), repaired **+0.005** | 0 | +0.009 | **met** after the repair |
| ck_M100K4 | DDR1CLK CD_AUDIO FLOPPY FDC, both cards | 0.10 | +0.007 | 0 | +0.018 | met, no repair (53,412 LUTs) |
| **ck_M100L2** | as K4 + the card reader fix (docs/FLOPPY.md) | **0.05** | -0.081 (51), repaired **+0.007** | 0 | +0.035 | **met** after the repair; BIOS 0.2.5 |
| ck_M100H2 | same | 0.2 | -0.039 | 26 | +0.017 | missed; the last-path repair made it worse |

(C3-C5: B4's sources + the CD drive's slow paths shortened in ide_sd.v, "sys100 C1"; before that, with CD_AUDIO, ck_M100C1
missed with 830 failing paths. ck_M100C3: 54,776 LUTs, 15,611 slices (98.5 %), 131 block RAMs.)

(H: G's sources + the CD's track lookup, range check and audio turn end, the disc menu's table tests and the OPL3 sum a clock
later, "sys100 G" in the sources. ck_M100H1: 51,785 LUTs, 15,331 slices (96.7 %), 132.5 block RAMs, 49 DSPs; needs BIOS v0.2.4
for the floppy. LUTs alone (G) did not bring the timing, the shorter paths did. ck_M100C3 has two CD bugs these sources fix:
CD audio beside the disk, images of 1 GiB and more.)

(U / V: round 7 sources; A2 / A3: round 8, a few critical paths shorter; B1-B4: A3's + DDR1CLK and the L2 double-read fix.)

**A setting does not carry over to other sources.** The FPGA is ~97 % full (ck_M100B4: 53,149 LUTs, 15,427 of 15,850
slices, 125.5 of 135 block RAMs) and there is no margin, so the result depends on the placement: 0.1 met without DDR1CLK and
missed with it. After any change to the sources, defines or Vivado version, build with PLACE_OVER 0.1, 0.15, 0.2 and 0.05 and
take one that meets. A miss of a few ps can be repaired after the routing (ck_M100U): open post_route.dcp, run
`phys_opt_design -directive AggressiveExplore` (then AlternateReplication, AggressiveFanoutOpt), check setup, hold and
report_route_status, and write the bitstream from that: hw/scripts/repair_timing.tcl (writes loop_best.dcp). It took
ck_M100C3 from -0.114 to one path at -0.001; hw/scripts/repair_last_path.tcl then rerouted that path's wires alone for the
shortest delay (loop3_met.dcp, +0.028). It did little for ck_M100C4 (-0.098) and B2 (-0.196). If all four miss,
shorten the worst paths instead of trying more settings.

Checked for ck_M100B4: 0 failing setup / hold paths, all nets routed, no unconstrained internal paths, the two FIFOs of the
DDR3 bridge timed at the full 10 ns; lockstep regression 186 of 188 (the known two: ms_lss_tf, c2_orph_irq) with LiteDRAM's
controller and with C3_JITTER C3_BTB_STRESS; x87 interrupt test; bridge data and reset tests. On the board since 26 Dec 2026:
Windows 95, the network and the benchmarks run (docs/PERFORMANCE.md). Simulations with `DDR1CLK` need one clock for clk and ui_clk (the tb_pc_soc benches do it).
