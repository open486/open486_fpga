# CPU differences: our core (core 2) vs a real 486

Every difference the lockstep checker (`tools/lockstep/`, docs/CORE_PLAN.md phase 0) finds
between the RTL and the reference (QEMU `-cpu 486`) is listed here: what it is, whether it
is a bug or an accepted difference, and what it means for software - in particular for the
**BIOS** (ours, `bios/sys`), which sees the CPU straight out of reset. Entries found on ao486 (the CPU until
1 Dec 2026) say so.

Status: **accepted** = tolerated by the checker (a named rule in `compare.py`), **fixed**,
**open** (a bug to fix), **reference** (QEMU, not the RTL, is off).

## Reset state

| # | What | ours (core 2) | 486 / QEMU | Status | BIOS notes |
|---|---|---|---|---|---|
| R1 | CR0 after reset | 00000010h (CD = NW = 0: caches on) | 60000010h (CD = NW = 1: caches off until the BIOS enables them) | accepted (`cr0-reset`) | A BIOS written for a real 486 clears CD/NW itself; ours does not have to, but must not rely on the caches being off during POST (e.g. while sizing memory or probing ROMs with the cache on, writes to ROM/MMIO addresses are still write-through). |
| R2 | EDX after reset (CPU signature, family/model/stepping) | 00000480h (family 4, model 8: a 486DX4) | 00000480h for `-cpu 486` | no difference since 23 Nov 2026 (before, ao486 and core 2 reported 0000045Bh and QEMU was run with `-cpu 486,model=5,stepping=11`) | The BIOS (and some programs) identify the CPU from this. Core 2 has CPUID (EFLAGS.ID toggles) and reports the same signature in CPUID 1's EAX. A core 3 `CPU586` build (a P54C, pentium_spec.md) reports 0000052Ch, and lockstep runs it against QEMU's `-cpu 486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de`, which reports the same. |

## Instructions

| # | What | Status | Notes |
|---|---|---|---|
| I1 | ao486: `MOV AL/AX/EAX, [moffs]` and `MOV [moffs], AL/AX/EAX` (A0-A3) waited for an unrelated register: the address's low byte was decoded as a ModR/M byte | fixed (ao486 patch 0023; ao486 removed 1 Dec 2026) | performance only, results were right |
| I2 | FCOMP m64 sets C0 wrongly in some cases (`fpu_programs --programs 2000 --seed 7`, program 1098) | open | docs/KNOWN_ISSUES.md |
| I3 | `PUSH sreg` with 32-bit operand size: ao486 wrote only the 16-bit selector (the upper half of the stack slot kept its old contents); QEMU writes it zero-extended, and so does core 2 (a 32-bit store of the selector) | accepted (both allowed by Intel); no difference on core 2 | Intel: either is possible; the generator pre-clears the slot |
| I4 | `LAR r32`: bits 19:16 of the result - core 2 (as ao486) returns the descriptor's limit 19:16 (mask `00FFFF00h`), QEMU 0 | accepted (`lar-undefined-bits`) | Intel documents the mask as `00FxFF00h` (x undefined). Real 486s return the limit bits and **Windows 95's VMM depends on it** (VMM c003b80d, `LAR EDX, DI`). Core 3 masked them like QEMU until lar4 (found by the w95diff record / replay against core 2); since the QEMU compare accepts both, `c3x_lar486.S` checks the 486 value with `# lockstep-expect:` lines (compare.py `--expect`) |
| I5 | x87 FPREM / FPREM1 with a result in the denormal range and UE unmasked: the host x87 raises the underflow exception (UE, ES); our FPU never reports UE for FPREM / FPREM1 (it delivers the exact denormal remainder, as with UE masked). Found 23 Nov 2026 by an FPREM-focused random test against the host (4000 programs, FLDCW with UE / DE unmasked: 165 mismatching instructions, all with UE unmasked and a denormal or near-denormal operand; identical before and after the FPU area work). With UE masked all results match | open | Software that unmasks UE is rare (Windows 95 / OpenGL mask everything). The fix is small since FPREM runs in fpu_arith: issue it without forcing UE masked (`ar_kcw`) and merge the core's UE / wrapped exponent like the arithmetic ops - to be checked against the host for the unmasked result format |

## Core 3: where it followed QEMU instead of a 486 (lar4, 8 Dec 2026)

Core 3 was checked against QEMU, so it could copy QEMU's choices where QEMU differs from a 486 and compare.py accepts
the difference (or QEMU's own choice is never compared). Found by the w95diff record / replay (core 2 recorded, core 3
replayed: LAR) and a core 2 / core 3 audit after it. The directed tests check the 486 value with `# lockstep-expect:`
lines (compare.py `--expect`) where QEMU differs.

| # | What | Core 3 before | Now (a 486, core 2) | Test |
|---|---|---|---|---|
| Q1 | `LAR r32` bits 19:16 | 0 (mask 00F0FF00h, as QEMU) | the descriptor's limit 19:16 (00FFFF00h); Windows 95's VMM uses them (c003b80d) | `c3x_lar486.S` |
| Q2 | the accessed bit of CS / SS descriptors | set only by data-segment loads | set by far JMP / CALL (direct, call gates, the inner SS), RETF / IRET (CS, the outer SS), interrupts (CS, the inner SS), the task switch's CS. QEMU leaves it clear on a far JMP's CS and a RETF's outer SS | `c3x_accbit.S` |
| Q3 | INT3 (CC) / INTO (CE) in V86 mode, IOPL < 3 | #GP(0) like INT n | through the IDT (only INT n, CD, is IOPL-sensitive; QEMU agrees) | `c3x_v86int3.S` |
| Q4 | DIV / IDIV flags (undefined) | unchanged (as QEMU: a Cyrix to the 5/2 test) | OF SF ZF AF PF set, CF clear | `c3x_divflags.S` |

Not changed (audit, lower impact): XADD m, r is a load then a store (a #PF on its read reports W/R = 0; core 2: RMW,
W/R = 1); AAD's undefined OF / AF / CF are 0 (core 2: those of the 8-bit add); MOV to / from CR1, CR4-7 is #UD in
core 3 (core 2: reads 0, writes ignored); an outer RETF / IRET clears a null DS / ES selector with RPL != 0 to 0000
(QEMU's rule; core 2 keeps it). ARPL: core 3 has it (486); core 2 raises #UD (core 2's gap).

## CPU586 builds: where QEMU's family-5 CPU differs from a P54C (11 Dec 2026)

QEMU runs as `-cpu 486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de` for a `CPU586` model (lsrun.sh).
Where it is not a P54C, the tests are self-checking (tools/lockstep/directed/p5_cr4 / p5_msr / p5_tsc / p5_cx8s) or
accept QEMU's value:

| # | What | Our core (a P54C) | QEMU | Handling |
|---|---|---|---|---|
| P5-1 | CPUID 1 EBX / ECX | 0 / 0 | 800h (CLFLUSH line size) / bit 31 (hypervisor) | `lockstep-accept` in p5_cpuid.S |
| P5-2 | MOV CR4 with bits other than TSD | #GP(0) | accepts bits 0-8 and 10; bit 11 hangs QEMU | p5_cr4.S, self-checking |
| P5-3 | RDMSR / WRMSR of an index other than 10h | #GP(0) | 0 / ignored, no fault | p5_msr.S, self-checking |
| P5-4 | CMPXCHG8B on a page it may not write | faults before anything is written: both halves are loaded with write intent (W/R = 1 in the error code, CR2 = the first bad page) | reads first, faults on the store (W/R = 0 when the read faults) | p5_cx8s.S, self-checking; gen_rand keeps CMPXCHG8B to one page |
| P5-5 | CMPXCHG8B with a 66 prefix | ignored (8 bytes), as a Pentium | #UD | p5_cx8s.S; gen_rand does not emit it |
| P5-6 | RDTSC / RDMSR 10h values | our clock count | QEMU's | compare.py `tsc-value`: EAX / EDX after them not compared |

## Paging and exceptions

| # | What | Status | Notes |
|---|---|---|---|
| P1 | #PF error code for a read-modify-write (`ADD [m], r`, `INC [m]`, ...) that faults on its read: the RTL reports W/R = 1, QEMU 0 | reference (`pf-errcode-rmw`) | The RMW read is checked with write intent (`tlbread_rmw` into our TLB, `cpu_tlb.v`; ao486's TLB did the same), as a 486 does: the destination's write permission is checked before anything is written. QEMU does a plain load first. **Keep W/R = 1 in our core**: an OS uses the bit to tell write faults (copy-on-write, dirty tracking) from reads. Consequence (found on ao486): on a read-only page, the faulting RMW leaves the PTE's Accessed bit clear (no access was allowed), while QEMU sets it (its read half succeeded). The generated #PF handler sets A itself so the tests stay comparable. A RMW that crosses a page (`SUB word [404FFFh], DI`, low page read-only, high page not present) faults on the *low* page in ao486 (write check, P=1 W=1, CR2 = 404FFFh) and on the *high* page in QEMU (read, P=0, CR2 = 405000h); the generator keeps RMW operands off page boundaries. |
| P2 | Core 2, real mode: the IDT limit is not checked. `LIDT` with limit 0, then `INT 3`, fetches the vector from IDT base + 12 instead of raising #GP -> #DF -> shutdown (a real 486, and ao486, reset the machine: `sim/triple_test`). Protected mode checks the limit (`sim/triple_test/triple_pm.S` shuts down, 22 Nov 2026). **Fixed 24 Nov 2026** (task 25): the real-mode event's IVT load checks vector * 4 + 3 against the limit (#GP, then #DF, then shutdown); `sim/triple_test/triple.S` resets on core 2, `tools/lockstep/directed/c25_rmidt.S` matches QEMU | fixed (not yet on the board) | Only software that resets the PC this way in real mode is affected (some DOS programs / memory managers reboot with LIDT 0 + INT; Windows 95 restarts from protected mode). The BIOS must not rely on it. |
| P4 | Core 2: `FWAIT` / `WAIT` (9B) with CR0.MP = 1 and CR0.TS = 1 does not raise #NM; it just waits for the FPU (the #NM comes at the next ESC instruction). A 486 raises #NM on the WAIT. Only ESC opcodes check EM / TS (`esc_nm` in cpu_core2.v requires `w_fn == 0`). Found by `tools/lockstep/gen/x87_irq.py` (v4 passes: IRQ 0 sets TS right before an FWAIT, 23 Nov 2026) | fixed 23 Nov 2026: `esc_nm` raises #NM on WAIT (w_fn 1) iff MP and TS (EM does not matter for WAIT); test `c2_sysacc.S` | Windows 95 runs with MP = 1 and lazy FPU switching. A thread's FWAIT runs on the previous owner's x87 state, so with all exceptions masked nothing changes. With an unmasked pending exception of the other thread it could raise #MF in the wrong thread. Results of x87 code are not affected (x87_irq: 0 mismatches) |
| P3 | Core 2: INVD and WBINVD (0F 08 / 0F 09) are no-ops (CPL 0; #GP(0) from CPL > 0). Before 22 Nov 2026 they raised #UD. The L1 data cache is write-through (nothing to write back), but INVD does not drop lines either: data a DMA transfer wrote into memory the CPU had cached stays stale until the line is replaced | accepted for now | No DMA snooping in L1. Affects only reading DMA-written buffers that were cached before (SB recording; there is no floppy). To do properly: invddata through cpu_memory |

## Task switches (core 2, 22 Nov 2026)

Hardware task switching (far JMP / CALL to a TSS or a task gate, INT n / exceptions / interrupts through an IDT task
gate, IRET with NT) is implemented for **32-bit TSSs** (type 9 / B). Directed tests `c2_task.S`, `c2_task2.S`,
`c2_task3.S` match QEMU. Where it differs from a 486 or from QEMU:

| # | What | Status | Notes |
|---|---|---|---|
| T1 | 16-bit TSS (type 1 / 3), as the target or as the current task's TSS: #GP(selector) instead of a 286 task switch | open (not implemented) | No known DOS extender / Windows path uses 286 TSSs. A direct JMP / CALL to a type-1 TSS goes the call-gate way and gets #GP(sel) too. |
| T2 | The TSS's debug trap bit (T, offset 64h) is ignored | open | no #DB after the switch (core 2 has no debug traps from DR7 either) |
| T3 | A fault after the switch has committed (the new task's LDT / CS / SS / DS ... checks, its error-code push): the return address pushed is the **new task's EIP** (486) | reference | QEMU pushes the JMP / CALL's own EIP (its exception restarts the instruction's state). `c2_task3.S` drops that frame. |
| T4 | SS not present while loading the new task: #SS(sel) (486); a conforming CS: DPL <= RPL (486) | reference | QEMU raises #NP for SS and requires DPL = RPL for any CS |
| T5 | The order of the work: the new TSS's descriptor and EIP are read and checked first, then the old task is saved, then the rest of the new TSS is read (all with the old CR3), then CR3, LDTR, EFLAGS, the segment descriptors | accepted | A page fault reading the new TSS after the save is taken in the old task (the old TSS already written; the switch restarts cleanly). QEMU reads the whole new TSS first. |
| T6 | Segment registers not yet loaded when a fault hits the new task's segment loads hold the new selector with the **old** descriptor cache | accepted | QEMU: the selector with base / limit / attributes 0. Intel leaves it undefined; the fault handler reloads them. |
| T7 | The old TSS's busy bit is cleared from the cached TR descriptor (not re-read from the GDT); accessed bits of the new task's segment descriptors are set (QEMU does not) | accepted | |
| T8 | After the commit point a fault is not escalated to #DF (it belongs to the new task); before it the usual delivery rules apply (a fault in a switch started by an exception may give #DF) | accepted | |
| T9 | Descriptor reads for the new task's segments are made at the new CPL (as every core-2 segment load: user-mode page checks when paging and CPL 3) | fixed 23 Nov 2026: AM_DESC / AM_LIN accesses (GDT / LDT, IDT / IVT, TSS, accessed / busy bits) go to the memory unit as CPL 0 (`rd_sys` / `wr_sys`, a `_sys` bit through A / X / W and the read queue); only the call gate's parameter copy from the old stack keeps CPL (`u_usr`). Test `c2_sysacc.S` (GDT / IDT / TSS on supervisor pages, accesses from ring 3) | a real 486 makes them as supervisor accesses |

## Implementation choices of our core (not compared)

| What | Ours (core 2) | ao486 (until 1 Dec 2026) | QEMU (-cpu 486) |
|---|---|---|---|
| CPUID 0 | EAX 1, "GenuineIntel" | EAX 1, "GeniuneAO486" | "GenuineIntel" |
| CPUID 1 | EAX 0480h (486DX4; 045Bh before 23 Nov 2026), EBX 0, ECX 0, EDX 1 (FPU) | EAX 045Bh, EBX 00010000h, ECX 0, EDX 0 | its own feature bits |
| Debug registers | DR0-3, DR6, DR7 stored and read back (DR6 / DR7 reserved bits as a 486); **no breakpoint matching yet** (DR7 enables ignored); single-step (TF) traps since 5 Dec 2026 (core 2 had none until then - the line said "done", which was core 1) | breakpoints implemented | - |
| INVD / WBINVD | no-ops (write-through caches, nothing dirty) | | |
| DIV / IDIV flags (undefined) | OF SF ZF AF PF set, CF clear (86Box's Intel rule): the "5/2 test" sees an Intel 486, not a Cyrix (CrystalMark said "Cyrix Unknown CPU") | unchanged (looks like a Cyrix) | its own values |

## Not checkable against QEMU

| What | Why |
|---|---|
| Segment limit and type violations on data accesses (write through a code or read-only segment, offset beyond the limit, expand-down rules) | QEMU does not check them on ordinary accesses (only on selector loads): a 486 raises #GP / #SS (ao486 did), QEMU executes the access. Needs another reference emulator or directed tests. Selector *loads* (null, not present, RPL/DPL, beyond the GDT limit) are checked and compared. |
| The descriptor's accessed bit when IRET (and other return paths) load a selector whose descriptor has it clear | a 486 (and ao486, and core 2) sets it on every segment register load; QEMU does not on IRET. Seen via LAR in ring3 programs; the generator's descriptors have it set beforehand. A BIOS / OS never depends on QEMU's behaviour. |

## Not CPU differences (the checker tolerates them)

| What | Why |
|---|---|
| Values read with `IN` (`in-device-value`) | QEMU's PC devices are not ours (e.g. port 61h bit 4, the refresh toggle, flips in QEMU and not on the board). |
| EFLAGS.RF | set by QEMU while single-stepping a `rep` instruction; not architectural state a program sees. |
| `rep` iterations | core 2 retires a REP instruction once (its iterations redirect to the same EIP without retiring; ao486 retired each iteration with the next instruction's EIP), QEMU each iteration with the rep's own EIP; the checker compares the state before and after the whole instruction. |
| Undefined flags (`undefined-flags`) | per instruction, from the Intel 486 manual (`compare.py undef_flags`): AF after logic ops, SF/ZF/AF/PF after MUL/IMUL, all six after DIV/IDIV, OF (count > 1) and AF after shifts, OF/SF/AF/PF after BT*, BCD adjusts, BSF/BSR, SHLD/SHRD. The generator never lets a program consume them. |
| `iret-restores-undefined-flags` | an exception pushes EFLAGS including a still-undefined bit; IRET brings it back after the handler made the live flags agree. |
| QEMU's own x87 errors (`test-known-reference-error`) | a test lists the exact register values (`# lockstep-accept: FIELD RTL REF` in the source, or `TEST.accept` for a generated one; run.sh passes them as `compare.py --accept`); only those value pairs pass, nothing else. `c2_x87_pc0`: QEMU's softfloat misrounds at precision control 24 bits (277 of the 600 results wrong, FDIV / FSQRT and the directed rounding modes) - ours match exact rational arithmetic in all 600 (`tools/lockstep/gen/x87_pc_check.py`, 6 Dec 2026). `c2_x87_si8`: F2XM1 of an out-of-range operand (pi) - we leave it unchanged with PE, as a 486 (Norton SI 8 checks for this), QEMU returns the default NaN with IE. |

## Coverage so far

Measured on the CPUs of the time: ao486, ao486's core with parts of our memory unit (the `OWN_TLB` / `OWN_DCACHE` /
`OWN_ICACHE` / `OWN_MEMORY` rows) and core 1 (`OWN_CORE`). Those build defines, ao486 and core 1 are gone since
1 Dec 2026; core 2's lockstep results are in docs/CORE2_DESIGN.md.

| Program | Instructions compared | Result |
|---|---|---|
| `sim/cpu_bench/cpu_bench_pm.S` (real mode -> 32-bit PM, ALU, loads/stores, branches, call/ret, mul/div, string ops, segment loads, pushf/popf, IN) | 18,299 (59,259 steps) | match |
| `tools/lockstep/gen_rand.py --mode pm32`, seeds 1-30, 3000 random instructions each (ALU all forms, shifts/rotates, MUL/DIV, BCD, BT*, BSF/BSR, XADD/CMPXCHG/BSWAP, SETcc/LAHF/SAHF/PUSHF/POPF, Jcc, push/pop, SHLD/SHRD, rep string ops; memory checksums every 200) | ~94,000 each | all match |
| same, `--mode real` (16-bit addressing, 32-bit operands via prefixes), seeds 1-30 | ~93,000 each | all match |
| same, `--mode pm32p` (paging, CR0.WP, not-present / read-only pages, page-crossing accesses, #PF restart, INVLPG / CR3 flushes, A/D bits in the checksums), seeds 1-21 | ~371,000 each (~90 page faults each) | all match (after P1) |
| same, `--mode sys` (pm32p + #DE, #BR, INTO, INT3, INT n, #UD, selector loads into DS/ES/FS/GS/SS good and bad, LAR/LSL/VERR/VERW, LDS/LES/LFS/LGS, far CALL/JMP/RETF), seeds 1-12 | ~106,000 each | all match |
| **our TLB** (`DEFINES=OWN_TLB`, hw/rtl/cpu/cpu_tlb.v): pm32p 1-20, pm32 1-5, real 1-5, sys 1-12 | | all match |
| **our TLB + dcache** (`DEFINES="OWN_TLB OWN_DCACHE"`): pm32p 1-10, pm32 1-5, real 1-5, sys 1-6; plus SB, BIOS + disk boot, VGA/SVGA frames (identical), full FPU/CPU regression | | all match / pass |
| `--mode smc` (self-modifying code: RAM subroutines rewritten and called again), seeds 1-4 on ao486, 1-8 on ours | ~95,700 each | all match |
| **our TLB + dcache (fast hit) + icache** (`DEFINES="OWN_TLB OWN_DCACHE OWN_ICACHE"`): pm32p 1-10, pm32 1-5, real 1-5, sys 1-6, smc 1-8; SB, BIOS + disk boot, VGA/SVGA frames, full FPU/CPU regression | | all match / pass |
| **our whole memory unit** (`DEFINES=OWN_MEMORY`, hw/rtl/cpu/cpu_memory.v): pm32p 1-10, pm32 1-5, real 1-5, sys 1-6, smc 1-6; SB, triple fault, BIOS + disk boot, VGA/SVGA frames, full FPU/CPU regression | | all match / pass |
| `--mode ring3` (sys's exceptions and INT n run at CPL 3: TSS stack switch to ring 0, IRET to the outer level, DPL-3 gates, user pages), seeds 1-2 on ao486, 1-6 on ours | ~106,000 each (~300 ring changes) | all match |
| `--mode v86` (random real-mode code in V86 mode under a ring-0 monitor, IOPL 0: CLI/STI/PUSHF/POPF/INT n/IRET trap with #GP, the 9-dword V86 frame, IRETD back into V86, I/O bitmap allows all ports), seed 1 on ao486, 1-2 on ours | ~98,000 each (~145 traps) | all match |
| **core 1** (`DEFINES=OWN_CORE`, `cpu_core.v` with the units in hw/rtl/cpu/core; removed): real, pm32, pm32p, sys, smc, ring3, v86 as above | | all match |
| PUSHA/POPA, ENTER/LEAVE (levels 0-3), POP r/m, SALC, INS/OUTS (REP), on pm32 / real / pm32p / v86 / ring3, ao486 and ours | ~94,000-372,000 each | all match |
