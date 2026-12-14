# 2D acceleration ("blitter") for the SVGA

Goal: Windows 95's everyday 2D drawing (window backgrounds, moving / scrolling windows, text) done by hardware
instead of the CPU, through our own display driver (`drivers/win95/src/artysvga.S`). Started 21 Nov 2026.

## Where we are

- The display hardware is a linear framebuffer (`hw/rtl/port/asvga.v`: mode registers on I/O 1CEh/1CFh,
  `svga_scanout.v`: reads the framebuffer from DDR3 on its own port of `ddr3_bridge`). The framebuffer is
  at physical E0000000h, 2 MB (in DDR3).
- The driver is a DIB Engine minidriver: Windows' DIB engine (DIBENG.DLL) draws everything in software into the
  framebuffer; the driver sets the mode, the palette and forwards `BitBlt`, `Output`, `ExtTextOut`,
  `SetCursor` / `MoveCursor` etc. to the DIB engine.
- CPU cost today (MEMBENCH, core 2): framebuffer store 4.7 cycles, `rep stosd` 3.1 per dword, framebuffer load
  ~12.5, `rep movsd` RAM -> framebuffer ~16 per dword. Screen-to-screen copies (moving / scrolling windows) are
  the slowest: every pixel is read back from the framebuffer.
- CrystalMark 2D (C2y2): Text 1, Square 59, Circle 23, Image 11.

## Memory path

CPU (memory unit) and the ISA / 16-bit DMA masters -> `avm_dma_arb` -> `mem_map` -> `ddr3_bridge`
(L2 cache 128 KB, write combining) -> MIG DDR3. The scanout reads DDR3 through the bridge's own port.

The blitter is one more master on `avm_dma_arb`, so its reads and writes go through the L2 like the CPU's:
coherent with the CPU's writes at the L2. The CPU's **L1 dcache** is not snooped: today only A0000h-BFFFFh is
uncached (`mt_uc` in `cpu_tlb.v`), so the L1 may hold framebuffer lines. Step 0 makes E0000000h-E01FFFFFh
uncached for the L1 too (the framebuffer is read rarely and slowly already), so CPU reads after a blit see it.

## Hardware: `hw/rtl/port/blt2d.v`

Registers on I/O ports (a free block, e.g. 0x1D0-0x1DF... chosen to avoid the ASVGA / VGA decode), 32-bit:

| reg | meaning |
|---|---|
| DST | byte offset of the destination's first pixel in the framebuffer |
| SRC | byte offset of the source (copy) |
| PITCH | destination / source pitch in bytes (both the screen's) |
| W, H | width in pixels, height in rows |
| COLOR | fill colour / mono-expand foreground; BG: background |
| CMD | write starts: op (fill, copy, mono expand), bpp (8 / 16), direction (copy: backwards for overlap), ROP subset |
| STATUS | busy (ID 2D42h, version byte: 2 fill, 3 + copy, 4 + cursor, 5 + mono expand) |
| (bit buffer) | mono expansion source: 2 KB block RAM at E0FFF800h, written by the CPU before CMD 3 (see below) |

Operations, in order of payoff:

1. **Solid fill** (PATCOPY with a solid brush): write-only bursts, both bpp. Window backgrounds, clears,
   CrystalMark Square.
2. **Screen-to-screen copy** (SRCCOPY), overlap-safe (rows top-down or bottom-up, pixels left-right or
   right-left): burst-read a row piece into a small LUT-RAM buffer (no block RAM left: 134 / 135 used), write it
   back. Moving / scrolling windows.
3. **Mono -> colour expansion**: the CPU writes the text bitmap into the blitter's bit buffer; the blitter writes
   foreground (and background if opaque) pixels. Text (ExtTextOut via DIB_ExtTextOutExt's callbacks) - done, see
   the last section.
4. **Hardware cursor** (in the scanout, not the blitter): 32x32, 2 bits per pixel (AND / XOR) in LUT RAM, a
   position register. Smooth cursor, and the accelerated paths need no cursor exclusion.
5. Later: ROPs with patterns, transparent copies, line drawing.

Sync: first version **synchronous** - the driver waits for STATUS idle before returning, so the DIB engine
(which draws into the same framebuffer) never races the blitter. Overlapping CPU work with the blitter comes
later (the driver's BeginAccess hook would wait instead).

Area: the chip is at ~91 % LUTs, 99 % slices, 134 / 135 block RAM. Estimate: fill + copy ~1.5-2.5k LUTs
(address generators, a 16-32 dword LUT-RAM row buffer, the registers), mono expansion +0.5k, cursor +0.3k. It
may fit as it is; if timing or placement fails, the FPU slimming (task #15) comes first.

## Driver: `artysvga.S`

- `BitBlt`: if the destination is the screen PDevice and the case is simple (fill: PATCOPY / BLACKNESS /
  WHITENESS with a solid brush; copy: SRCCOPY with the screen as source too; no clipping is needed - GDI passes
  clipped rectangles to the driver), program the blitter, wait, return 1. Anything else: the DIB engine as now.
- The software cursor: the DIB engine excludes the cursor around its own drawing. Until the hardware cursor
  exists, accelerated calls exclude it too (`DIB_BeginAccess` / `DIB_EndAccess` with CURSOREXCLUDE, as `Enable`
  does), or the cursor's saved background goes stale.
- `Output` (rectangles: OS_RECTANGLE with a solid brush and no pen) and `ExtTextOut` (opaque rectangle, then
  glyphs through mono expansion) later.
- A capability check: the driver reads a blitter ID register and falls back to plain DIB engine drawing if it
  is not there (older bitstreams keep working with the new driver).

## Steps

0. L1: framebuffer uncached (`mt_uc`). Measure MEMBENCH LFB numbers before / after (expected: no change for
   stores, loads already slow).
1. `blt2d.v` with fill only + a simulation test (sim/svga_test style: program it over I/O, check DDR3 contents).
   Board build: area / timing check.
2. Driver: accelerated solid-fill BitBlt (with cursor exclusion). Board: CrystalMark 2D Square, window moves.
3. Copy. 4. Hardware cursor. 5. Mono expansion + ExtTextOut.

Each step: simulation test, then a board build; the driver is tested in QEMU first only where QEMU has no
blitter (fallback path), so the accelerated paths are board-tested.

## Board bring-up log (21 Nov 2026)

- C3a2 / C3b (I/O-port registers at 2A0h-2BFh): with the accelerated driver Windows hung at the splash screen
  (first driver) or reported "a problem with your display settings" (later ones). Found step by step:
  - The CPU's I/O unit answered 230h-2FFh itself (FFh) - carved 2A0h-2BFh out (cpu_io.v, and then ao486's avalon_io.v).
  - Register writes ignored byte lanes (Windows may split a 32-bit OUT) - fixed (merge per byte).
  - BLTTEST2.COM (plain DOS, unreal mode, reads the framebuffer back): every blitter write lands, zero errors -
    the hardware and the memory path are fine. (BLTTEST.COM's striped picture was a display-width mismatch, not
    lost data.)
  - BLTTEST3 / 4 in a Windows DOS box: the first IN from 2A0h never returns - Windows intercepts that range for
    ring-3 / V86 code and blocks the program (Windows keeps running). Core 2's I/O permission checks match a 486
    (lockstep `c2_iopm_in.S`: byte / word / dword INs, allowed / denied / past the bitmap, V86).
- Fix (C3c): the registers are **memory mapped** at E0FFF000h (the last page of the 16 MB framebuffer window, above
  video memory): pc_soc decodes that page before pc_bus (now `mem_map`); the whole E0xxxxxxh window is uncached in the
  L1. The driver maps the page with DPMI 0800h (`map_regs`, `reg_sel`) and uses no port I/O at all. The ports stay for
  the DOS tools (BLTSTAT / BLTTEST*). The copy engine is in blt2d.v (test bench passes: overlap both ways, any
  alignment, multi-chunk rows) but off (`COPY = 0`) until fills work in Windows.

## Mono -> colour expansion: text (22 Nov 2026)

CrystalMark Retro 2D Text scored 1: Windows' DIB engine drew every glyph pixel by pixel into the uncached
framebuffer. Now the blitter expands the text bitmap.

**Hardware** (`blt2d.v`, `EXPAND = 1`, version byte 5):
- A 2 KB bit buffer (512 x 32 block RAM, one RAMB18) on the register page at **E0FFF800h-E0FFFFFFh**, written by the
  CPU (byte enables honoured; the write is registered once in blt2d). pc_soc decodes it next to the registers
  (`bm_address[11]`). Write it only while the blitter is idle.
- CMD 3 = expand: `[2]` 16 bpp, `[3]` opaque (0 bits drawn in BG; else transparent: only the 1 bits, in COLOR).
  SRC[13:0] = bit address of the top-left pixel in the buffer (byte * 8 + 7 - bit: Windows' mono bitmap order, bit 7
  of a byte is the leftmost pixel), PITCH[31:16] = the source row pitch in bytes; DST / PITCH[15:0] / SIZE as for a
  fill.
- The engine reuses the fill's address generator (one destination dword per beat, partial byte enables at the row
  ends). Per row it loads three buffer dwords (w0, w1 and w2 prefetched: 5 clocks); each beat takes the next 4
  (8 bpp) / 2 (16 bpp) bits from the 64-bit window { w0, w1 } at bit offset mt (a 4-bit 32:1 mux), and when mt
  wraps the window moves on a dword and the next one is read. Transparent dwords without a 1 bit are skipped (no
  bus beat). All paths start and end at registers; the bus side is the same registered m_* interface as fill.
- Cost (out-of-context synthesis, xc7a100t, BLT_BRAM): blt2d 1131 -> 1333 LUTs (+202), 430 -> 608 FFs, +1 RAMB18
  (0.5 tile). OOC worst path unchanged (the copy start's multiply, 10.9 ns slack at 20 ns).
- Throughput (unit test): 16 bpp ~1 dword (2 pixels) per clock while the bus takes them; opaque 1000x16 at 8 bpp in
  5.4k clocks.

**Driver** (`artysvga.S`): `ExtTextOut` on the screen goes to the DIB engine's **DIB_ExtTextOutExt** (ordinal 403)
with two callbacks (Win95 DDK: DrawTextBitmapProc / DrawOpaqueRectProc). The engine keeps doing fonts, layout,
clipping and the string's 1-bpp bitmap in RAM; it then calls
- `DrawTextBitmap(lpDestDev, lpMonoBuffer, Flags, BgColor, FgColor, x, y, WidthBytes, Height, lpClipRect)` -
  `txt_bitmap` clips the bitmap's rectangle to lpClipRect and the screen, copies whole bitmap rows into the bit
  buffer (`rep movsd`, at most 2048 / WidthBytes rows a band) and runs CMD 3 per band, synchronously. Flags 2 =
  OPAQUE (seen in QEMU: 0 and 1, both transparent; colours are physical, e.g. 16 bpp 0000FFFFh white / 000F000Fh
  title blue).
- `DrawOpaqueRect(lpDestDev, BgColor, x, y, xExt, yExt)` - `txt_rect`: a blitter fill.
Taken only with blitter version >= 5, the hardware cursor on (nothing to exclude around drawing), the screen PDevice
and not BUSY; everything else (memory bitmaps, printers, no blitter, software cursor) is the plain DIB_ExtTextOut as
before. If the blitter stops answering mid-call, `txt_soft` (the same expansion by the CPU) draws the rest and
acceleration goes off.
Debug builds (`make B=... ASDEFS="--defsym ..."`): `BLT_SOFT=1` routes text through the callbacks and txt_soft (QEMU,
no blitter), `TXT_MARK=1` draws txt_soft's text red, `FORCE_BPP=8` ignores the settings' colour depth, `TLOGN=n`
logs the first n callback calls on port E9.

Board check without Windows: `tools/blttest/BLTTEXT.COM` (plain DOS, no EMM386; unreal mode, the memory-mapped
registers and bit buffer as the driver uses them): 6 expansions at 640x480x16, then at 8 bpp, each over a CPU
pattern, every pixel of the screen compared; prints wrong pixels inside / outside per test (all 0 = pass). Not run
yet (no blitter in QEMU).

Tests: `sim/blt2d/tb_blt2d.v` (expand against a reference model: directed edge cases, 600 random rectangles at both
bpp, transparent / opaque, random bit offsets / strides, buffer written dword- and byte-wise, random waitrequest;
`-DSLICE` through avm_slice2; no empty write beats), `sim/blt2d/blt_text.S` (whole SoC, sim/pc_soc_c: the CPU fills
the bit buffer with dword and byte stores, 8 expansions checked byte for byte against a CPU reference). QEMU
(Windows 95 OSR2 board image copy, BLT_SOFT driver): the callbacks are called for dialog, title-bar and menu text and
the text comes out right (TXT_MARK: all of it red, so it is ours - dialog, title bar, menu bar, disabled
(embossed) text), 16 and 8 bpp. Seen in the log: Flags 0 and 1 only (1 for the second pass of bold / embossed text);
opaque text comes as a DrawOpaqueRect (e.g. a status bar's grey) then transparent text; hotkey underlines are
DrawOpaqueRect calls 1 pixel high. So the blitter's opaque mode is implemented and tested but not used by Windows
so far.


## Round 2: profiling, rectangles, memory -> screen copies (24 Nov 2026)

**Profiling** (board, C3s7 + the `PROFILE` debug_monitor option: the running instruction's linear address every 2 ms on
the UART; `tools/profile.py`; module map from the `MODMAP` driver option, QEMU and board agree): CrystalMark 2D spends
2.5 % in CrystalMark itself. Text: DIBENG's glyph merge loop inside DIB_ExtTextOutExt (seg 4 +1205h, 21-28 %) + GDI
font code - the blitter part was never the cost. Square / Image: DIBENG's generated blt code (a data segment, seg 19)
and KERNEL's flat `rep movsb` copy (Image 8.7 %); VMM 15-24 % throughout (the 1 ms timer CrystalMark leaves on).

**Rectangles:** GDI sent no OS_RECTANGLE (GDIINFO did not advertise it): every filled shape came as scanlines
(`OPSTAT` counters, 2D run: OS_SCANLINES 20,300, scan lists (style 5) 6,889, polylines 11,092, begin/end 4,030).
DIBENG's Output handles only styles 4, 5, 12h, 50h, 51h and returns -1 for the rest, so the driver now advertises
PC_RECTANGLE and draws OS_RECTANGLE on the screen with the blitter (interior [l, r-1) x [t, b-1), 1-pixel border in
the pen's physical colour); anything else returns -1 and GDI draws it as before. CrystalMark's squares, however, are
drawn into an **off-screen memory bitmap** (hollow brush + solid pen, 64x64) and then copied to the screen - so the
cost is the memory -> screen BitBlt, which the CPU did (RAM read misses + uncached framebuffer stores, ~7-13 cycles
per dword).

**Paged-source copies** (blt2d `PAGED`, version 6; CMD bit 4 with a copy): the source is system RAM through a page
table in the 2 KB bit buffer (entry n = the physical address of 4 KB page n; up to 512 pages). Each 16-byte source
burst takes its page from there (one RAM read ahead; bursts are aligned, never cross a page). The driver's BitBlt
SRCCOPY from a 16 bpp top-down DIB engine bitmap to the screen: the bitmap's linear address
(GetSelectorBase(deBitsSelector) + deBitsOffset), the source rows' pages from ARTYVDD (API AX = 2: VMM
`_CopyPageTable`, service 61h; client ECX = first linear page, EDX = count, ESI = buffer linear; AX = 1 if all
present), the PTEs into the bit buffer, one blitter command. Anything else (8 bpp, bottom-up, > 2 MB, a page not
present, no hardware cursor) goes to the DIB engine. Tests: tb_blt2d (5 directed + 40 random paged copies from
scattered frames, PASS), QEMU `PGTEST` driver option (the PTE ARTYVDD returns matches the physical memory the QEMU
monitor shows at that address).

**Where CrystalMark 2D's time is** (export counters, OPSTAT, C3s9): in a 2D run the driver sees ColorInfo 24,811,
BitBlt 8,180 (only 4 from a memory bitmap to the screen - all taken by the paged blitter), SelectBitmap 3,726, Output
42,939 (4,124 rectangles, all into memory bitmaps), DibBlt 783, StretchDIBits 259, StretchBlt 249. CrystalMark draws
nearly everything into memory bitmaps with GDI / DIBENG on the CPU; the screen side is small. A display-side blitter
cannot speed that up (nor could a 1995 accelerator card); its scores follow the CPU and memory (tasks #39, #42, #38).
The everyday gains stay: on-screen rectangles, memory -> screen BitBlts, fills, copies, text. Clean driver (no
diagnostics): `make B=../../build/drv/final ASDEFS="--defsym NOLOG=1"` (+ ARTYVDD.VXD with the page API).

## DirectDraw: the blitter shared with the HAL, and the display registers (D3 / D4, 14 Dec 2026)

docs/DIRECTDRAW.md is the spec; this is what the blitter side looks like.

**Registers added on the blitter's page** (E0FFF000h; pc_soc.v, asvga.v, svga_scanout.v; ASVGA index 28h bit 3 says
they are there):

| Address | Access | Meaning |
|---|---|---|
| E0FFF060h | write | display start: byte offset in video memory (bits 23:4; 16-byte units). One store flips the page: the scanout takes it at its once-a-frame reload (the end of the 8-line FIFO reset after the vertical sync), as it takes the VBE X/Y offsets. It replaces the VBE offsets until X_OFFSET, Y_OFFSET or ENABLE is written again. Sets flip pending. |
| E0FFF064h (any of 060h-07Fh) | read | status: { D3h, 0, flip pending (bit 17), in vertical blank (bit 16), 0, scan line (bits 11:0) }. The line counts from the first visible line on through blanking; the sample is taken at each line's start in the pixel clock and crosses to the bus by a toggle. Flip pending clears at the end of the first FIFO-reset window that began after the write (a write during a window waits for the next one). |

Read the status at 064h, not 060h: a CPU load from the address it has just stored to may be handed the stored value
(store-to-load forwarding). And a load may pass an older store to another address (core 3), and the 060h store
reaches the scanout through mem_map / c3_cross while status reads are answered on the bus side: right after a flip,
the status may still say "not pending". ARTYDD32 counts a flip pending until it has seen the bit set once (or 2 ms).

**Video memory** (H3): ASVGA VIDEO_MEMORY_64K (index 10) = 255 on core 3 - the 16 MB window less its last 64 KB
(the register page) = 16 320 KB, which the VBE BIOS reports and ARTYSVGA maps (it reads index 10; at most 255; 0 =
2 MB). The blitter's DST / SRC are 24-bit and cover all of it. Core 2 keeps 2 MB.

**The blitter lock.** GDI's side (ARTYSVGA, 16-bit, under the Win16 lock) and the DirectDraw HAL (ARTYDD32, on
game threads, without it) share the blitter. A lock word in the DirectDraw block (blk_t.blt_lock, B_LOCK = 524) is
held from before the first register or bit-buffer write to just after the CMD write: GDI takes it with XCHG
(`blt_grab`, spinning; after ~4M tries it goes on anyway), waits for the blitter to be idle (a HAL blit may still
run), writes, releases (`BLT_DROP`), then waits for its own operation as before. The HAL takes it with XCHG, checks
idle, writes, releases, and returns while the blit runs; it never waits while holding the lock. Busy: Lock, Flip,
GetBltStatus and the next Blt answer WASSTILLDRAWING (DirectDraw retries with its WAIT flags). The HAL reads the
status as two 16-bit loads (as GDI's BR_STATUS does): a dword load right after the CMD store would be forwarded.

**HAL blits** (D4): COLORFILL and SRCCOPY between video-memory surfaces of the display's format, no stretch, each
clip rectangle in turn (only the first may answer WASSTILLDRAWING). Caps: DDCAPS_BLT | BLTCOLORFILL | BLTQUEUE,
dwRops = SRCCOPY - only with the blitter there (copies need version 3). Once acceleration goes off (either side's
timeout or a lost ID: blk_t.blt = 0) the HAL fills and copies with the CPU, so a game keeps working. Copies from
system memory stay DirectDraw's (CPU): see docs/KNOWN_ISSUES.md.

**Tests**: sim/svga_dd (scanout + asvga: status lines, vertical blank, flip pending and the frame that shows it,
writes swept across the window's end, 640x480 and 1024x768; mutants fail it), sim/svga_dd/dd_soc.S in the core 3
SoC (registers, signature, 600 lines in order, vertical blank 480..0, flips cleared at line 500; a wiring mutant
fails it), QEMU MODESW / DDTEST with `DD_FAKEBLT` (the HAL's Blt path with the CPU), DDTEST on the board.
