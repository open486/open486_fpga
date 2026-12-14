# ao486 removed (1 Dec 2026)

The design no longer uses any part of ao486: the `third_party/ao486` submodule and `patches/ao486/` are gone.
The configuration is fixed at what the board ran: our core 2 (`OWN_CORE2`, with core 1's hooks), our IDE on the SD
card (`OWN_IDE`) and our VGA (`OWN_VGA`) - the `OWN_*` defines no longer exist, and neither do the paths they
selected against (ao486's CPU, `hdd` + `driver_sd`, `vga.v` + `vga_bridge`, our core 1 `cpu_core.v`, `dma16.v`).

The sources are listed once in `hw/rtl/pc_soc.f`: `hw/scripts/build_pc.tcl` reads it, and so do the whole-SoC
simulations through `sim/common/pc_soc.mk` (sim/pc_soc, pc_soc_b, pc_soc_c, sysbios, sysbios_b, vgabios).
ao486's BSD notice stays in `LICENSES/ao486-BSD.txt` for the parts that derive from it (NOTICE).

## What replaced what

| ao486 | ours | notes |
|---|---|---|
| `pc_bus` | `mem_map.v` | Same map; A0000-BFFFF to the VGA, RAM / BIOS / frame buffer (E0000000 -> DDR3 08000000) to DDR3. Bursts crossing a 64 KB boundary are split into single beats. **Changed:** FFFF0000-FFFFFFFF reads alias the BIOS at F0000 (a PC's reset vector alias) instead of a hard-wired `jmp F000:FFF0`; unmapped addresses read all ones and drop writes (ao486 sent them to one DDR3 dword, so they read back what was written). |
| `pic` | `pic8259.v` (`pic8259` x 2 + `pic_pair`) | **Changed:** the acknowledge acts on the vector the CPU read the cycle before (core 2: `int_take` -> `int_ack`), so the vector follows the best request until it is taken - replaces patch 0031's hold. IRQ 7 / 15 are delivered with nothing in service (ao486 never delivered the lowest-priority level then). Rotate on non-specific EOI (A0h) and rotate in AEOI make the serviced IR the lowest (ao486 incremented). Single-PIC ICW1 skips ICW3. The slave's INT drops for a clock after its acknowledge (a new edge on the master's IR2 for a further slave request). |
| `pit` + `pit_counter` | `pit8254.v` | All modes, BCD, latch, read-back. **Changed:** the 1.193182 MHz clock is exact (a fractional divider of the system clock; ao486 ran ~5 % slow at 50 MHz); 61h's refresh toggle every 15 us (was 30); 61h reads back its written bits 3:0; mode 4 / 5 strobe once per count / trigger. No management register: `CLK_HZ`. |
| `rtc` (+ `simple_ram`) | `rtc146818.v` | The clock's fields live in the CMOS RAM and are updated once a second by a short sequence with one shared incrementer (BCD / binary, 12 / 24 h, month lengths, leap years). UIP 244 us before each update. **Changed:** time base from `CLK_HZ` (32.768 kHz, exact); no daylight-saving (DSE) support (ao486 had a simplified one); flags in C set whatever the enables (only IRQF needs them), as on the MC146818. |
| `ps2` (8042, + `simple_fifo`) | `kbc8042.v` | **Changed:** no PS/2 line protocol inside the FPGA - the keyboard and the mouse (`ps2_device.v`) are on byte links. Device bytes enter the output buffer no sooner than ~0.9 ms after the previous one was read (the pace of a PS/2 line: handlers that read 60h twice see the same byte). The output buffer keeps its byte after a read. Port 61h moved to the PIT. |
| `pc_dma` + our `dma16` | `dma8237.v` | Both controllers, all 8 channels' registers (LUT RAM), one engine. **Changed:** all 16 page ports read back what was written (ao486 shared one byte among 8 of them); master clear / request register / command register per controller. |
| `defines.v` | constants inlined in `cpu_memory.v` | 5 constants were used. |
| Bochs BIOS, LGPL vgabios (`sd/`) | `build/rom/sys/sysbios.bin`, `build/rom/vga/vgabios.bin` | Defaults in `sim/pc_soc` (`make bios`), `sim/sysbios`, `sim/vgabios`, `hw/scripts/flash_bios.tcl`; a reference image can still be given by path. |
| `mkbootcfg.py` PIT / RTC rate entries | - | The time bases come from `CLK_HZ`. |

Nothing of the Bochs BIOS or the LGPL vgabios is left either: the images went with the submodule; the Bochs BIOS's
debug ports (400h-403h) are no longer forwarded by `debug_monitor.v` or snooped by the testbenches; the LGPL vgabios
reference dumps (`bios/vga/test/ref/qemu_lgpl.txt`, `sim_lgpl.txt`) and the LGPL entries of `allowed_diffs.txt` are
gone; `bios/vga/tables/modes.S` (the standard VGA mode register values, first generated from the LGPL dump) is now a
hand-maintained source. Comparisons use a SeaVGABIOS reference (`qemu_sea.txt`, `make -C sim/vgabios cmp`).
The SVGA register interface (ports 1CEh / 1CFh) is called ASVGA (Arty SVGA); it used the Bochs VBE name DISPI before.

Removed along with ao486: `sim/pc_soc_ao`, `sim/cpu_smoke` (its Makefile / testbench; `test.S` stays as a ROM),
`sim/vga_own` (A/B against `vga.v`), `sim/ide_sd/run_diff.sh` (A/B against `hdd`), `hw/scripts/ooc_ao486.tcl`.

## Tests

| test | what | result (1 Dec 2026) |
|---|---|---|
| `sim/mem_map/run.sh` | random 1-4 beat reads / writes around every region boundary, random waits / latency, reference model | 9 seeds x 50k ops, 0 errors (~3k split bursts per seed) |
| `make -C sim/pic_race` | the acknowledge race (`tb_pic_race.v`) + PC-like random load (`tb_pic.sv`: devices hold their line until served, nested handlers, specific / non-specific EOIs, edge / level, AEOI, masks; no lost or spurious interrupts, ISR / IMR as expected) | PASS; 12 seeds x 50k ops. Mutation check (acknowledging the current vector) fails both |
| `sim/pit_test/run.sh` | rate, mode 2 / 3 (even, odd, BCD), new count, latch, read-back, null count, mode 0 gated, speaker, mode 4, mode 1 retrigger | PASS |
| `sim/rtc/run.sh` | century / leap / 30-day rollovers, BCD / binary, 12 / 24 h, UIP, update / alarm / periodic interrupts, SET, CMOS, mgmt | PASS |
| `sim/dma/run.sh` | channels 1 and 5 with random programs (read / write, inc / dec, auto-init), TC, self-mask, read-back, page registers, master clear | PASS, 6 seeds (~8.7k transfers) |
| `sim/sysbios` `make run DISK=test QUICK=1` | our BIOS: POST, keyboard / mouse init through the 8042, INT 13h / 15h / 16h / 1Ah, joystick | PASS; console identical to the ao486 build except the INT 1Ah tick count (120001 -> 120000: the exact PIT) |
