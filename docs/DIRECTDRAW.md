# DirectDraw for the Windows 95 display driver (spec, draft 2, 14 Dec 2026)

Decided 14 Dec 2026: D1-D5 approved; D6 (H4 colour key, H5 low-resolution modes) left out for now; video memory
16 MB if it costs no FPGA area (it does not: H3 below).

Goal: DirectX 5 / 6.1 games (first: Red Alert, `ra95.exe`) run on the board's own Windows 95 display driver, with
the board's hardware doing what it can (page flips, fills, copies, the cursor) and DirectX's software path (HEL) doing
the rest. No 3D: Direct3D keeps its software renderers.

Today: ARTYSVGA.DRV has no DirectDraw interface (no DCI either). From a 16-bit desktop, Red Alert's switch to 256
colours hangs with a white screen (the driver cannot change colour depth without a restart); from a 256-colour
desktop it stops with "Unable to allocate primary video buffer" (DirectDraw finds no way to the screen memory).

Our own code throughout. Facts about the interfaces come from public headers (Wine / ReactOS `ddrawi.h`, read only)
and MIT-licensed drivers (JHRobotics vmdisp9x / VMHal9x, read for facts, not copied). No Microsoft DDK sample code.
Things the sources leave open are marked **[check]**: each is settled by a QEMU experiment before code depends on it.

## 1. What the user sees

- DirectX games start, switch the screen to their own mode (e.g. 640x480 256 colours from a 640x480 High Color
  desktop) and back to the desktop on exit, without a restart. Alt+Tab out of a game and back works (surfaces are
  restored, as DirectX expects).
- Display > Settings changes resolution **and** colour depth without a restart.
- `dxdiag` shows DirectDraw acceleration available, the video memory size, and passes its DirectDraw test.
- Windows' desktop, full-screen DOS and everything that works now keep working.

Not covered: Direct3D hardware (no 3D hardware), overlays and video ports (no overlay plane: video players use the
HEL's software path), gamma ramps, a second monitor, 24/32-bit colour.

## 2. What the hardware has, and what this spec adds

Already there (docs: ACCEL_2D.md, VBE_TESTING.md):

| Feature | Hardware | Used for |
|---|---|---|
| Page flip | display start (VBE X/Y offset), taken once per frame at vsync end | Flip |
| Vertical blank | 3DAh bit 3 = vsync pulse only (2-6 lines) | WaitForVerticalBlank (coarse) |
| Fill | blitter solid fill, 8/16 bpp | Blt COLORFILL |
| Copy in video memory | blitter copy, any alignment, overlap-safe | Blt SRCCOPY VRAM to VRAM |
| System memory to screen | blitter paged copy (page table from ARTYVDD) | Blt SRCCOPY system memory to VRAM |
| Cursor | 32x32 hardware cursor | GDI cursor never touches a DirectDraw surface |
| Video memory | 16 MB window at E0000000h (DDR3), 2 MB reported and mapped | primary + offscreen surfaces |

Hardware additions (section 7), small, all on the blitter's register page:

- **H1** a status register: current scan line, "in vertical blank" (the whole blanking period, not only the sync
  pulse), "flip pending". Gives GetScanLine, a reliable WaitForVerticalBlank and GetFlipStatus.
- **H2** a one-write display start register (24-bit byte offset), so a flip is one atomic store (today X and Y are
  two writes and a frame can catch them half done).
- **H3** report 16 320 KB of video memory instead of 2 MB (a parameter: the window already holds 16 MB; the last
  64 KB stay unreported because the register page is the window's last 4 KB). No FPGA area.
- **H4 (optional)** colour-keyed copy in the blitter (skip destination pixels whose source equals a key): sprites.
- **H5 (optional)** low-resolution modes by pixel and line doubling in the scanout: 320x200, 320x240, 400x300,
  512x384, and 640x400 (in 640x480 timing, letterboxed). Many DirectX games ask for 320x240 or 640x400.

H4 and H5 cost area on a chip that is at 98.65% of slices with CD_AUDIO: **user decision** (section 10).

## 3. Phases

| Phase | What | Where tested first |
|---|---|---|
| D1 | colour-depth changes without restart (ReEnable), INF modes, failing cleanly | QEMU |
| D2 | DirectDraw HAL core: escapes, shared block, ARTYDD32.DLL, primary, heap, mode list, Lock, Flip, palette, vblank by 3DAh | QEMU (Bochs VBE: flips work there) |
| D3 | H1 + H2 + H3 hardware, HAL uses them | sim, then board |
| D4 | blitter in the HAL: COLORFILL, VRAM copy, system memory copy, asynchronous status, shared blitter lock | board (QEMU has no blitter: HAL falls back to NOTHANDLED) |
| D5 | GetDriverInfo (free memory), DCI pass-through, dxdiag clean, docs | QEMU + board |
| D6 | optional H4 (colour key) / H5 (low-res modes), each with its HAL part | sim, then board |

D1 + D2 alone should run Red Alert (software blits, hardware flips). D3 is one board build; D4 is driver only.

## 4. Mode changes (D1)

ARTYSVGA already changes resolution on the fly (`ReEnable`, C1_REINIT_ABLE); a colour-depth change returns 0
(= restart). D1 makes ReEnable handle depth too:

1. ValidateMode accepts 640/800/1024 x 8/16 (as now; plus the H5 modes once they exist).
2. ReEnable reads the new mode from ARTYVDD (GET_DISPLAY_CONFIG, as now), excludes the cursor, then rebuilds the
   PDevice for the new depth: GDIINFO bit and plane counts, palette fields (dpNumPalReg, RC_PALETTE), the DIB engine
   flags (PALETTIZED for 8 bpp, FIVE6FIVE for 16), the colour table, the 8-bit DAC, the cursor colours (the hardware
   cursor stores RGB, so it only needs re-reading), and the blitter's depth bit. On any failure it sets the old mode
   back and returns 0.
3. After every Enable and ReEnable the DirectDraw info is pushed again (section 5.4), if DirectDraw is attached.
4. The INF lists every mode the driver can set; `ExtModeSwitch` is removed (it means "mode switch needs restart").

**[check]** (D1's first step, QEMU): whether Windows 95 OSR2 calls ReEnable or Disable+Enable for a depth change
made by ChangeDisplaySettings and by DirectDraw's SetDisplayMode, and whether it does so at all (Microsoft's own
sample says Windows 95 needs a reboot for depth changes; DirectDraw games do it anyway). A test program,
`MODESW.EXE`, does 640x480x16 -> x8 -> x16 -> 800x600x8 -> back, through both paths, and logs each step to port
E9h. If Windows refuses depth changes outside DirectDraw, Display > Settings keeps its restart and only DirectDraw
gets on-the-fly depth changes.

**Measured 14 Dec 2026** (QEMU, Windows 95 OSR2 + DirectX 5, today's driver, MODESW): ChangeDisplaySettings to
another depth returns 1 (DISP_CHANGE_RESTART) without calling the driver at all (only ValidateMode); same-depth
resolution changes go through ReEnable as before. DirectDraw (no HAL) SetDisplayMode 640x480x8 fails with
DDERR_GENERIC, again after ValidateMode only; a 640x480x16 primary surface works through the HEL. So Display >
Settings keeps its restart for depth changes (Windows' rule, not the driver's), and depth changes for games come only
through DirectDraw with our HAL (D2): D1's ReEnable work is for that path and is tested with D2.

Whatever happens, a request the driver cannot meet fails with an error the program sees; it never leaves a white
screen (today's hang is the failing depth change: D1 fixes it even before D2).

## 5. The DirectDraw HAL (D2)

### 5.1 Pieces

- **ARTYSVGA.DRV** (16-bit, existing): gets a `Control` (Escape) handler of its own, builds the DirectDraw info,
  owns the shared block. Escapes other than below still go to the DIB engine.
- **ARTYDD32.DLL** (new, 32-bit): the callbacks DirectDraw calls on the game's thread. Written in C (freestanding,
  no C library, `i686-w64-mingw32-gcc`, our own headers with only the structures and offsets we use, each checked
  by `_Static_assert` against the offsets below). Exports `DriverInit@4`.
- **ARTYVDD.VXD** (existing): unchanged in D2; D4 uses its page-table service from the DLL as the GDI side does now.
- **Shared block**: one 4 KB block allocated by ARTYSVGA in the shared arena (linear address >= 80000000h, reachable
  from every process; the DLL's own data is per process on Windows 95 and holds nothing). Holds the mode, the
  screen's linear address and pitch, the callback addresses the DLL fills in, the flip state, the blitter lock, the
  colour keys and a log ring.

### 5.2 Escapes (ARTYSVGA `Control`)

| Escape | Answer |
|---|---|
| QUERYESCSUPPORT (8) for DCICOMMAND (3075) | 0100h (= DD_HAL_VERSION) |
| DCICOMMAND, `dwVersion` 0200h, DDNEWCALLBACKFNS (12) | keep DirectDraw's SetInfo entry point; 1 |
| DCICOMMAND, DDVERSIONINFO (13) | `dwHALVersion` = 0700h; 1 |
| DCICOMMAND, DDGET32BITDRIVERNAME (11) | `"ARTYDD32.DLL"`, `"DriverInit"`, context = shared block's linear address; 1 |
| DCICOMMAND, DDCREATEDRIVEROBJECT (10) | build DDHALINFO, call SetInfo(info, FALSE), output = hInstance; 1 |
| DCICOMMAND with another `dwVersion` | to the DIB engine (DCI, D5) |
| anything else | to the DIB engine, as now |

The order DirectDraw sends these in is not documented: each works in any order, and DDCREATEDRIVEROBJECT before
DriverInit has run fails (returns 0).

### 5.3 DDHALINFO

- `vmiData`: `fpPrimary` = the screen's linear address; width, height, pitch = the DIB engine's (they must match);
  `ddpfDisplay` = 8 bpp palettized, or 16 bpp RGB 565 (masks F800h/07E0h/001Fh); `dwOffscreenAlign` = 16 (the
  scanout and flips need 16-byte starts); one heap: linear, from the end of the visible screen (rounded up to 4 KB)
  to the end of video memory, minus 4 KB kept for the driver. (No rectangular heap: the blitter takes any pitch.)
- Mode list: every mode ValidateMode accepts, pitches = width x bytes per pixel, 8 bpp ones flagged PALETTIZED,
  refresh 60; `dwModeIndex` = the current one.
- `dwFlags` = ISPRIMARYDISPLAY | MODEXILLEGAL | GETDRIVERINFOSET (D5).
- Caps (D2, before the blitter): `DDCAPS_PALETTE`, `DDCAPS_READSCANLINE` (D3), `dwCaps2` none,
  `dwPalCaps` = 8BIT | PRIMARYSURFACE (8 bpp modes only), `ddsCaps` = PRIMARYSURFACE | OFFSCREENPLAIN | FLIP |
  FRONTBUFFER | BACKBUFFER | PALETTE | VIDEOMEMORY, `dwVidMemTotal` / `dwVidMemFree` = heap size.
- Caps added in D4: `DDCAPS_BLT | BLTCOLORFILL | CANBLTSYSMEM | BLTQUEUE`, ROPs = SRCCOPY only (fills go
  through COLORFILL). H4 adds `DDCAPS_COLORKEY`, `dwCKeyCaps` = SRCBLT. No stretch, no mirroring, no FX.
- No 3D: the Direct3D pointers stay 0 and no 3D caps are set.

### 5.4 Callbacks (all 32-bit in ARTYDD32 unless noted)

| Callback | Does |
|---|---|
| DestroyDriver (16-bit) | forget SetInfo; flip back to the GDI screen |
| CanCreateSurface | accepts the display's own pixel format; refuses others (DDERR_INVALIDPIXELFORMAT): system-memory surfaces of other formats are the HEL's |
| CreateSurface | sets pitch = width x Bpp rounded up to 16 and asks DirectDraw to allocate from the heap (PLEASEALLOC); flip chains get the display pitch |
| DestroySurface | drops the surface's colour key |
| Lock | if a blit or flip using the surface is still running: WASSTILLDRAWING; else NOTHANDLED (DirectDraw computes the pointer) |
| Unlock | nothing |
| Flip | WASSTILLDRAWING if a flip is still pending; else writes the target's start (VBE offsets in D2, H2 in D3), marks the flip pending; honours NOVSYNC |
| GetFlipStatus | CANFLIP: busy if a flip or blit is pending; ISFLIPDONE: busy until the start was taken (D2: until the next vertical blank by 3DAh; D3: H1's bit) |
| WaitForVerticalBlank | BLOCKBEGIN / BLOCKEND / TESTVB, polling 3DAh bit 3 (D2) or H1 (D3) |
| GetScanLine | D2: NOTHANDLED; D3: H1's line, VERTICALBLANKINPROGRESS in blanking |
| SetEntries (palette) | 8 bpp primary: writes the DAC (3C8h/3C9h, 8-bit values) and the driver's palette copy, so the desktop's palette comes back on exit **[check]** whether DirectDraw restores it itself |
| SetExclusiveMode, FlipToGDISurface | note the state; flip back to the GDI screen |
| SetColorKey | keeps the key in the shared block (used by H4 blits) |
| Blt | D2: NOTHANDLED (HEL). D4: section 6 |
| GetBltStatus | D4: busy while the blitter is |
| SetMode | not set (DirectDraw changes modes through the display driver, section 4) |
| GetDriverInfo (D5) | Miscellaneous callbacks: GetAvailDriverMemory; every other GUID: CURRENTLYNOTAVAIL |

After every Enable / ReEnable while DirectDraw is attached, ARTYSVGA rebuilds DDHALINFO for the new mode and calls
SetInfo(info, TRUE); games see their surfaces lost and restore them.

### 5.5 Sharing the screen with GDI

- The hardware cursor means DirectDraw's direct screen access never has to exclude a software cursor; the cursor
  stays GDI's (games hide it).
- While a game owns the screen, GDI must not draw on it: DirectDraw marks the PDevice busy **[check]** how, and the
  driver's own accelerated paths (BitBlt, ExtTextOut, Output) honour the same flag as the DIB engine does.
- Full-screen DOS switching (INT 2Fh 4001h/4002h, ARTYVDD) also flips back to the GDI screen first and tells
  DirectDraw surfaces are lost.

## 6. The blitter in the HAL (D4)

- **Blitter lock**: the GDI side (16-bit, runs under Windows' Win16 lock) and the HAL (32-bit, on game threads,
  without it) share one blitter. A lock word in the shared block, taken with `lock cmpxchg`: GDI takes it, runs its
  synchronous blit, waits idle, releases; the HAL takes it, waits idle if needed, starts its blit and releases at
  once (the blit runs on). The HAL never waits for GDI: lock taken -> WASSTILLDRAWING, or a short spin with
  DDBLT_WAIT.
- **Blt**, handled when both surfaces are video memory or the source is system memory, no clipper list other than
  one rectangle, same sizes (no stretch), same pixel format:
  - COLORFILL: solid fill.
  - SRCCOPY VRAM to VRAM: copy (overlap-safe, so scrolling within one surface works).
  - SRCCOPY system memory to VRAM: paged copy (page table of the source rows from ARTYVDD, as GDI's DIB path does),
    if the source is locked in memory **[check]** DirectDraw's guarantee; otherwise NOTHANDLED.
  - With H4: KEYSRC / KEYSRCOVERRIDE copies.
  - Everything else: NOTHANDLED (the HEL does it with the CPU).
- Asynchronous: Blt returns while the blitter runs; Lock, Flip, GetBltStatus and the next Blt check it. One blit in
  flight (the blitter has no queue).
- If the blitter times out (as the GDI side does now: ~4M polls), acceleration turns off and every Blt is NOTHANDLED.

## 7. Hardware (D3, D6)

All on the blitter's 4 KB register page (E0FFF000h), so the 32-bit DLL reaches it through the mapping the driver
already makes. Exact offsets are picked when D3 starts, from the free ones in `blt2d.v` / `pc_soc.v`.

- **H1 status** (read): bits 11:0 current scan line (0 = first visible line; counting through blanking), bit 16 in
  vertical blank (first blank line after the picture to the first visible line), bit 17 flip pending (set by an H2
  write, cleared when the scanout takes the new start). Taken across from the 75 MHz pixel clock domain through a
  Gray-coded or handshake synchronizer.
- **H2 display start** (write): 24-bit byte offset (low 4 bits ignored), sets flip pending; the scanout takes it at
  its once-per-frame reload, as it takes the VBE offsets now. The VBE X/Y offset path stays (DOS, VBE 4F07h); the
  last one written wins.
- **H3**: `VRAM_64K` = 255 (16 320 KB). The VBE BIOS (TotalMemory) and ARTYSVGA report and map that; the window's
  last 64 KB, holding the register page, are never part of video memory. The VBE BIOS clears all reported video
  memory at every mode set (`vbe.S` 4F02h): 8x more than now, measured in D3 (estimate: tens of ms per mode set).
- **H4 colour-key copy** (optional): a copy mode whose writes drop each pixel equal to a key register (8 or 16 bits)
  by clearing its byte enables. Source in video memory or system memory (paged).
- **H5 low-resolution modes** (optional): scanout pixel doubling (each pixel twice) and line doubling (each line twice)
  in the existing 640x480 / 800x600 / 1024x768 timings: 320x200 (in 640x400, letterboxed), 320x240, 400x300,
  512x384, 640x400 (letterboxed). ASVGA accepts them; ValidateMode, the INF and the mode list gain them.

Each gets a simulation test with a mutant that fails it (sim gate), before any board build. Area and timing are
checked on a fit build at SYS90; with CD_AUDIO a miss goes to SYS85 (rule from 14 Dec).

## 8. Tests

- **DDTEST.EXE** (ours, Win32, mingw): goes through every callback with checks: create primary + 2 back buffers,
  write patterns through Lock and read them back, flip 120 times and count frames by WaitForVerticalBlank (expect
  60/s), GetFlipStatus sequence, GetScanLine increasing within a frame, fills and copies (VRAM, system memory,
  overlapping) compared pixel by pixel against the CPU's own result, colour keys (H4), palette set and read back by
  the DAC, mode switch 16 -> 8 -> 16 bpp and lost-surface restore, free memory. Prints PASS / FAIL per check on
  screen and to port E9h. Runs in QEMU (no blitter: blitter checks are skipped and reported) and on the board.
- **MODESW.EXE** (D1): section 4.
- `dxdiag` DirectDraw tests.
- Games: Red Alert (`ra95.exe`) first; then whichever other DirectX games the user has.
- The existing driver checks (CrystalMark 2D, full-screen DOS switching, resolution changes, Winamp) as regression.

## 9. Docs

README (Win95 drivers): DirectDraw support, colour-depth changes, the INF change. ACCEL_2D.md: the HAL's use of the
blitter and the lock. New hardware registers in ACCEL_2D.md. KNOWN_ISSUES.md: what stays HEL-only.

## 10. Decisions (14 Dec 2026)

1. D6 (H4 colour-key copy, H5 low-resolution modes): left out for now.
2. Video memory: 16 MB if it costs no FPGA area. It does not (H3 is a parameter): 16 320 KB.
3. D1 and D2 start now (driver only, QEMU), alongside the CD audio work; D3 waits for the CD audio board build.

## 11. As built (D2-D5, 14 Dec 2026)

Where the build differs from the spec above, or fills in what it left open:

- **ARTYDD32.DLL in the shared arena.** ddraw.dll checks the HAL's callbacks with `IsBadCodePtr` in the
  application's process, but DDHELP loads the 32-bit driver. Windows 95 loads a DLL into the shared arena (same
  address in every process) when all its sections are shared: `dd32/peshare.py` sets `IMAGE_SCN_MEM_SHARED` on every
  section but `.reloc` after the link (base 0xB7A00000). Without it DirectDraw silently used the HEL (system-memory
  surfaces). The DLL's statics are therefore shared too (one copy for all processes), which is what the callbacks
  want.
- **H1 / H2 addresses** (section 7): H2 display start = write E0FFF060h; H1 status = read E0FFF064h (any of
  060h-07Fh), { D3h signature, flip pending bit 17, vertical blank bit 16, scan line bits 11:0 }. ASVGA index 28h
  bit 3 = the registers are there. Details: docs/ACCEL_2D.md, last section.
- **Flip pending and load ordering.** A load can pass the 060h store on core 3, so right after a flip the status
  may still say "not pending": ARTYDD32 counts a flip pending until the hardware has shown it once, or 2 ms.
- **The driver is a Windows 4.0 module** (NE expected version 0x400, `mkne.py --winver`). Marked 3.10, GDI
  reported DRIVERVERSION 0x30A and CAPS1 without C1_COLORCURSOR until the first ReEnable; DirectDraw's 16-bit side
  changes the colour depth itself only for a driver of version 4.0 or later with C1_REINIT_ABLE (and the DIB
  engine), and otherwise passes the change to USER, which answers RESTART: every DirectDraw depth change after
  boot failed with DDERR_GENERIC until something (Display properties, a ChangeDisplaySettings) had changed the depth
  once. QEMU: DDTEST's first change failed before (four runs), works after.
- **GetScanLine / DDCAPS_READSCANLINE**: only with the D3 hardware (ASVGA 28h bit 3); otherwise not offered.
- **D4 caps**: DDCAPS_BLT | BLTCOLORFILL | BLTQUEUE, SRCCOPY. The HAL takes clip lists rectangle by rectangle. With
  acceleration off it fills and copies with the CPU itself.
- **Copies from system memory** (added 14 Dec 2026, driver only): with blitter version 6 (paged source) the caps add
  DDCAPS_CANBLTSYSMEM, dwSVBCaps = DDCAPS_BLT and SRCCOPY in dwSVBRops. ARTYDD32 gets the source's physical pages
  from ARTYVDD by `DeviceIoControl` on `\\.\ARTYVDD` (code 1, `_CopyPageTable` in the caller's context; one handle per
  process, the DLL's statics being shared), writes them into the page table on the register page (512 entries,
  2 MB of source at most) and runs the blitter's paged copy, holding the blitter lock across the rectangles (the
  table shares the 2 KB bit buffer with GDI's text). **Synchronous**: Blt returns once the blitter is done, since
  DirectDraw locks system-memory surfaces without the driver and the game may write the source right after Blt;
  the pages are seen present, not locked (as GDI's memory -> screen BitBlt). Copies under 4 KB, a source over
  2 MB or with a page not present: the CPU in the HAL (after waiting for the blitter, to keep the order). The
  shared block counts each kind of Blt (`st[]`, logged at DestroyDriver). DD_FAKEBLT runs the same register values
  through a CPU model of the paged copy, so QEMU tests them (DDTEST: 31 pass; a mutant source offset fails).
- **GetDriverInfo** (D5): set (GETDRIVERINFOSET); answers every GUID with CURRENTLYNOTAVAIL. GetAvailDriverMemory
  is not needed: DirectDraw counts its heap's free memory itself.
- **DCI**: DCICOMMAND with a version other than DirectDraw's goes to the DIB engine (as specified); nothing else.
- **Tests**: MODESW.EXE (mode changes, flips, blits against the CPU), DDTEST.EXE (section 8's list, PASS / FAIL /
  SKIP per check, C:\DDTEST.LOG, a message box), both built by `make -C drivers/win95`; `DD_FAKEBLT` driver option
  for QEMU. RTL: sim/svga_dd (unit, 640x480 + 1024x768, mutants) and sim/svga_dd/dd_soc.S (core 3 SoC).
