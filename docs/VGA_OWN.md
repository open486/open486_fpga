# Our VGA (replaced ao486 `vga` + `vga_bridge`)

Started 21 Nov 2026 as build option `OWN_VGA`, with the ao486 pair selectable for A/B. Since 1 Dec 2026 (ao486
removed, docs/AO486_REMOVAL.md) it is the only VGA and always built in: `vga_core.v`, `vga_render.v`, `vga_ports.v`.
The sections below are the plan and the log; ao486's `vga.v` / `vga_bridge` in them are the old pair, now gone.

## Why

- **Block RAM**: ao486's vga.v held the 256 KB of VGA memory (4 planes x 64 KB) in block RAM: ~64 of the chip's
  135 RAMB36. The chip was at 125 / 135, which had already pushed the blitter's copy buffer into LUT RAM and left no
  room for caches, FIFOs or bigger buffers.
- **Speed**: every CPU access to A0000h-BFFFFh and to the VGA ports was split into bytes and each byte crossed to
  the pixel clock with a handshake (vga_bridge), not posted. DOS games in mode 13h / mode X and the BIOS text
  output paid for that.
- It was the last big ao486 block in the display path (scanout, ASVGA, cursor, blitter, BIOS, driver are ours).

## Design

- **Registers and the CPU-side data path on the system clock** (50 MHz): misc output, sequencer, CRTC, graphics
  controller, attribute controller, DAC (shared with the ASVGA palette as today), input status. Write modes 0-3,
  read modes 0-1, latches, set/reset, rotate / function, bit mask, map mask, chain-4, odd/even, the memory map
  select (A0000 64K / 128K, B0000, B8000).
- **VGA memory in DDR3**: 256 KB at a fixed DDR address outside Windows' RAM (next to the SVGA framebuffer), stored
  plane-interleaved: one 32-bit word per VGA address holds the four planes' bytes. That is exactly the VGA latch:
  a CPU read is one 32-bit read (latches = all four planes), a write is one 32-bit write with byte enables = the
  map mask. Accesses go through the L2 like the blitter's (one more master on avm_dma_arb, or the blitter's).
  Writes are posted (the order of I/O and memory is kept by the single bus).
- **Scanout**: the existing `svga_scanout` already streams DDR3 lines through a line buffer on its own port; a
  VGA renderer is added to it (the two are never on screen together). Per scan line it fetches the words the line
  needs (text: 80 / 40 char + attribute words; graphics: the planes' words for the line, chain-4 for mode 13h) and
  renders: text with the font, cursor, blink, underline, 9-dot; planar 16-colour; 256-colour; CGA-compatible
  modes (odd/even 2 bpp, 1 bpp); panning, line compare (split screen), double scan, start address.
- **Font**: text mode needs a font byte per character per scan line (random access into plane 2): a font copy in
  block RAM (2 x 8 KB for the two character maps), kept up to date by snooping the CPU's writes to plane 2.
- Expected: ~4 RAMB36 instead of ~64 (+ the line buffer the scanout already has); LUTs about the same as today.

## Steps

1. Register file + CPU data path (write / read modes, latches) on DDR, with a unit test against a reference model
   of the VGA memory operations (or against vga.v's behaviour in a differential test, as for IDE).
2. Scanout renderer: text (mode 3 / 1 / 7), mode 13h, mode 12h / 0Dh / 0Eh / 10h, CGA modes 4 / 5 / 6; frames
   compared with ao486's vga.v in the pc_soc simulation (`make frame`) for our VGA BIOS's mode set.
3. Board: BIOS / DOS text, our setup screen, DOS games (mode 13h, mode X), Windows boot screens and the 16-colour
   fallback driver.

## Log

### 21 Nov 2026 - steps 1 and 2 in simulation (build option `OWN_VGA`)

Files: `hw/rtl/port/vga_core.v` (CPU side), `hw/rtl/port/vga_render.v` (display), `hw/rtl/port/vga_ports.v`
(`vga_mem_mux`, `vga_sc_mux`, and the wrapper `vga_own` that pc_soc instantiates as `vga_inst`). pc_soc:
`ifdef OWN_VGA` around the VGA block, the DDR3 port and the scanout port; without the define the ao486 pair is wired
exactly as before. The new files are in `sim/pc_soc/Makefile`, `sim/sysbios/Makefile` and `hw/scripts/build_pc.tcl`
(since 1 Dec 2026: `hw/rtl/pc_soc.f`). Tests: `sim/vga_own/` (`make diff`, `make frames`; removed 1 Dec 2026 with
`vga.v`).

**DDR3 address of VGA memory: 0x09000000-0x0903FFFF** (byte address at ddr3_bridge). PC RAM is DDR3 0-128 MB;
pc_bus (now `mem_map.v`) maps the ASVGA framebuffer window E0000000h (16 MB) to DDR3 0x08000000-0x08FFFFFF; the
next 16 MB are unused, so VGA memory goes at the start of them. Bit 27 is set, so the L2 cache leaves it alone (like the framebuffer) -
nothing else writes it, and the font copy + read cache cover what caching would buy. Layout: VGA address W (inside a
plane, 0-FFFFh) = DDR3 dword 0x09000000 + 4W, byte p = plane p; one 16-byte DDR line = 4 consecutive VGA addresses.

**Plan change - where vga_core's DDR3 master sits.** The plan said "one more master on avm_dma_arb". That deadlocks:
a CPU access to A0000h-BFFFFh holds the arbiter and pc_bus until the VGA answers, and the VGA needs DDR3 to answer.
So vga_core's master joins *below* pc_bus: `vga_mem_mux` shares ddr3_bridge's one Avalon port between pc_bus'
sdram master and vga_core (grant changes only between commands; the bridge holds waitrequest until a read is answered,
so one register routes read data; both waiting -> they alternate). Same DDR3 command FIFO as everything else, so
ordering with the CPU's accesses is kept.

**Scanout port.** vga_render is a sibling of svga_scanout (not inside it): it runs on clk_vga (25.175 / 28.322 MHz,
which the 9-dot text modes need - clk_svga has no 28 MHz), so the board's clocking is unchanged. The bridge's one
scanout read port is shared by `vga_sc_mux` (ui_clk; svga_scanout first; a 256 x 1-bit tag FIFO routes the in-order
read lines back). vga_render fetches nothing while the SVGA scanout is shown.

**CPU side (vga_core, clk).** One command at a time (memory or I/O), finished with the register values of that time
before the next is taken - program order of I/O and memory holds without the old non-posted handshake.
- Memory writes are posted. Each byte lane is decoded as vga.v does (memory map, chain-4, odd/even, map mask, write
  modes, rotate, set/reset, function, bit mask - all whole plane bytes, the masked bits from the latches, so no
  read-modify-write); lanes landing in the same VGA address merge into one DDR3 dword write (chain-4: a dword write =
  one DDR3 write; odd/even char+attribute = one). The bridge's write combining then merges neighbours into lines.
- Memory reads fetch the whole DDR line (burst of 4) into a one-line read cache that writes keep current; the latches
  are the dword. A dword read in planar mode is one DDR3 read, not four.
- I/O: one port per two clocks (the DAC RAM read port needs the extra cycle). All of vga.v's ports and read-back
  values, input status 1 from the renderer (2-flop synchronized), attribute flip-flop, DAC (6-bit, its own 256 x 18 RAM:
  CPU read-back on clk, the renderer's port on clk_px). The ASVGA palette snoop in pc_soc (pal_we...) is unchanged and
  still feeds svga_scanout.
- Font copy: 2 slots x 8 KB block RAM (slot 0 = map A; slot 1 = map B when it differs). A slot follows one 8 KB map of
  plane 2: plane-2 writes into it are snooped in; when the map select names a map no slot holds, the slot is reloaded
  from DDR3 (2048 line reads, ~1 ms, CPU commands go first). (The plan's "2 x 8 KB" holds; snooping alone was not
  enough - a map select change to a map loaded earlier needs the reload.)

**Display side (vga_render).** The CRTC timing and the pixel pipeline follow vga.v signal for signal (counters,
load points, shift modes, text attributes, cursor, blink, underline, 9th dot, panning, 256-colour pairing, attribute
palette, colour select, DAC, blanking, sync, overscan), so both draw the same frame from the same registers and
memory. Only the memory source differs: a descriptor generator runs vga.v's per-line address logic (start address,
row scan, double scan, line compare, pixel panning) one line ahead, the descriptor crosses to ui_clk, the DMA side
works out each character-clock load's VGA address (vga.v's double word / word / byte modes, bits 13 / 14 replaced by
the row scan for CGA modes), requests each different DDR line once and fills a line-buffer bank (2 x 128 words,
dual-clock block RAM); the pixel side reads the bank at exactly vga.v's load points. Banks alternate; the first line
of a frame is always bank 0. Font bytes come from the font copy with vga.v's timing. Bandwidth: mode 13h (doubleword
addressing) needs 80 DDR lines per scan line (~2.2 M lines/s, 36 MB/s), text 40, planar 20 - well inside what
svga_scanout already pulls at 1024x768x16. `dbg_late` (pc_soc `vga_late`) counts lines whose fetch was not done when
they started.

**Differences from vga.v (on purpose; real VGA behaviour):**
- sequencer 3 (character map select) is kept - vga.v cleared it one cycle after the write (its reset condition is
  inverted), so it always used map 0; `font_same` then makes everything use slot 0, as before;
- write mode 3 applies the logical function (vga.v skipped it);
- 3B4h reads the CRTC index in mono mode (vga.v: FFh);
- a 3C9h write always goes to the DAC write index (vga.v wrote at the read index after a 3C7h write);
- B7FFFh is outside the B8000h window (vga.v's compare was off by one).
Not changed (vga.v behaviour kept): odd/even reads pick the plane by address bit 0 only (no read map select bit 1);
DAC mask (3C6h) is stored but not applied; the "page bit" (misc bit 5) is stored only.


**Tests (21 Nov).**
- `sim/vga_own`: `make diff` (= `./run_diff.sh +ops=N +seed=S`, iverilog, ~50 s for 30000 ops): vga_core against
  vga_bridge + vga.v on the same random script - memory reads / writes (all byte-enable shapes, bursts 1-4, all four
  memory maps incl. out-of-window, chain-4 / odd-even / planar, every write mode, read modes, rotate, set/reset,
  function, bit mask, map mask), GC / sequencer / CRTC (incl. write protect) / attribute (flip-flop, palette) / DAC /
  misc writes and read-backs, a DDR3 stand-in with random wait states. Every read compared; at the end the 256 KB of
  planes, the DAC and the font copy. **PASS for seeds 1-6** (30000-40000 ops each; ~11000 memory writes, 6000 memory
  reads, 19000 I/O writes, 10000 I/O reads per run, several font-slot reloads). The script avoids the five
  differences listed above (it cannot read sequencer 3 back, etc.).
- `make frames` (Verilator, whole pc_soc, ao486 CPU, vgadump ROM + our VGA BIOS from build/rom/vga, `JOBS=4`): the
  harness of sim/vgabios run twice, without and with OWN_VGA. **All 20 captured frames pixel-identical**: mode 03
  (720x400 9-dot, 2 cases), 01 (2), 03 80x50 8x8 font, 03 350-line, 03 80x43, 01 200-line (double scan), 03 page 1
  (start address), 07 (mono), 04, 04 palette, 06, 0D, 0E, 0F, 10, 11, 12, 13. The text dumps (registers, BDA, plane
  CRCs) are identical too, except one line: sequencer 3 after INT 10h AX=1103h BL=05h reads 05h with ours, 00h with
  vga.v (its clear-after-write bug, see the differences) - and the debug monitor's `@` heartbeat lines, which fall at
  different points. No scan line was fetched late (`vga_render` prints the first 8). Run time 1686 s with OWN_VGA vs
  2065 s with vga.v for the same script (posted VGA writes).
- pc_soc elaborates with and without OWN_VGA in iverilog (-g2012) and Verilator.

**Estimated cost (no synthesis run).** Block RAM: font copy 16K x 8 = 4 RAMB36, DAC 256 x 18 = 1 RAMB18 (true dual
port, clk + clk_vga), line buffer 256 x 32 = 1 RAMB18 -> 5 RAMB36 in all, against vga.v's ~64 (4 x 64 KB planes) +
its DAC / palette / overlay ROM. LUTs: vga_render is vga.v's display half plus the fetch side (two address
mappers, an 8 x 128 LUT-RAM line FIFO, ~300 LUTs); vga_core ~1000-1300 (register file, per-plane write ALU, read
compare, I/O read mux, 128-bit read cache, merge buffer); the muxes ~100-150; vga_bridge (~300) goes. Expect roughly
what vga.v + vga_bridge use today, +/- 500 LUTs; flip-flops up by ~400 (read cache, merge buffer, registers on clk).

**Open for the board build (step 3).** Timing: vga_core's lane datapath (decode -> rotate -> ALU -> mask -> merge) is
one 50 MHz cycle; the fetch side's two address mappers (16-bit add + mode mux + compare) run on ui_clk (81 MHz) -
pipeline them if they fail. Clock crossings: registers clk -> clk_vga are quasi-static and covered by the existing
asynchronous clock groups (clk_sys / clk_ui vs clk_vga); the descriptor crosses with a toggle (held a line); status
bits and svga_active are 2-flop synchronized; `done_seq` (debug only) is read unsynchronized. PERIPH_AREA's
`soc/vga_inst` now names vga_own. Things not exercised by the frames yet: mid-frame register changes (split screen
with line compare is in the logic, not in a frame test), font slot reloads on screen (map select changes - covered by
the diff test only), mode X (unchained 256 colours: the planar path + doubleword addressing, should work), and VGA
read performance - a planar read is now one DDR3 line read (~30 clocks) where vga.v took ~15 per byte; write-heavy code
gains, latch-copy code (read + write per byte) may not.

### 21 Nov 2026 (later) - area: the first board build (C3g) did not place

C3g (C3e + our IDE + OWN_VGA) missed placement by ~164 slices. In context: vga_own 1862 LUT / 1552 FF + the scanout
mux 352 / 272, against 1221 / 971 for vga.v + vga_bridge (plus 64 RAMB36 then). Goal: <= ~1150 LUTs for everything
OWN_VGA adds, trading logic for block RAM (~60 tiles are free now).

Measured out of context (`build/vga_ooc/run.sh TAG`: vga_own + vga_sc_mux + vga_mem_mux, `synth_design -mode
out_of_context -flatten_hierarchy none -directive AreaOptimized_high`, 2 threads):

| step | total LUT / FF | vga_core | vga_render | sc_mux | mem_mux | BRAM (36 / 18) |
|---|---|---|---|---|---|---|
| baseline | 2251 / 1876 | 1029 / 978 | 804 / 619 | 368 / 272 | 50 / 7 | 4 / 3 |
| sc_mux tag FIFO in LUT RAM | 1922 / 1620 | | | ~39 / 16 | | |
| renderer: no 128-bit line hold reg, per-load plan in LUT RAM, attribute palette in LUT RAM, debug counter sim-only | 1712 / 1343 | 992 / 882 | 631 / 438 | | | |
| core rewrite: one plane byte per clock, read-back from a LUT-RAM copy + masks, read cache in LUT RAM, combinational DDR outputs, one read-data register | 1358 / 1066 | 638 / 605 | | | | |
| renderer: line memory (whole DDR lines in block RAM, contiguous run) instead of a receive FIFO + per-word writes | 1286 / 1072 | | 559 / 444 | | | 6 / 2 |
| run length / line index from the address mode (no second mapper, no subtractors); no separate burst counter | 1223 / 1057 | 610 / 590 | 524 / 444 | | | |
| read cache and read-back RAM in block RAM (one more clock per read lane / none for I/O) | 1202 / 1042 | | | | | 6 / 4 |
| one shared read byte and write byte (`keep`: Vivado had specialised them per lane), CPU writes drop the cached line | 1154 / 1042 | 546 / 589 | | | | |
| read-back masks stored in the read-back RAM; 2-bit port block decode | 1119 / 1043 | 511 / 590 | 519 / 430 | | | |
| run computed at descriptor start (no copy), font write port combinational | **1117 / 1001** | **510 / 567** | **518 / 411** | ~39 / 16 | 50 / 7 | **6 / 4** (8 tiles) |

Behaviour changes from these: a CPU read lane takes one clock more (cache in block RAM); a planar write lane takes
one clock per plane written (posted - the CPU does not wait); a CPU write into the cached DDR line drops the cache
(the next read of that line goes to DDR3); register read-back after a system reset (not a reconfiguration) shows the
last values written, not the reset values (the BIOS rewrites everything first); the renderer keeps <= 32 line reads
in flight. vga_sc_mux and vga_mem_mux (pc_soc instance names scmux / vmux) were not in PERIPH_AREA's cell list then;
they are now.
