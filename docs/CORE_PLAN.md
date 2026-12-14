# Our own x86 core: the plan (16 Nov 2026)

> History: the plan as written on 16 Nov 2026, while ao486's CPU ran the board. It was carried out - our memory unit
> (phase 1), then core 1 (docs/CORE_DESIGN.md), replaced by core 2 (docs/CORE2_DESIGN.md) - and ao486 was removed
> 1 Dec 2026 (docs/AO486_REMOVAL.md), so files, patches and build options (`OWN_*`) named here may no longer exist.

Goal: replace ao486's integer CPU with a core written here, faster and ours, without ever
losing a working Windows 95 board. The FPU (`hw/rtl/fpu`) and the SoC (memory bus, I/O,
interrupts, VGA, devices) are already ours and stay.

## Where we start from

ao486 after patches 0001-0023 (checkpoint E), in LUTs (Vivado, routed):

| Part | LUTs | What it is |
|---|---|---|
| decode + fetch + microcode | 1,900 | prefix/opcode/ModR/M decode, microcode sequencer |
| read stage | 3,270 | operand read, address calculation, segment checks |
| execute (without the FPU) | ~5,200 | ALU, shifts, mul/div, protected-mode checks |
| write stage | 6,350 | register/segment/flags writeback, far control transfers, task switch |
| memory unit | 7,060 | TLB 2,250, dcache 2,930, icache 760, prefetch, links |
| avalon_io, global regs, exceptions | 1,780 | |
| **integer core total** | **~25,500** | |
| FPU (ours, stays) | ~16,900 | |

The chip is at 92.5 % (58,665 / 63,400): about 4,700 LUTs free. A new core has to fit in
**~30k LUTs** and replace ao486's parts in place - it cannot be built next to it.

Measured (32-bit protected mode, `sim/cpu_bench` pm, cache hits): independent ALU ops
1.0 cycle, dependent ones 2.5-2.8 (no forwarding), loads 4.8, stores 3.5, taken jumps 7,
call/ret 9 (docs/PERFORMANCE.md).

## Target microarchitecture

A 486-style in-order 5-stage pipeline, one instruction per cycle for simple instructions:

| Stage | Work |
|---|---|
| F | prefetch queue, fed by the icache (16 bytes/line) |
| D1 | prefix + opcode + ModR/M/SIB decode in one cycle (no cycle per prefix), length, static branch prediction |
| D2 / AG | register read, effective address (base + index*scale + disp + segment base in one 3-input adder), limit check |
| EX / MEM | ALU; data cache and TLB looked up in parallel (virtually indexed, physically tagged: each way <= 4 KB, so the index is untranslated) |
| WB | register/flags write; forwarding EX->D2 and WB->D2; precise exceptions at this stage |

- Loads: 1 per cycle, load-to-use 1-2 cycles. Stores: through a small store buffer, 1 per
  cycle; loads check it (forward or wait).
- Complex instructions (far calls, task switches, string ops, INT/IRET, descriptor loads)
  run as microcode through the same pipeline, as on the real 486.
- Expected: about 1.3-1.8 cycles per instruction on typical code (ao486 today about 3).

## Phases - each one ends in a board checkpoint with Windows 95 working

**Phase 0 - the lockstep checker** (before any new RTL). Run the same test program on the
RTL (Verilator, `sim/pc_soc`) and on QEMU (`-cpu 486`, single-stepped through its gdb stub);
compare EIP, the general registers, segment selectors and EFLAGS after every instruction,
and every memory write. Undefined flags (AF after logic ops, flags after MUL/BSF/shifts by
more than 1, ...) are masked per instruction. Test programs:
- generated random instruction streams (real mode, 16/32-bit PM, paging with page faults,
  V86, interrupts/exceptions, task switches), like `tools/fpu_cpu_rom.py` does for the FPU;
- the existing ROM tests (`sim/cpu_smoke`, `sim/cpu_bench`, ...);
- first run it against ao486 as it is: that validates the checker and finds ao486's own
  remaining bugs (the FCOMP flag bug, the moffs dependency, the Restart hang may be in there).

**Phase 1 - our memory unit** (done: `hw/rtl/cpu/cpu_memory.v`, `OWN_MEMORY`, no ao486 code left in it), behind ao486's existing read / write / prefetch interfaces:
address stage, parallel TLB + dcache, store buffer, our own icache/prefetch. This alone
should bring most of the load/store gain, and removes ~7k LUTs of ao486.
The contract is docs/MEMORY_UNIT_SPEC.md (ao486's memory unit, port by port, with its bugs
B1-B19). Replaced one submodule at a time, each behind a define so ao486's stays available
for A/B runs of the checker:
  1. `hw/rtl/cpu/cpu_tlb.v` (`OWN_TLB`): TLB + page walks; 64 entries 4-way in LUT RAM
     (ao486: 32 fully associative + tree PLRU); fixes B5, B6.
  2. our dcache: no write-allocate, no dirty lines under write-through (B3, B4), snoop-free
     ordering with the write buffer; `dcache_busy` covering the bus write (B7).
  3. our icache (`hw/rtl/cpu/cpu_icache.v`, `OWN_ICACHE`; B13 fixed) - done; then the
     prefetcher / prefetch_control / prefetch FIFO (B1, B2, B14, B15).
  4. fast dcache hit (the TLB pre-reads the set with the untranslated index) - done:
     loads 4.7 -> 3.7 cycles behind the same ports (patch 0026).

**Phase 2 - our execute stage and register file with forwarding** (ALU, shifts, mul/div,
flags), still driven by ao486's decoder and microcode. Removes the dependency penalty.

**Phase 3 - our decoder, microcode and system instructions** (segment loads, far
transfers, INT/IRET, task switch, V86, paging control). After this no ao486 code is left
in the CPU; the BSD notice stays only as long as any ao486 code does.

Each phase: the lockstep checker on all generated programs, the existing simulation suite
(`sim/fpu/regress.sh`, BIOS + disk boot, VGA frames), then a checkpoint bitstream that has
to boot Windows 95, run the screen savers, Wolf3D, the network and CrystalMark on the board.

## Risks

- Verification is most of the work: x86's system behaviour (protected mode, V86, task
  switches, faults in the middle of instructions, `rep` restart, self-modifying code). The
  checker is what makes it tractable; without it, debugging means Windows boots.
- Space: the replacement must not be bigger than what it replaces (the FPU work freed the
  room we have now).
- Timing: 50 MHz with +0.1-0.2 ns slack today; the new pipeline has shorter stages, but the
  parallel TLB + cache stage and the forwarding muxes are the paths to watch.
- QEMU is not a 486 in every detail (undefined flags, some exception corner cases); the
  checker needs an allow-list for documented differences.
