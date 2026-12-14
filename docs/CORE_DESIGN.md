# Our x86 core: design (phases 2 and 3 of docs/CORE_PLAN.md)

> History: the design of core 1 (`hw/rtl/cpu/core/cpu_core.v`, `OWN_CORE`), 17 Nov 2026. Core 1 was replaced by
> core 2 (docs/CORE2_DESIGN.md) and removed with ao486 on 1 Dec 2026 (docs/AO486_REMOVAL.md); its ALU, decoder,
> mul/div and I/O modules (`hw/rtl/cpu/core/`) are still used by core 2. Files, patches and build options named here
> may no longer exist.

Phase 1 (our memory unit, `hw/rtl/cpu/cpu_memory.v`) left ao486's pipeline: decode,
microcode, read, execute and write stages, ~18k LUTs, its instruction semantics expressed in
ao486's microcode command files. Swapping pieces of that pipeline does not get us forwarding
or our own code, so phases 2 and 3 are one new core, `hw/rtl/cpu/core/`, selected by
`OWN_CORE`, built and checked in steps while ao486's pipeline keeps running Windows.

## Interfaces it keeps

- **Memory**: `cpu_memory` as it is (read / write / check / flush requests, the prefetch FIFO,
  page-fault CR2 + error codes). The fast-hit and posted-write behaviour carry over.
- **I/O**: ao486's `avalon_io` port protocol (IN/OUT, waits for `dcache_busy`).
- **Interrupts**: `interrupt_do` / `interrupt_vector` / `interrupt_done` from the PIC, NMI none.
- **FPU**: `hw/rtl/fpu` (ours) through the same command / operand interface ao486's execute
  stage uses today.
- **Debug / checker**: the retire trace (`+rtrace`): EIP, CS, EFLAGS, the GPRs and selectors
  after every instruction.

## Pipeline

| Stage | Work | Notes |
|---|---|---|
| F | take bytes from the prefetch FIFO into a 16-byte queue | the FIFO already carries code faults (limit, #PF) |
| D | prefixes + opcode + ModR/M + SIB + displacement + immediate in one cycle from the queue; instruction length; selects a hardwired operation or a microcode entry | no cycle per prefix (ao486: +1 per prefix byte) |
| A | register read (with forwarding from X and W), effective address, segment base + limit check | 3-input adder: base + index*scale + disp, then + segment base |
| M | memory read through `cpu_memory` (fast hit: 2 cycles); stalls on a miss | stores are issued at W through the posted-write path |
| X | ALU / shift / mul-div / flags; branch resolution | results forward to A |
| W | register / flags / segment write, memory write, exceptions taken here (precise: everything younger is flushed) | |

Forwarding: an instruction that needs the result of the one just ahead gets it from X (and
from W) without waiting - the main gain over ao486 (dependent ops 2.5-2.8 cycles today).

Simple instructions (MOV, ALU r/m, INC/DEC, LEA, PUSH/POP, Jcc, CALL/RET near, shifts,
MOVZX/MOVSX, TEST, CMP, SETcc, XCHG, CBW/CWD, CLC/STC/CMC/CLD/STD, NOP) are single
micro-ops issued straight from D. Everything else runs a short microcode sequence of the
same micro-ops through the same pipeline (string ops, ENTER/LEAVE, PUSHA/POPA, MUL/DIV
iterations, far CALL/JMP/RET, INT/IRET, segment loads with descriptor checks, task switch,
CPUID-less 486 system instructions, BCD adjusts, LOOP, BOUND, XLAT, ...).

## Build-up (each step: the lockstep checker on the modes it covers)

1. Real mode and 32-bit protected mode with flat segments, the simple instructions, no
   exceptions: `gen_rand --mode real / pm32` (minus the generator's system blocks).
2. All integer instructions incl. string ops, MUL/DIV, BCD, bit ops: the full pm32 / real
   modes.
3. Paging and page faults through `cpu_memory`: pm32p.
4. Exceptions, INT n, IRET, segment loads with descriptor checks, far transfers: sys.
5. Interrupts, I/O, HLT, V86 mode, task switches, debug registers: the BIOS boot and the
   FreeDOS / Windows boots in simulation, then the board.
6. The FPU interface: sim/fpu/regress.sh.

Until step 5 the core runs only in simulation; the board keeps ao486's pipeline with our
memory unit (checkpoints G and later).

## Area (17 Nov 2026, first full build)

The first build with our core (`L2_CACHE OWN_CORE`) needs ~66k LUTs (104 % of the device;
G3: 57.2k). Measured out of context (LUT cells, `NO_FPU`, our memory unit included):

| Variant | LUT cells |
|---|---|
| baseline | 32,579 |
| memory address = 0 (all address arithmetic gone) | 29,675 (-2.9k) |
| write data = 0 | 31,374 (-1.2k) |
| both | 27,769 (-4.8k) |
| instruction queue shifted by a constant | 30,652 (-1.9k) |
| one shared base + offset adder (extra cycle per access) | 32,279 (-0.3k: reverted) |

Parts alone: decode 1,563, ALU 3,498, mul/div 875 (+4 DSP, after merging its two 64x64
multipliers into one 33x33), I/O 267. The rest - about 16k - is the execution state machine:
every register, the memory offset and the write data are assigned from dozens of states,
each with its own adders (`(r[4] + 12) & smask`, `spsub(...)`, frame offsets ...) and wide
multiplexers. Sharing the final adder does not help; the offset expressions are the cost.
The fix is structural: a small datapath - an address unit with a few operand selects (base
register / ESP / EBP / frame pointer, displacement or a scaled item index, one adder, the
stack mask), one result bus, one register write port - with the states only choosing
selects. That is also the shape the pipelined core needs. Until then: `NO_FPU` builds
(the FPU is ~18-21k) put our core on the board for testing.
