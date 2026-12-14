# tools/core3: core 3 development tools

Tools for developing and testing the core 3 CPU (`hw/rtl/cpu/core3`) and its x87 FPU (`hw/rtl/fpu3`):
simulation, regression against QEMU, and out-of-context timing. Nothing here runs on the board or the PC.
Only `ucode.py` is part of making the design itself; everything else is for testing it.

The simulations build `sim/pc_soc`'s Verilator model. A whole-SoC Verilator compile needs a lot of memory: run one
at a time. The work directories get big: put them on a disk (e.g. `core3-work/runs/...`), not in `/tmp`.

## The microcode

| Tool | Use |
|---|---|
| `ucode.py` | The source of core 3's microcode: the routines of the instructions that are not a single micro-op (string instructions, MUL / DIV, far calls, interrupts, descriptor loads, ...). Writes `hw/rtl/cpu/core3/c3_urom.v` (the ROM) and `c3_uentry.vh` (entry addresses, field positions). Edit a routine here, then run `python3 tools/core3/ucode.py` and commit the generated files with it. Format: the file's header, docs/CORE3_PIPELINE.md section 10a. |

## Regression and lockstep tests

Lockstep: a test program runs on the Verilator model and in QEMU, and the two instruction traces (registers after
every instruction) must match. The programs are in `tools/lockstep/` (directed tests in `directed/`, generators).

| Tool | Use |
|---|---|
| `lsrun.sh` | Many lockstep programs at once on one Verilator build: `tools/core3/lsrun.sh [-j N] -w WORKDIR MODE PROG.S ...` (MODE real / pm32 / ...; or `PROG.S:MODE` per program). One result line per program. `DEFINES` (default CORE3), `STALL=N` (stall checker), `JSEED=N` (timing jitter, needs a C3_JITTER build). |
| `reg_par.sh` | **The full core 3 regression**: every directed test, then generated programs (seeds 1-5 in every CPU mode, x87 and store-storm generators), through lsrun.sh: `tools/core3/reg_par.sh OUTDIR [JOBS]`. Ends with a MATCH count and REG_DONE; per-program logs in `OUTDIR/w/<name>/`. |
| `sweep_par.sh` | A seed sweep of the generated programs: `tools/core3/sweep_par.sh OUTDIR FIRST LAST JOBS MODES...` (e.g. `... out 100 199 8 pm32 sys`) - more random programs than the regression's five seeds. |
| `selfchk_run.sh` | A self-checking test ROM (a `tools/lockstep/directed/*.S` whose first line says "Self-checking simulation test") on the whole-SoC model: `tools/core3/selfchk_run.sh TEST.S WORKDIR`. Prints the POST codes and PASS / FAIL (POST B0 = pass). `SD=1` adds a hard disk image. |

## x87 FPU

| Tool | Use |
|---|---|
| `c3fpu_sweep.sh` | The FPU testbench (`sim/fpu3n/tb_c3fpu.v`) over many random programs: for each, a reference run and four runs with injected faults and timing jitter: `tools/core3/c3fpu_sweep.sh OUTDIR FIRST COUNT [JOBS]`. |
| `c3fpu_cmp.py` | Used by c3fpu_sweep.sh: compares a run's log with the reference (every result must carry the reference's data). |
| `fpt_cpi.py` | Cycles per instruction of each loop of the FPU timing test `c3n_fpt.S`, from its simulation log: `tools/core3/fpt_cpi.py tools/lockstep/directed/c3n_fpt.S SIM.LOG`. |

## VGA memory ordering

| Tool | Use |
|---|---|
| `c3v_vga.S` | Test ROM: planar VGA memory ordering as Wolf3D draws (mode Y, latch copies). Not a lockstep test (QEMU's VGA differs): core 2 and core 3 must agree. |
| `c3v_vgapg.S` | The same with paging on, the VGA window reached through another linear address. Assemble with `--defsym VB=0x400000` or `VB=0xA0000`. |
| `vga_cmp.sh` | Runs such a ROM on core 2 and core 3 (two Verilator models) and compares their instruction traces: `tools/core3/vga_cmp.sh [ROM.S]`. |

## Out-of-context synthesis (timing of one block)

Vivado synthesis of one block on its own at the target clock, without a full build (minutes instead of an hour):
utilization, logic levels per stage, the worst paths. Run in an empty directory:
`vivado -mode batch -nojournal -nolog -source REPO/tools/core3/<script> -tclargs REPO [TOP] [PERIOD]`
(or remotely: `core3-work/tools/remote_ooc.sh`).

| Tool | Synthesizes |
|---|---|
| `ooc_fpu3n.tcl` | one unit of the FPU3N x87 (the current FPU), at 75 MHz by default |
| `ooc_fpu3nc.tcl` | FPU3N's control (`fpu3n_ctl`) or the whole FPU3N |
| `ooc_core3_f75.tcl` | core 3 with the x87 on the CPU's clock |
| `ooc_fpu3.tcl` | the earlier FPU design (`fpu3`, replaced by FPU3N); kept for comparison |

More: docs/CORE3_BUILD.md (how core 3 was built and tested, step by step), docs/CORE3_FPU.md (the FPU),
tools/lockstep/ (the lockstep framework).
