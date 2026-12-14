# DDR3 controller: LiteDRAM in place of the Xilinx MIG (DDR3_LITE)

Status (4 Dec 2026): `DDR3_LITE` boots Windows on the board (D3, JTAG); the MIG stays the default until it has run
longer.

## Why

The MIG cost 4,372 LUTs and 3,505 flip-flops of an XC7A100T that core 2, the FPU and the peripherals fill to ~99.9 % of
the slices: the memory pipe (docs/MEMPIPE.md) placed with the NE2000 but missed timing on congestion alone (Q1,
-0.46 ns at 99.99 % of the slices). Most of the MIG is generality we do not use - calibration stages and PHY options
for every board.

## DDR3_LITE

- `third_party/litedram/litedram_core.v`: LiteDRAM (BSD-2), generated from `arty_open486.yml` - the Arty's MT41K128M16
  through the A7DDRPHY (DDR3-800, 4:1, 100 MHz controller clock), **no CPU**, one native port of 16-byte lines. Its own
  PLL from the board's 100 MHz; its `user_clk` is our `ui_clk`.
- `hw/rtl/port/ddr3_lite_init.v`: LiteX's `sdram_init()` in hardware, since there is no CPU to run it - through the
  core's control port (Wishbone CSRs): software control, PHY reset, RESET# low 500 us, CKE low 500 us, MR2 / MR3 /
  MR1 / MR0 (CL 6, BL 8, DLL on) / ZQCL (the generated `init_sequence()`), hardware control, `init_done`. Then read
  leveling through the native port: a test line at the top of the 256 MB (the PC uses 128 MB), and per byte lane every
  read bitslip (0-7) by every DQ input delay (0-31), the line read back each time; the bitslip with the widest
  passing window wins, the delay goes to its middle. The result goes to the UART before the PC starts (it is held in
  reset until then: `calib_done`) - per lane the chosen bitslip (B), the delay tap (C, the window's middle) and the
  window width in taps (W), then OK, or FAIL when a lane has no window of 4 taps:

      DDR3 M0 B2 C06 W0d M1 B3 C16 W0e OK      (the board, first run: windows of 13 and 14 taps, ~1 ns)

  Until 5 Dec 2026 each bitslip's 32-tap pass map was printed first ("M0 B2 00001fff": lane 0, bitslip 2, taps 0-12
  pass); removed for area (about -100 LUTs), the scan itself is unchanged.

- `hw/rtl/port/ddr3_bridge.v` (the L2 cache and the bridge from the system bus; `avalon_mig_bridge.v` until 5 Dec 2026)
  is unchanged: it still drives the MIG's app interface.
- `hw/rtl/port/ddr3_lite_app.v`: the MIG's app interface (what `ddr3_bridge` drives) on the native port - commands
  and write data taken into one-entry buffers (the bridge may change a command not taken yet, as the MIG allows: a
  scanout read goes first), a write's data after its command, reads in order.
- `arty_pc_top.v` (`DDR3_LITE`), `build_pc.tcl` (no MIG IP; `hw/constraints/arty_ddr3.xdc` - the MIG's pins, unchanged -
  and `litedram_core.xdc`, LiteDRAM's own CDC constraints).

D3 (C4i + DDR3_LITE): 59,178 LUTs after synthesis against C4i's 61,106; timing met (+0.005 ns); 99.22 % of the slices.
On the board it is a little faster than the MIG (the same CPU, C4i, measured on both): TOPBENCH 181 -> 184
(+1.7 %), CrystalMark the same but for Disk SW 45 -> 46, 2D Square / Circle 70 / 29 -> 71 / 30 (docs/PERFORMANCE.md);
Winamp at 48 kHz mono skipped about every 6 s instead of every 2.5 s (a load at the edge, where a little latency
shows; songs and runs vary). Its value is the room: ~1,900 LUTs.

Simulation: `sim/ddr3_lite/run.sh MODEL_DIR` (xsim; Micron's DDR3 model - not in this repository - in MODEL_DIR): the
init, the leveling and random traffic against a reference memory. Slow: the DRAM's power-up waits are real (a run
takes over an hour); to do - a shortened-wait variant for regressions.

MIG latency, measured against Micron's model (request to data at the controller's port, DDR3-650, 4:1, 81 MHz): read
270 ns with the row open, 270 / 283 ns to another bank / on a row conflict, 44 ns per line for 8 sequential lines.
LiteDRAM is not measured this way yet (its board numbers above say it is faster).
