# Core 2 cycle counts vs a real 486

Measured 24 Nov 2026 in simulation (`sim/pc_soc`, `DEFINES="OWN_CORE OWN_CORE2"`) with the cycle benchmark ROMs in
`sim/cpu_bench` (`cpu_bench_pm.S`, `cpu_bench_fpu.S`, `cpu_bench_mem.S`; `report.py` prints the table). Source tree:
C3s6 + #25. Cache hits unless noted. 486 figures are from Intel's 486 manual. 

Our core runs at 50 MHz, so a cycle
match is a 486DX-50; TopBench 173 puts the board around a fast 486DX2-66.


Rerun: `cd sim/pc_soc; DEFINES="OWN_CORE OWN_CORE2" make image ROM=cpu_smoke ROM_SRC=$PWD/../cpu_bench/cpu_bench_pm.S;
build/obj_dir/Vtb_pc_soc > log; python3 ../cpu_bench/report.py log ../cpu_bench/names_pm.txt` (same for `_fpu` / `_mem`).

> **Correction (24 Nov, later):** the benchmark runs only 20 iterations, so each figure includes the loop's cold first
> pass (instruction-cache misses). Steady state, from the `+c2cyc` trace: `mov r,[m]` **2.0** (not 2.5), `add r,[m]` 2.0,
> `mov [m],r` 2.7, `add [m],r` 5.0, `jmp short` 5.2, `rep movsb` 1.56 per byte (C10). A load costs exactly the two cycles it
> sits in stage A; fetch and X are not the limit.

## Integer, 32-bit protected mode (cycles per instruction)

| instruction | ours | 486 | |
|---|---|---|---|
| `add` / `mov` / `inc` / `nop` reg,reg | 0.7-1.2 | 1 | same or better (some pair up) |
| `lea r,[r+r*2+d]` | 0.8 | 1-2 | better |
| `mov r,[m]` (load) | 2.5 | 1 | **slower** |
| `mov [m],r` (store) | 2.6 | 1 | **slower** |
| `add r,[m]` | 2.0 | 2 | same |
| `add [m],r` (read-modify-write) | 4.9 | 3 | slower |
| `push` / `pop` pair | 2.3 | 1 / 4 | about the same |
| `call` + `ret` | 4.1 | 8 (with the jump) | better |
| `jmp short` | 3.5-5.0 | 3 | **slower** |
| `cmp` + `jcc` not taken / taken | 1.1 / 1.8-2.1 | 1 / 3 | better when taken |
| `shl r,imm` / `shl r,cl` | 1.3 / 0.9 | 2 / 3 | better |
| `movzx` | 0.9 | 3 | better |
| `xchg r,r` | 2.6 | 3 | about the same |
| `imul` / `mul r32` | 5.4 | 13-42 | much better |
| `div r32` | 73 | 40 | **much slower** |
| `lodsb` | 4.5 | 5 | about the same |
| `rep movsd` (per dword) | 6.3 | 3 | **slower** |
| `rep stosd` (per dword) | 3.3 | 4 | better |
| `rep movsb` (per byte) | 6.1, **1.6** with C10 (in the tree, not yet on the board) | 3 | slower, then better |
| `mov ds,r16` (protected mode) | 8.5 | 9 | about the same |
| `pushf` / `popf` | 4.7 | 4 / 9 | about the same |
| `in al,61h` | 8.6 | 14 | better |
| `jmp r32` / `jmp [m]` / `call r32` + `ret` | 2.3 / 2.7 / 3.1 | 6 / 6 / 14 (with the movs) | better |

## x87 FPU

C3u4 (2 Dec 2026, #53) numbers from `sim/fpu_bench/gen_mp3.py`, ordinary operands (zeros and ones take faster special-value
paths). Winamp's MP3 synthesis loop (`in_mp3.dll`, 20 x87 + 4 integer instructions): 228 -> 170 cycles (a 486: ~180).

| instruction | ours | 486 |
|---|---|---|
| `fadd` / `fmul` / `fdiv` / `fsqrt` | 7.9 / 9.8 (C3u4; were 10.6 / 13.5) / 77 / 79 | 8-20 / 16 / 73 / 83-87 |
| `fxch` | 3.2 (C3u4; was 5.0) | 4 |
| `fld` / `fstp` register pair | 4.9 | 4 / 3 |
| `fld m32` / `fstp m32` pair | 12.5 | 3 / 7 (10) |
| `fmul m32` | 12.8 (C3u4; was 16.5) | 11 |
| `fild` / `fistp m32` pair | 12.4 | 13 / 29 |
| `fsin` | 411 | 257-354 |

## Memory, beyond the caches

| | ours |
|---|---|
| L1 miss load (DDR3) | 34 |
| store to a new line (write-through) | 3.9 |
| `rep movsd` RAM, new lines | 13.8 per dword |
| framebuffer store / load (uncached) | 4.4 / 31 |

No 486 column: a real 486 board's miss costs depend on its chipset.

## Where that leaves us

- Weak spots: plain loads and stores (2.5 vs 1), short jumps, `rep movsd`, divide, x87 memory operands, `fsin`, L1
  misses.
- Strong points: multiplies, taken branches, calls / returns, shifts, `movzx`, `in` / `out`.
- The biggest general win left is single-cycle loads and stores (they are everywhere); `rep movsd` at 6.3 per dword
  matters for 2D and disk copies too.
