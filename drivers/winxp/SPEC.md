# Spec: our own Windows 2000 / XP display driver for the ASVGA hardware

Status: **accepted with the decisions below, 12 Dec 2026.** Code: `drivers/winnt/` in core3, branch `winnt`
(worktree `core3-winnt`). Work files: `core3-work/runs/xpvideo/`.

## Decisions (user, 12 Dec 2026)

| # | Question (section 6) | Decision | Effect on this spec |
|---|---|---|---|
| 1 | 2000 / XP | **both** | every QEMU and board step runs on both |
| 2 | default mode | **1024 x 768 x 16** | INF `DefaultSettings` 1024 / 768 / 16. Leaves 512 KB of video memory spare. |
| 3 | 8 bpp | **test lightly** | 8 bpp: mode set, palette test, one GDITEST pass. The full stress runs are 16 bpp only. |
| 4 | DirectDraw | **wanted** | now **phase 4** (section 5). Page flipping needs two frames in 2 MB: possible at 640x480 and 800x600 (both depths) and 1024x768x8, **not at 1024x768x16** (1.5 MB a frame). At 1024x768x16 DirectDraw offers the primary surface only (lock, no flip, no back buffer). |
| 5 | install | **our own installer** (`ARTYINST.EXE`) | install path 3 of 2.9 becomes the main path and is part of P0 / P1; the manual paths stay as documented fall-backs |
| 6 | compiler | `gcc-mingw-w64-i686` approved; **the user runs the install** (sudo needs a password) | until then: everything that does not need the compiler |
| 7 | names | ARTYSVGA.SYS, ARTYDISP.DLL, "Arty 7 SVGA w HW Acceleration" | as written |
| 8 | place | `drivers/winnt/` in core3 | as written |
| 9 | #61 glyph cache | **planned with this driver** | now **phase 3b**, with its own hardware step **H1** and sim gate (section 5.1) |
| 10 | 24 / 32 bpp, more memory | **out of scope** | as written |

Phase order now: P0 tools + installer, P1 unaccelerated, P2 fills / copies / cursor, P3 text (mono expansion from the
bit buffer), **H1** blitter hardware for the glyph cache (RTL, own sim gate), **P3b** glyph cache in the driver,
**P4 DirectDraw**, P5 board validation and speed, P6 (optional) the rest of the old phase 5.

Spare video memory at the default mode is 512 KB, shared by the glyph cache (P3b) and DirectDraw surfaces (P4). Plan:
the glyph cache takes a fixed 128 KB at the top of video memory; the rest is for DirectDraw / device bitmaps.

Sources read (core3 repo, branch newcore): `hw/rtl/port/asvga.v`, `hw/rtl/port/blt2d.v`,
`hw/rtl/port/svga_scanout.v`, `hw/rtl/top/pc_soc.v` (register page, hardware cursor),
`hw/rtl/cpu/core3/c3_dmem.v` / `c3_mem.v` (caching, store-to-load forwarding), `docs/ACCEL_2D.md`, `docs/VGA_OWN.md`,
`docs/VGA_BIOS_IMPL.md` 8.5, `docs/VBE_TESTING.md`, `docs/TASKS.md` (#41, #51, #55, #61, #65),
`drivers/win95/` (ARTYSVGA.DRV, ARTYVDD.VXD, the INF, the Makefile), `core3-work/runs/pentium_spec.md` (B0 notes).

Items marked *(to confirm)* are things I believe but did not check against a running system. Each has a step in
the plan that checks it.

---

## 0. Summary

- Two files, as every Windows 2000 / XP display driver of that era: a **video miniport** (`ARTYSVGA.SYS`, kernel
  driver, talks to the hardware) and a **display driver** (`ARTYDISP.DLL`, loaded by the graphics engine, does the
  drawing). The XP Driver Model (XPDM). Windows 2000 and XP load the same binaries.
- The miniport sets modes by writing the **DISPI registers at 1CEh / 1CFh directly**. No int 10h / VBE.
- The primary surface is an **engine-managed bitmap over the linear framebuffer** (E0000000h). GDI's own software
  drawing (`Eng*`) does everything we do not accelerate. That is phase 1, and it already gives a working desktop.
- Phase 2 adds blitter fills, screen-to-screen copies and the hardware cursor. Phase 3 adds text through mono
  expansion. Everything stays **synchronous**: the driver waits for the blitter before it returns, as the Windows 95
  driver does.
- Build on this PC with **MinGW-w64 (i686) and its public-domain DDK headers**, our own import lists for
  `videoprt.sys` / `win32k.sys`, and a small Python tool for the PE checksum. No Microsoft tools. The fallback is the
  free WDK 7.1 compiler under Wine. Neither is installed now (`i686-w64-mingw32-gcc` is missing, `wine` 10.0 is
  installed).
- Develop and test in **QEMU with `-vga none -device isa-vga,vgamem_mb=2`**. That puts the same DISPI registers and a
  2 MB linear framebuffer at **E0000000h**, like the board (checked: `info mtree` shows `vga.vram`
  e0000000-e01fffff). QEMU has no blitter and no hardware cursor. The driver detects that and falls back.
- Install: a root-enumerated display device from our INF, through **Add Hardware > manual > Have Disk** (or our own
  small installer). If XP shows a "Standard VGA" devnode with ID `*PNP0900`, the INF matches it too, and "Update
  Driver" is the easier path. Which one applies is checked first in QEMU (step T0).
- The board part waits for Windows 2000 / XP itself to run on the board (#65, step B2).

---

## 1. The hardware the driver sees

### 1.1 Mode registers (ASVGA, `asvga.v`)

| Index | Name | Notes |
|---|---|---|
| 0 | ID | reads **B0C5h**. QEMU also reads B0C5h, so the ID does **not** tell the two apart. |
| 1, 2, 3 | XRES, YRES, BPP | with ENABLE bit 1 (GETCAPS) set, reads return the maxima: **1024 / 768 / 16** |
| 4 | ENABLE | bit 0 on, bit 1 GETCAPS, bit 5 8-bit DAC, bit 6 LFB, bit 7 no clear. Our hardware never clears memory. |
| 5 | BANK | the A0000h window bank (only without bit 6). The driver does not use it. |
| 6, 7 | VIRT_WIDTH, VIRT_HEIGHT | pitch = VIRT_WIDTH x bytes per pixel |
| 8, 9 | X_OFFSET, Y_OFFSET | display start (panning, page flip) |
| 10 | VIDEO_MEMORY_64K | **32 = 2 MB** (read only) |
| 20h-24h | picture position | set by BIOS Setup (#49). **The driver must not touch them.** |
| 28h | features | **0007h** on our board (bit 0 bank window, bit 1 SVGA retrace in 3DAh, bit 2 8-bit DAC read-back); **0 in QEMU** (unused indices read 0) |

Access: word OUT to 1CEh (index), then word OUT to 1CFh (data). The CPU splits the word at the odd port 1CFh into
two byte accesses; `asvga.v` puts them back together. `VideoPortWritePortUshort(0x1CF, v)` therefore works on the
board and in QEMU without special code.

Mode set order (the same as the VGA BIOS and the Windows 95 driver):
ENABLE = 0; BPP; XRES; YRES; BANK = 0; VIRT_WIDTH = XRES; VIRT_HEIGHT = 2 MB / pitch; X_OFFSET = Y_OFFSET = 0;
ENABLE = 01h | 40h (LFB) | 80h (no clear) | 20h (8-bit DAC, at 8 bpp).

### 1.2 What the scanout can show (`svga_scanout.v`)

Only these. Anything else is "not shown" (black):

| Resolution | 8 bpp (palette) | 16 bpp (RGB 5:6:5) | Pitch at 8 / 16 bpp | Frame size at 16 bpp | Refresh |
|---|---|---|---|---|---|
| 640 x 480 | yes | yes | 640 / 1280 | 600 KB | 60 Hz |
| 800 x 600 | yes | yes | 800 / 1600 | 938 KB | 60 Hz |
| 1024 x 768 | yes | yes | 1024 / 2048 | 1.5 MB | 60 Hz |

- No 15 bpp (5:5:5), 24 bpp or 32 bpp. `asvga.v` stores those BPP values, but the scanout does not show them.
- The display start and the pitch are used in **16-byte steps** (the scanout fetches 16-byte DDR lines). All six
  pitches are multiples of 16.
- Video memory 2 MB. Free memory beyond the visible frame: 1.4 MB at 640x480x16, 1.06 MB at 800x600x16, 512 KB at
  1024x768x16 (more at 8 bpp).

### 1.3 The register page E0FFF000h (`pc_soc.v`, `blt2d.v`)

The last 4 KB page of the 16 MB framebuffer window. It sits above the 2 MB of video memory.

| Offset | Read | Write |
|---|---|---|
| 000h | ID / STATUS: `{ 2D42h, version, 7 x 0, busy }`. Version 6 today (2 fill, 3 + copy, 4 + cursor, 5 + mono expand, 6 + paged source). | CMD (starts an operation; ignored while busy) |
| 004h | DST | byte offset of the destination's top-left pixel |
| 008h | SRC | copy: byte offset of the source; expand: bit address in the bit buffer |
| 00Ch | PITCH | `[15:0]` destination pitch, `[31:16]` source pitch (bytes) |
| 010h | SIZE | `[15:0]` width in pixels, `[31:16]` height in rows |
| 014h | COLOR | fill colour / expand foreground |
| 018h | BG | expand background (opaque) |
| 01Ch | aux (board diagnostics) | - |
| 040h | - | cursor enable `[0]` |
| 044h | - | cursor position `{ y[15:0], x[15:0] }`, signed (may start above / left of the screen) |
| 050h-05Ch | - | the cursor's 4 XOR colours, 24-bit RGB |
| 100h-27Ch | - | cursor image: 32 AND rows, then 32 rows of colour-code bit 0, then 32 rows of bit 1 (pixel 0 = bit 31) |
| 800h-FFFh | - | mono bit buffer, 2 KB (write only; only while the blitter is idle). With paged copies: page table. |

On core 3 any read in the page returns blitter register `address[4:2]` (the registers repeat every 32 bytes).

CMD: `[1:0]` 1 fill, 2 copy, 3 mono expand; `[2]` 16 bpp (else 8); `[3]` expand opaque; `[4]` paged system-RAM source
(copy only). Copies are overlap-safe (the blitter runs backwards when DST > SRC). Only 8 and 16 bpp. No raster
operations other than "copy the source" and "solid colour", no patterns, no transparency key, no lines.

Hardware cursor: 32 x 32. Per pixel and per colour channel: `(screen AND and_bit) XOR colour[code]`, where `code`
is 2 bits. So a mono pointer (AND + XOR, including "invert screen") fits with code 0 = 000000h and code 1 = FFFFFFh.
A colour pointer fits if its opaque part uses at most 4 colours (one per code). The colours are RGB after the palette,
so this works at 8 bpp too.

### 1.4 CPU side facts that matter

- Core 3 treats all of E0xxxxxxh as **uncached** (`c3_mem.v` `uc()`): CPU reads of the framebuffer are slow
  (Windows 95 measured ~12.5 cycles per load on core 2), stores are posted. The blitter's writes go through the L2,
  and the CPU never holds framebuffer data in its L1. So after the blitter is idle, CPU reads see its results.
- **Store-to-load forwarding (#51 history).** On core 2 a dword load right after a dword store to the same address
  took the stored value. The Windows 95 driver's status poll then read back the CMD it had just written (00000005h)
  instead of 2D42xxxxh, decided there was no blitter, and turned acceleration off. That was cause (1) of #41.
  `c3_dmem.v` says the VGA window A0000-BFFFF is never forwarded on core 3, but "the rest of c3_mem's uncached memory
  (E0xxxxxx ...) keeps the normal rules". So **on core 3 the register page can still be forwarded** *(to confirm
  with a test, T2.6)*. The NT driver therefore never reads a register at an address it has just written: it reads
  STATUS at an alias offset that is never written, **E0FFF7E0h** (reads alias to register 0; writes in 020h-7FFh go to
  the cursor, and the driver never writes 7E0h). This replaces the Windows 95 "two word reads" trick, which a C
  compiler might merge back into one dword read.

### 1.5 Detection

The ID B0C5h is the same in QEMU, so detection uses two more checks:

1. ASVGA present: index 0 reads B0C0h-B0C5h (as the Windows 95 driver). If not, the miniport fails `HwFindAdapter`
   and Windows keeps its VGA driver.
2. Our hardware: index 28h is not 0. In QEMU it reads 0.
3. Blitter: a read of E0FFF7E0h returns `2D42h` in the high half. Version >= 3: copy; >= 4: hardware cursor;
   >= 5: mono expand. In QEMU the page is outside the 2 MB of video memory and reads 0 *(to confirm: QEMU's
   unassigned-memory value)*; either 0 or FFFFFFFFh means "no blitter".

Acceleration is on only if 2 and 3 both pass. A registry value (`AccelMask`, section 2.7) can force any path off.

---

## 2. Architecture

### 2.1 The two parts

```
  applications -> GDI (win32k.sys) -> ARTYDISP.DLL (display driver, kernel mode, session space)
                                         |  DeviceIoControl-style calls (EngDeviceIoControl)
                                         v
                                      videoprt.sys -> ARTYSVGA.SYS (miniport) -> I/O ports, mapped memory
```

- **Miniport (`ARTYSVGA.SYS`)**: finds the hardware, claims its resources, lists modes, sets modes, sets the
  palette, maps the framebuffer and the register page for the display driver, and puts the hardware back to plain
  VGA when Windows needs the VGA (blue screen, shutdown, reset).
- **Display driver (`ARTYDISP.DLL`)**: describes the screen to GDI, creates the primary surface, and handles the
  drawing calls it can accelerate. It may only call `Eng*` functions (win32k exports) and talk to the miniport
  through `EngDeviceIoControl`. All hardware access in the DLL is plain memory access through the mapped pointers.

### 2.2 Miniport

`DriverEntry` fills `VIDEO_HW_INITIALIZATION_DATA` and calls `VideoPortInitialize`. Callbacks:

| Callback | What it does |
|---|---|
| `HwFindAdapter` | Detection (1.5 step 1). Claims the resources with `VideoPortVerifyAccessRanges`: I/O 1CEh-1D1h; VGA I/O 3C0h-3DFh (shared); memory E0000000h 2 MB (the framebuffer, size from index 10); memory E0FFF000h 4 KB (only if the blitter answers). Reads index 10 and 28h and the blitter ID, stores them. Reads the registry (`AccelMask`, debug level). |
| `HwInitialize` | nothing to do (the mode set does the work) |
| `HwStartIO` | the IOCTLs below |
| `HwResetHw` | ENABLE = 0 (ASVGA off, the plain VGA shows again). Called at a blue screen and at reboot, at raised IRQL, so it only writes ports. |
| `HwGetPowerState` / `HwSetPowerState` | answer "D0 only, no change" (no power management on the board) |
| `HwGetVideoChildDescriptor` | `ERROR_NO_MORE_DEVICES` (no monitor detection; no DDC on the board) |
| `HwLegacyResourceList` | the VGA ranges (3B0h-3BBh, 3C0h-3DFh, A0000h-BFFFFh) |

Providing the three PnP callbacks makes `videoprt` treat the miniport as a PnP driver on a root-enumerated devnode.
Without them it is a "legacy" miniport, which `videoprt` reports as a detected device itself. The PnP form is the
one that installs cleanly with an INF (2.6) *(to confirm in T0/T1)*.

IOCTLs (all standard, from `ntddvdeo.h`):

| IOCTL | Action |
|---|---|
| `QUERY_NUM_AVAIL_MODES`, `QUERY_AVAIL_MODES` | the 6 modes of 1.2, each `VIDEO_MODE_INFORMATION` with pitch, 60 Hz, `VIDEO_MODE_GRAPHICS | VIDEO_MODE_COLOR`, palette flag at 8 bpp, masks F800h / 07E0h / 001Fh at 16 bpp. Modes are kept only if they fit in video memory and within the GETCAPS maxima. In QEMU the list is cut to the same 6, so QEMU tests what the board can show. |
| `SET_CURRENT_MODE` | the DISPI sequence of 1.1; then clears the visible frame (CPU stores, or a blitter fill if present) |
| `QUERY_CURRENT_MODE` | the current mode |
| `RESET_DEVICE` | ENABLE = 0 |
| `MAP_VIDEO_MEMORY` / `UNMAP_VIDEO_MEMORY` | `VideoPortMapMemory` of the 2 MB framebuffer into the caller's space |
| `QUERY_PUBLIC_ACCESS_RANGES` / `FREE_PUBLIC_ACCESS_RANGES` | maps the register page (if present) |
| `SET_COLOR_REGISTERS` | palette: 3C8h index, 3C9h R, G, B. 8-bit values (8-bit DAC on). The board snoops these writes into the SVGA palette; QEMU uses ENABLE bit 5 the same way. |
| `QUERY_POINTER_CAPABILITIES` etc. | not used: the display driver programs the cursor itself through the register page |
| private `IOCTL_ARTY_GET_INFO` | ASVGA index 28h, blitter version, `AccelMask` |

**Mode set: DISPI directly, not VBE.** Reasons:
- It is six port writes. It works at any IRQL, so `HwResetHw` and the blue screen path can use the same code.
- `VideoPortInt10` would run the VGA BIOS's VBE code in V86 mode. Our VBE 4F02h clears all 2 MB in V86 with INT 15h
  block moves (slow), and it adds the BIOS as a dependency for no gain.
- VBE (through `VideoPortInt10`) stays available as a debug fallback only, not built by default.

### 2.3 Display driver

Entry: `DrvEnableDriver` returns the DDI version `DDI_DRIVER_VERSION_NT5` (both 2000 and XP accept it) and the list
of `Drv*` functions below.

| Function | Phase | What it does |
|---|---|---|
| `DrvEnablePDEV` | 1 | asks the miniport for the mode list, picks the mode in the `DEVMODE`, fills `GDIINFO` (size, 96 dpi, colour depth, palette info) and `DEVINFO` (flags below, default palette: `EngCreatePalette` `PAL_INDEXED` at 8 bpp, `PAL_BITFIELDS` F800h/07E0h/001Fh at 16 bpp) |
| `DrvCompletePDEV`, `DrvDisablePDEV` | 1 | bookkeeping |
| `DrvEnableSurface` | 1 | sets the mode (miniport), maps the framebuffer, creates the primary surface (2.4), maps the register page, reads the blitter ID |
| `DrvDisableSurface` | 1 | the reverse |
| `DrvAssertMode` | 1 | FALSE: `RESET_DEVICE` (ASVGA off). TRUE: set the mode again, reload the palette, reload the cursor image / position / enable. Used for mode changes, switching to a full-screen console *(if XP offers it, 2.8)*, and fast user switching. |
| `DrvGetModes` | 1 | the miniport's list as `DEVMODEW` entries (Display Properties shows these) |
| `DrvSetPalette` | 1 | 8 bpp: `SET_COLOR_REGISTERS` |
| `DrvBitBlt` | 2 | solid fills and screen-to-screen copies (2.5), else `EngBitBlt` |
| `DrvCopyBits` | 2 | screen-to-screen copies, else `EngCopyBits` |
| `DrvSetPointerShape`, `DrvMovePointer` | 2 | the hardware cursor (2.5), else `SPS_DECLINE` (GDI draws the pointer) |
| `DrvTextOut` | 3 | mono expansion (2.5), else `EngTextOut` |
| `DrvPaint` | 3 (maybe) | solid-colour paints over a clip region -> fills, else `EngPaint` |
| `DrvFillPath`, `DrvStrokePath`, `DrvLineTo`, `DrvStretchBlt`, `DrvAlphaBlend`, `DrvTransparentBlt`, `DrvGradientFill` | never | not hooked: GDI draws them in software straight into the framebuffer. The blitter has nothing for them. |
| `DrvSynchronizeSurface` | not needed | only if phase 5 makes the blitter asynchronous |
| `DrvGetDirectDrawInfo` / `DrvEnableDirectDraw` | 5 (optional) | see 2.8 |

`DEVINFO.flGraphicsCaps`: `GCAPS_MONO_DITHER`, `GCAPS_COLOR_DITHER`; `GCAPS_PALMANAGED` at 8 bpp;
`GCAPS_ASYNCMOVE` once the hardware cursor is used (its moves need no lock); `GCAPS_OPAQUERECT` in phase 3 (the
driver draws the opaque rectangle of `DrvTextOut` itself).

### 2.4 Surface model: engine-managed bitmap over the framebuffer

Two choices in the XP model:

- **Engine-managed surface** (`EngCreateBitmap` with `pvBits` = the mapped framebuffer, then `EngAssociateSurface`
  with the hook flags we want). GDI knows where the pixels are. Anything not hooked, GDI draws itself into the
  framebuffer. Any hooked call can be "punted" by calling the matching `Eng*` function with the same surface.
- **Device-managed surface** (`EngCreateDeviceSurface`). GDI does not know the pixels. The driver must handle every
  call, usually by wrapping a second, engine-managed bitmap for the punts.

**Recommendation: engine-managed.** The framebuffer is plain linear memory the CPU can address, and the blitter is
synchronous, so GDI may touch the pixels at any time without a race. This is how Microsoft's simple frame buffer
sample driver works, and it is the smallest correct design. The cost: GDI's software drawing reads the framebuffer
through uncached loads, the same cost the Windows 95 DIB engine pays today.

Hooks: phase 1 none (`HOOK_*` = 0: everything is GDI's software). Phase 2: `HOOK_BITBLT | HOOK_COPYBITS`. Phase 3:
`| HOOK_TEXTOUT` (and maybe `HOOK_PAINT`).

Off-screen memory (device bitmaps through `DrvCreateDeviceBitmap`) is **not** used before phase 5. With 512 KB free at
1024x768x16 it would be small anyway.

### 2.5 Which blitter feature serves which DDI call

| DDI call and case | Blitter | Conditions (else: punt to `Eng*`) |
|---|---|---|
| `DrvBitBlt`, rop4 F0F0h (PATCOPY) with a solid brush (`pbo->iSolidColor != -1`) | fill, COLOR = the colour | destination = screen; 8 or 16 bpp; clip DC_TRIVIAL / DC_RECT / DC_COMPLEX (enumerate rectangles, one fill each) |
| `DrvBitBlt`, rop4 0000h (BLACKNESS) / FFFFh (WHITENESS) | fill with 0 / all ones | as above |
| `DrvBitBlt` / `DrvCopyBits`, rop4 CCCCh (SRCCOPY), source = destination = screen | copy | `pxlo` trivial (no colour conversion); clip rectangles enumerated in the order that is safe for the overlap (`CD_LEFTDOWN`, `CD_RIGHTUP`, ... chosen from the move direction), one copy each; the blitter itself handles overlap within a rectangle |
| `DrvCopyBits` / `DrvBitBlt` SRCCOPY, system-memory bitmap -> screen | paged copy (CMD bit 4) | **not in phases 1-3.** It needs the physical address of each source page. The display DLL cannot get them (only `Eng*` calls); the miniport would have to lock the pages per call. See phase 5. |
| `DrvTextOut`, 1-bit glyphs | mono expand | screen destination; font not anti-aliased (`pfo->flFontType` has no `FO_GRAY16`, no ClearType); mix R2_COPYPEN (0D0Dh); solid foreground brush; `prclExtra` (underline / strike-out) = fills; `prclOpaque` = fills first, then transparent expansion. The string's glyphs are merged into one 1-bit bitmap in system RAM (cached, fast), copied into the 2 KB bit buffer and expanded in bands, as the Windows 95 driver does. |
| `DrvSetPointerShape` | hardware cursor | 32 x 32 or smaller; mono, or colour with at most 4 colours in the opaque part; no `SPS_ALPHA` (XP's alpha / shadow pointers) -> `SPS_DECLINE`, GDI draws that pointer in software |
| `DrvMovePointer` | cursor position (x - hot spot x, y - hot spot y; signed) | x = -1: cursor off |

Not possible with today's blitter: patterns (hatched brushes), XOR / other raster operations, transparent copies,
lines, stretching, alpha. They stay in software.

The glyph cache of task #61 (glyphs kept in video memory, expanded from there) needs new hardware (a mono source
from video memory in blt2d). It is a phase 5 item and depends on #61.

### 2.6 Synchronisation

- **Synchronous, like the Windows 95 driver.** After writing CMD, the driver polls STATUS until busy = 0, then
  returns to GDI. Nothing else ever runs against a busy blitter, so GDI's own drawing never races it.
- Before writing CMD or the bit buffer, the blitter must be idle (a CMD write while busy is ignored; the bit buffer
  must not change during an expansion). Synchronous use gives that for free.
- Poll at the alias E0FFF7E0h (1.4). Each poll checks the `2D42h` ID too. If the ID is wrong, or the poll count
  passes a limit (about 4 M polls, as Windows 95), the driver turns acceleration off for the rest of the session,
  logs it, and draws the rest of that call with `Eng*`. The machine never hangs in a poll loop.
- Busy includes commands still in the bus slice (`m_pend`), so "idle" means "all the blitter's writes are out".
  Because CPU loads of E0xxxxxxh are uncached and the blitter's writes go through the L2, the next CPU read sees them.
- Asynchronous operation (return before the blitter is done, wait in `DrvSynchronizeSurface` / before the next
  command) is a later option only. It needs `GCAPS2_SYNCFLUSH` / `DrvSynchronizeSurface` and care with every punt.
  The Windows 95 measurements (#55: the wait per fill) suggest the gain is small.

### 2.7 Debug and switches

- Registry values in the miniport's `Device0` key: `AccelMask` (bit 0 fills, 1 copies, 2 cursor, 3 text; default all
  on), `DebugLevel`.
- Log to port E9h (QEMU `-debugcon file:...`; the board ignores the port), as the Windows 95 driver. A build option
  turns it off for the board (on the board each OUT may cost time).
- Build options (`-D`): `BLT_SOFT` - a CPU model of the blitter behind the same "program the registers, start, wait"
  functions, so the acceleration code paths (clipping, rectangle order, colour, glyph merge) run in QEMU; `BUG_*`
  injected faults for the fails-before checks (section 4.4).

### 2.8 Windows 2000 vs XP

| Topic | Windows 2000 | XP | What the driver does |
|---|---|---|---|
| Driver model | XPDM, DDI NT5 | same | one binary; only Windows 2000-level functions (no XP-only `videoprt` or `Eng*` calls) |
| Text smoothing | standard smoothing (grey, `FO_GRAY16`) for large fonts | also ClearType (off by default) | anything but 1-bit glyphs is punted |
| Pointers | mono / colour | also alpha pointers and pointer shadow (`SPS_ALPHA`) | decline alpha; GDI draws them in software. Test with shadow on and off. |
| Unsigned drivers | warning (default policy "Warn") | warning ("has not passed Windows Logo testing", Continue Anyway) | no signing needed; no catalog file |
| Fast user switching / Remote Desktop | - | uses `DrvAssertMode` / mode resets | must restore palette and cursor in `DrvAssertMode(TRUE)` |
| Full-screen console (DOS box, Alt+Enter) | through the VGA-save path | same | not supported in phase 1-3 *(to confirm what Windows does: it should say full screen is not available and keep the window)* |
| DirectDraw | without a driver part, DirectDraw runs in emulation only; some games refuse | same | optional phase 5: primary surface lock + flip (Y_OFFSET, retrace in 3DAh) |
| Mode changes | no reboot needed | no reboot needed | Windows 95 needed one; NT does it through `DrvAssertMode` / new PDEV - a test item |

### 2.9 The INF and installing on a machine with no PCI

This is the hard part. Background:

- The board has no PCI, no ACPI tables and no PnP BIOS (`bios/sys` has no `$PnP`, `RSD PTR` or `_MP_`). Windows
  2000 / XP will use the "Standard PC" HAL.
- Without a PnP devnode for the display, XP runs its built-in `vga.sys` as the **VgaSave** service (and for safe
  mode / "Enable VGA Mode"). Whether XP also creates a "Standard VGA Graphics Adapter" devnode (hardware ID
  `*PNP0900`, from NTDETECT's "DisplayController" entry) on such a machine is not known *(to confirm in T0)*.
  The Windows 95 INF matched `*PNP0900` because Windows 95 did create one.
- The QEMU image from #65 B0 was installed on `-M pc` with QEMU's PCI VGA, so it has a PCI display devnode. Moving it
  to `-vga none -device isa-vga` makes it board-like: the PCI VGA disappears.

INF outline (`ARTYSVGA.INF`, "$Windows NT$", `Class=Display`,
`ClassGUID={4D36E968-E325-11CE-BFC1-08002BE10318}`):

```
[Manufacturer]   %Mfg% = Arty
[Arty]           %Desc% = ArtySvga, *PNP0900            ; the VGA devnode, if XP made one (Update Driver)
                 %Desc% = ArtySvga, ARTY\ASVGA          ; our own ID for a root device (Add Hardware)
[ArtySvga]       CopyFiles = Arty.Miniport, Arty.Display
[ArtySvga.SoftwareSettings]
                 AddReg = Arty.SW        ; InstalledDisplayDrivers = "artydisp" (REG_MULTI_SZ),
                                         ; DefaultSettings.BitsPerPel = 16, .XResolution = 1024, .YResolution = 768,
                                         ; .VRefresh = 60, AccelMask = 0xF
[ArtySvga.Services]
                 AddService = artysvga, 0x00000002, Arty.Service
[Arty.Service]   ServiceType = 1 (kernel driver), StartType = 1 (system start), ErrorControl = 0,
                 ServiceBinary = %12%\artysvga.sys, LoadOrderGroup = Video
[DestinationDirs] Arty.Miniport = 12 (system32\drivers), Arty.Display = 11 (system32)
```

Install paths, in order of preference:

1. **A `*PNP0900` devnode exists** (Device Manager > Display adapters shows "Standard VGA Graphics Adapter"):
   Properties > Driver > Update Driver > "Install from a list" > "Don't search, I will choose" > Have Disk > our
   folder. Windows replaces `vga.sys` on that devnode. One display device, no conflict. Reboot.
2. **No display devnode**: Control Panel > Add Hardware > "Yes, I have already connected the hardware" > "Add a new
   hardware device" (last line of the list) > "Install the hardware that I manually select" > Display adapters >
   Have Disk > our folder > "Arty 7 SVGA". Windows creates a root devnode (`ROOT\DISPLAY\0000`) with hardware ID
   `ARTY\ASVGA` and installs the miniport. Reboot.
3. **Scripted** (later, and handy for the QEMU tests): our own small `ARTYINST.EXE` (MinGW, user mode) doing what
   `devcon install` does: `SetupDiCreateDeviceInfo` on the Display class with `ARTY\ASVGA`, `SetupDiCallClassInstaller
   (DIF_REGISTERDEVICE)`, then `UpdateDriverForPlugAndPlayDevices`. We write it ourselves; `devcon` is not ours to ship.

Known risks of path 2: both VgaSave and our miniport claim the VGA ports. We mark the VGA ranges as shared
(`RangeShareable`), list them in `HwLegacyResourceList`, and check Device Manager shows no "Code 12" (resource
conflict). If a `*PNP0900` devnode exists and path 2 is used by mistake, two display devices compete; the fix is
to use path 1, or disable the VGA devnode. The QEMU steps T0 / T1 settle which path the board needs before any board
work.

Recovery if the driver fails to start: XP's F8 menu > "Enable VGA Mode" (uses VgaSave), then uninstall.

---

## 3. Toolchain

What is on this PC now: `wine` 10.0 (`/bin/wine`, `/bin/wine64`, a `~/.wine` prefix), `qemu-system-i386` 10.2.1, GNU
binutils / gcc for Linux. **Not installed**: `i686-w64-mingw32-gcc` (and no MinGW headers; only `libz-mingw-w64`).
Nothing was installed for this spec.

### 3.1 Recommended: MinGW-w64 i686 cross compiler

- Packages (Ubuntu): `gcc-mingw-w64-i686` (pulls `mingw-w64-i686-dev`, `mingw-w64-common` with the headers). Needs
  the user's OK to install.
- **Headers and licences.**
  - `winddi.h` (GDI driver interface) and `ddk/video.h` (video port interface) in mingw-w64 carry the old w32api
    notice: "THIS SOFTWARE IS NOT COPYRIGHTED ... offered for use in the public domain" (checked on the mingw-w64
    master branch, 12 Dec 2026). `ntddvdeo.h` (IOCTLs, mode structures) is expected to carry the same *(to confirm when
    installed)*. These are safe to use.
  - Rule for the project: before a header is used, read its notice. Use only public-domain / ZPL-style ones. Some
    mingw-w64 files came from Wine (LGPL); none of those are needed here (they are user-mode COM / IDL headers).
  - **ReactOS is GPL / LGPL. Do not copy or adapt its code** (its `framebuf`, `vbemp`, `vgamp` drivers are exactly
    this kind of driver, which makes them tempting). Do not use its headers either. Reference material is
    Microsoft's public DDI documentation and the mingw-w64 headers.
- **Import libraries**: we write our own `.def` files listing only the functions we call (`videoprt.sys`:
  `VideoPortInitialize`, `VideoPortWritePortUshort`, ...; `win32k.sys`: `EngCreateBitmap`, `EngBitBlt`, ...) and
  build the import libraries with `i686-w64-mingw32-dlltool`. That avoids depending on whether mingw-w64 ships
  `videoprt` / `win32k` import libraries *(not found in a quick look)*, and it is our own text.
- **Compile flags** (both files): `-march=i486 -O2 -ffreestanding -nostdlib -fno-builtin -fno-stack-protector
  -fno-asynchronous-unwind-tables -mno-stack-arg-probe -fno-ident`. No floating point (a display driver may not use
  the FPU without `EngSaveFloatingPointState`). No CRT: our own small `memcpy` / `memset`.
  `-march=i486`, because core 3 has no CMOV and no MMX; the CPU586 build only adds CX8 / TSC / MSR.
- **Link**: `-shared -Wl,--subsystem,native -Wl,--image-base,0x10000 -Wl,--entry,_DriverEntry@8` for the `.sys`;
  `-shared -Wl,--subsystem,native -Wl,--entry,_DrvEnableDriver@12` for the `.dll` (export `DrvEnableDriver`
  undecorated through the `.def` file). Exact flags settle in step P0.
- **PE checksum**: GNU ld leaves it 0. Windows checks it for some kernel images *(to confirm which)*, so a small
  Python tool (`tools/pecsum.py`) writes it, as `tools/mkne.py` / `mkle.py` do for the Windows 95 driver.
- **Check**: `i686-w64-mingw32-objdump -p` on both files: subsystem native, imports only from `videoprt.sys` /
  `win32k.sys` (and `ntoskrnl.exe` / `hal.dll` for the miniport if ever needed), relocations present.
- Fits the project: Makefile in `drivers/winnt/`, next to `drivers/win95/`, like the Windows 95 driver (GNU tools,
  own Python helpers, no Microsoft tools).

### 3.2 Fallback: WDK 7.1 under Wine

- Microsoft's free Windows Driver Kit 7.1.0 (7600.16385.1, ~620 MB ISO, free download, Microsoft licence: free to
  use, not ours to redistribute; the binaries we build are ours).
- It has the real headers, the libraries and `cl` / `link` for XP. **It has no Windows 2000 build environment**
  (dropped after WDK 6001). XP-built binaries that call only Windows 2000 functions normally still load on 2000.
- `cl.exe` / `link.exe` run under Wine in general; `build.exe` is less reliable, so call `cl` / `link` from our
  Makefile directly *(to confirm with a test build)*.
- Use it only if a MinGW-built driver misbehaves in a way that points at the toolchain (calling conventions, PE
  layout), or to compare a suspect binary.

### 3.3 Signing

Not needed. 32-bit Windows 2000 and XP only warn about unsigned drivers (default policy "Warn"). The INF has no
`CatalogFile`. Each install shows one warning; click "Continue Anyway".

---

## 4. Testing

### 4.1 QEMU set-up (develop here first)

Start from the XP SP3 (and Windows 2000 SP4) images of #65 B0 (copies, not the originals):

```
qemu-system-i386 -M pc,acpi=off -m 128 \
  -cpu 486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de \
  -vga none -device isa-vga,vgamem_mb=2 \
  -debugcon file:e9.log -hda xp.img ...
```

- `isa-vga` puts the DISPI registers at 1CEh and the 2 MB framebuffer at E0000000h (checked with `info mtree`).
  This is the board's layout, so the driver needs no QEMU-only address code. With `-M pc` nothing else is placed at
  E0000000h if no PCI device has a large memory BAR *(to confirm per configuration: `info pci`)*; use an I/O-BAR NIC
  or none.
- The PCI `-vga std` (framebuffer at a PCI BAR, usually FD000000h) is **not** supported by the driver. It would need
  PCI code the board never runs, and a different install path.
- Differences from the board, by design:

| Item | Board | QEMU isa-vga | Effect |
|---|---|---|---|
| index 0 ID | B0C5h | B0C5h | none; detection uses 28h and the blitter |
| index 28h | 0007h | 0 | "not our hardware": no acceleration |
| GETCAPS maxima | 1024 / 768 / 16 | up to 2560+ / 32 bpp | the driver cuts the list to the 6 board modes anyway |
| modes shown | only the 6 | any | QEMU would show a mode the board cannot: the driver never offers one |
| blitter, register page | yes | no (unassigned memory) | `Eng*` software path; or `BLT_SOFT` build |
| hardware cursor | yes | no | `SPS_DECLINE`, GDI's software pointer |
| 3DAh retrace | real (H2) | toggles on every read | only matters for DirectDraw flips (phase 5) |
| CPU caching of E0xxxxxx | uncached | normal RAM speed | QEMU timing says nothing about board speed |
| store-to-load forwarding | possible on core 3 (1.4) | no | the alias read is tested on the board only (T2.6) |

### 4.2 GDI test program (`GDITEST.EXE`, user mode, MinGW)

The reference model is GDI itself: each test draws the same thing on the screen (through our driver) and into a
memory DIB of the same format (drawn by GDI's software engine), reads the screen back with `GetDIBits` / `BitBlt`
to a DIB, and compares every pixel. Reports `PASS` / `FAIL n pixels` per test, to a file and to port E9h. Tests:

- Fills: `FillRect` / `PatBlt` with solid brushes, BLACKNESS, WHITENESS; random rectangles including 1-pixel wide /
  high, screen edges, odd x at 8 bpp (byte enables), widths 1-2000.
- Clipping: the same through a complex clip region (several rectangles, holes) - `SelectClipRgn`.
- Copies: `BitBlt` SRCCOPY screen to screen in all 8 overlap directions, overlap by 1 pixel, odd byte alignments,
  and through a complex clip region; `ScrollWindowEx`; dragging a window (scripted with `SetWindowPos`).
- Text: `ExtTextOut` with raster and TrueType fonts at several sizes, opaque and transparent, `ETO_CLIPPED`,
  `ETO_OPAQUE`, underline / strike-out, overlapping glyphs (italic), text partly off-screen, very long strings
  (more than one 2 KB band).
- Sync: an accelerated fill or copy followed at once by a read of the same pixels (`GetPixel`), and an accelerated
  fill followed by a software-drawn operation (`Ellipse`, `LineTo`) on top. A missing wait shows here.
- Stress: 60 s of random mixed operations (fills, copies, text, lines, ellipses, `StretchBlt`, patterns), each one
  done on screen and in the reference DIB; compare after every 100 operations. Random seed printed for repeats.
- Palette (8 bpp): `CreatePalette` / `RealizePalette` / `AnimatePalette`, then screen pixels read back as indices.

### 4.3 Test plan and pass criteria

Each step only starts when the step before passes.

| Step | Where | What | Pass |
|---|---|---|---|
| T0 | QEMU | XP image moved to `isa-vga`, stock drivers. Record Device Manager > Display adapters (hardware ID of any display devnode), the VgaSave service, `info mtree` / `info pci`. Same for Windows 2000. | Notes written; install path (2.9: 1 or 2) chosen |
| T1 | QEMU | Phase 1 driver installed by the chosen path | boots to the desktop at 800x600x16 in our driver (E9 log shows the mode set); no Code 10 / 12 in Device Manager; reboot comes back the same |
| T2.1 modes | QEMU | Display Properties: each of the 6 modes, "Apply" without reboot | each mode shown correctly (screenshot via QEMU monitor `screendump` compared with `GDITEST`'s own check); the list shows exactly 6 modes |
| T2.2 depth | QEMU | GDITEST at 8 bpp and 16 bpp | all PASS |
| T2.3 palette | QEMU | 8 bpp palette tests, a 256-colour image viewer | PASS; colours right after a mode switch and after Ctrl+Alt+Del (`DrvAssertMode`) |
| T2.4 resets | QEMU | blue screen on purpose (`CrashOnCtrlScroll` registry value, Right Ctrl + Scroll Lock twice); shutdown; F8 "Enable VGA Mode"; fast user switching (XP) | the blue screen is readable (ASVGA off); the VGA mode boot works; switching users comes back with the right palette and pointer |
| T2.5 stress | QEMU | GDITEST stress, 30 min, 3 seeds, both depths | no mismatch, no hang |
| T3 accel logic | QEMU | `BLT_SOFT` build: phases 2-3 code paths with the CPU model of the blitter | GDITEST all PASS; the E9 log shows the accelerated paths were taken (counters per path) |
| T4 board prerequisite | board | Windows 2000 / XP boots on the board with VgaSave (#65 B2) | desktop at 640x480x4 |
| T5 board phase 1 | board | install by the path from T0; the six modes; GDITEST | same pass criteria as T1-T2.5 |
| T6 board phase 2 | board | fills, copies, cursor (shapes: arrow, I-beam, hourglass, a colour cursor, an XP alpha cursor; moves to all four edges; mode switches) | GDITEST all PASS; counters show the blitter took the calls; the cursor never disappears or leaves trails (the #41 checks: after boot, after 640 / 800 / 1024 changes, after the animated hourglass) |
| T7 board phase 3 | board | text tests | GDITEST all PASS; text visibly right in Explorer, Notepad, menus, the taskbar clock (#52) |
| T8 board speed | board | a 2D benchmark before / after each phase (same build, `AccelMask` 0 vs F) | the accelerated path is not slower than software for any test (#55 showed this can happen); numbers recorded |

Board steps follow the project's board rules: the board environment is set up exactly as the user runs it (ask
first), the run settings are agreed before the run, and nothing is patched in a build / load loop on the board. The
simulation gate for the blitter itself (`sim/blt2d`, the whole-SoC tests) is already in place; any RTL change this
work needs (for example the #61 mono source) goes through it first.

### 4.4 Fails-before checks (every acceleration path)

The project rule: a test counts only if it was seen failing on a wrong driver. For each path, a `BUG_*` build
option injects a typical mistake. GDITEST must report FAIL with it, and PASS without it. In QEMU these run with
`BLT_SOFT`; on the board with the real blitter.

| Path | Injected bug (`-D`) | Test that must fail |
|---|---|---|
| fill | `BUG_FILL_W`: width one pixel short | fills |
| fill clip | `BUG_CLIP_FIRST`: only the first clip rectangle | fills through a complex region |
| copy overlap | `BUG_COPY_ORDER`: clip rectangles always top-down | overlapping copies through a complex region |
| copy direction | `BUG_COPY_FWD`: (`BLT_SOFT` only) the model copies forwards always | overlapping copies |
| sync | `BUG_NO_WAIT`: return without waiting (board only; `BLT_SOFT` is synchronous by nature) | sync tests |
| status read | `BUG_STATUS_SAME_ADDR`: poll at E0FFF000h, the address just written | board: acceleration goes off at once (E9 / counter shows "no blitter") - this is the #41 failure. If it does **not** fail on core 3, forwarding does not happen there; keep the alias anyway and note it. |
| text | `BUG_GLYPH_SHIFT`: glyphs one bit off | text |
| text opaque | `BUG_NO_OPAQUE`: skip `prclOpaque` | opaque text (the #52 failure) |
| cursor | `BUG_CUR_HOT`: ignore the hot spot | a scripted check: `SetCursorPos` + a screendump on the board shows the shape shifted (manual look, one screenshot each) |
| palette | `BUG_PAL_6BIT`: write 6-bit values with the 8-bit DAC on | 8 bpp palette test |

---

## 5. Phases, effort, risks

Effort is in working days of agent work plus the user's reviews and board time. QEMU steps can start now; board
steps wait for Windows itself on the board (#65 B2).

| Phase | Content | Effort | Depends on |
|---|---|---|---|
| P0 | Toolchain (install MinGW-w64 with your OK), `.def` import libraries, checksum tool, an empty miniport + display DLL that load in XP (E9 "hello"), INF, T0 | 2-4 days | QEMU XP image |
| P1 | Unaccelerated: detection, modes, mode set, palette, `DrvAssertMode`, `HwResetHw`, engine-managed surface, GDITEST, T1-T2 | 4-7 days | P0 |
| P2 | Blitter fills and copies (with clipping and overlap order), hardware cursor, `BLT_SOFT` model, fails-before builds, T3 | 4-6 days (QEMU) + board T6 | P1; board: T4 |
| P3 | `DrvTextOut` with mono expansion, (maybe `DrvPaint`), T7 | 3-5 days + board | P2 |
| P4 | Board validation and speed (T5-T8), fixes | 3-6 days, mostly board time | XP on the board |
| P5 (optional) | DirectDraw (primary lock + flip); device bitmaps in spare video memory; memory -> screen paged copies via the miniport; glyph cache from video memory (needs #61 hardware); asynchronous blitter | 2-5 days each | your choice |

Total to a usable accelerated driver (P0-P4): about 3-5 weeks.

**Phase table after the 12 Dec decisions** (replaces the one above for planning):

| Phase | Content | Effort | Depends on |
|---|---|---|---|
| P0 | toolchain, import libraries, checksum tool, empty driver pair, INF, **ARTYINST.EXE**, T0 | 3-5 days | compiler installed by the user |
| P1 | unaccelerated driver, GDITEST, T1-T2 on 2000 and XP | 4-7 days | P0 |
| P2 | fills, copies, hardware cursor, `BLT_SOFT`, fails-before builds | 4-6 days + board | P1 |
| P3 | text through the bit buffer | 3-5 days + board | P2 |
| **H1** | blt2d: mono expansion with its source in video memory (RTL), section 5.1 | 3-5 days + a board build | none (may run in parallel with P1-P3) |
| **P3b** | glyph cache in the driver (uses H1) | 3-5 days + board | P3, H1 on the board |
| **P4** | DirectDraw: primary surface, flips where two frames fit, retrace wait (3DAh H2), blitter fills / copies for DirectDraw surfaces in video memory | 5-8 days + board | P2 |
| P5 | board validation and speed (T5-T8 + glyph cache + DirectDraw tests) | 4-8 days, mostly board | XP / 2000 on the board |
| P6 (optional) | device bitmaps, memory -> screen paged copies, asynchronous blitter | 2-5 days each | - |

### 5.1 H1: hardware for the glyph cache (RTL step, own gate)

The only part of the decisions that needs RTL. It is its own step, on its own branch off newcore, gated like any RTL
change, and the driver must work without it (version check).

- **Change**: blt2d mono expansion (CMD 3) gets a second source: a bit address in **video memory** instead of the
  2 KB bit buffer (a new CMD bit, e.g. `[5]`; SRC then holds a byte offset into the framebuffer plus a bit offset,
  PITCH[31:16] the glyph row pitch). The engine reads the glyph's bytes from DDR3 through its existing master (the
  copy engine's read path) into its window registers. Version byte 7. #61 estimated ~100-200 LUTs; the chip is at
  ~97 % slices, so area and timing (the 90 MHz build) are the risk.
- **Sim gate** (before any board build):
  1. `sim/blt2d/tb_blt2d.v`: expansions from video memory against the reference model - directed edge cases (bit
     offsets 0-7, widths 1-64, 1-row glyphs, a glyph at the end of video memory), 600 random ones at both bpp,
     opaque and transparent, random waitrequest, `-DSLICE`; mixed with fills / copies / bit-buffer expansions.
     **Fails-before**: the new tests fail on today's blt2d (no such source: the version check and pixel compare fail).
  2. Mutants: at least 3 deliberate RTL bugs (bit order, row pitch, last-dword byte enables) each caught by the bench.
  3. Whole SoC (`sim/pc_soc_c`, as `blt_text.S`): the CPU stores glyphs into video memory, runs expansions from there,
     checks the frame byte for byte.
  4. Out-of-context synthesis: LUT / FF cost; then a full build at the current clock with WNS >= 0 (the 90 MHz rule).
- Then a board build (by the user's flow, no flashing by agents), DOS test `BLTTEXT`-style first, then P3b.

### 5.2 Glyph cache in the driver (P3b)

- 128 KB at the top of video memory, managed as 1-bit glyph slots keyed by (font id `pfo->iUniq`, glyph handle).
- `DrvTextOut`: for each glyph not cached, copy its 1-bit rows into the cache (CPU stores into the uncached
  framebuffer: a few bytes per glyph, once); then one expansion command per glyph straight from the cache. The string
  merge in system RAM (P3) stays as the fallback for fonts with overlapping glyphs and when H1 is absent.
- Fails-before: `BUG_GC_STALE` (a cache slot reused without invalidating its key) must make GDITEST's font-change
  test fail; a test that draws > 128 KB of distinct glyphs exercises eviction.

### 5.3 DirectDraw (P4)

- `DrvGetDirectDrawInfo` / `DrvEnableDirectDraw` / `DrvDisableDirectDraw`, the DirectDraw HAL callbacks: `CanCreateSurface`,
  `CreateSurface` (primary, and off-screen / back buffers in spare video memory), `Lock` / `Unlock` (wait for the
  blitter), `Flip` (Y_OFFSET; display start in 16-byte steps, so frames start on 16-byte boundaries), `GetFlipStatus`,
  `WaitForVerticalBlank` / `GetScanLine` (3DAh bit 3, the SVGA retrace on our hardware - H2), `Blt` (blitter fills and
  copies between video-memory surfaces; colour-key blits stay software).
- Flips are possible only where two frames fit (decision 4 above).
- QEMU: its 3DAh toggles on every read, so retrace timing tests are board only; the rest runs in QEMU with `BLT_SOFT`.
- Tests: DirectX's `dxdiag` DirectDraw test (both OSes have it), a small own `DDTEST.EXE` (primary lock + pattern
  check, flip 120 times and count with the retrace, blits checked pixel by pixel). Fails-before: `BUG_FLIP_OFS`
  (flip to the wrong line) and `BUG_DD_NOWAIT` (Lock without waiting for the blitter).

Risks:

1. **Windows 2000 / XP must run on the board first** (#65, and the IDE risk in its B0 notes: XP's `atapi.sys` on a
   machine with only legacy IDE). Until then, only QEMU testing is possible.
2. **Install path on a no-PCI, no-PnP-BIOS machine.** If Windows' class installer refuses a root display device, or
   VgaSave and our miniport conflict, more work is needed (path 3, or a `*PNP0900` match). T0 / T1 find this in QEMU
   early.
3. **MinGW-built kernel images.** Fewer people do this; mistakes in entry points, decoration or PE layout give a
   driver that does not load, with little feedback. Mitigation: start with an empty driver (P0); WDK 7.1 under Wine
   as a cross-check.
4. **Header gaps**: a structure or constant missing in mingw-w64's DDK headers. We then add our own definition,
   written from Microsoft's documentation.
5. **Speed may disappoint**: with 2 MB and only 8 / 16 bpp, XP is usable but plain. Software drawing reads the
   uncached framebuffer. Windows 95 showed that a fast path can be slower than software if the per-call overhead is
   high (#55).
6. **Store-to-load forwarding on the register page** (1.4). Handled by the alias read; T2.6's fails-before check
   shows whether core 3 needs it.
7. **XP's alpha pointers and pointer shadow** fall back to the software pointer (as on any card of that age without
   alpha cursor support). A setting-dependent look, not a fault.

---

## 6. Open questions for you

1. **Windows 2000, XP, or both?** The design serves both with one binary. Testing both doubles the test time.
2. **Which modes matter most?** All six are planned. Default after install: 800x600x16 (proposal), or 1024x768x16?
3. **Is 8 bpp (256 colours) worth testing fully** under XP, or is 16 bpp enough?
4. **DirectDraw**: wanted (for games / video players under XP), and in which phase? Without it, DirectDraw runs in
   emulation only, and some programs refuse to start.
5. **Install path**: is a manual "Add Hardware" install acceptable, or should P0 include our own `ARTYINST.EXE`?
6. **Toolchain**: may I install `gcc-mingw-w64-i686` (Ubuntu package)? The fallback WDK 7.1 is a 620 MB Microsoft
   download.
7. **Names**: `ARTYSVGA.SYS` + `ARTYDISP.DLL` and the device name "Arty 7 SVGA w HW Acceleration", as for Windows 95?
8. **Where the code lives**: `drivers/winnt/` in the core3 repo (next to `drivers/win95/`)?
9. **Hardware changes**: none are needed for phases 1-3. Should the #61 glyph-cache hardware (mono source from video
   memory) be planned with this driver, or stay separate?
10. **More memory / colour depth**: 24 / 32 bpp or more video memory would need scanout and memory changes. Out of
    scope unless you want it.

---

## 7. Log

### 12 Dec 2026 - T0: how 2000 / XP see the display on a machine like the board

QEMU `-M pc,acpi=off -vga none -device isa-vga,vgamem_mb=2` (no PCI VGA, no ACPI, SeaBIOS has no PnP BIOS display
node): XP SP3 (copy of the `xpdrv` image, installed with a PCI Cirrus that is then removed) and a fresh Windows 2000
SP4 install made on this machine (`xpvideo/w2k_base.qcow2`, then `w2k_prep.qcow2`: automatic logon, no Getting
Started). Registry dumps (`T0.CMD` -> COM1) in `xpvideo/t0_xp/`, `xpvideo/t0_w2k/`.

- **Neither OS creates a display devnode.** No `*PNP0900`, nothing in the Display class (XP keeps only the stale
  Cirrus entry from its install). The VGA is driven by the legacy services `VgaSave` (`Root\LEGACY_VGASAVE`) and
  `vga`; `\Device\Video0` = VgaSave, `VgaCompatible` = Video0.
- So install path 1 (Update Driver on a VGA devnode) does not exist on the board. **Path 3 (our installer creates a
  root device) is the one** - as decision 5 asked anyway. Path 2 (Add Hardware) stays the manual fall-back.

### 12 Dec 2026 - toolchain findings

- `gcc-mingw-w64-i686` 13 (installed by the user). Headers used: `ntdef.h`, `devioctl.h`, `ntddvdeo.h`,
  `ddk/miniport.h`, `ddk/video.h`, `ddk/dderror.h`, `windef.h`, `wingdi.h`, `winddi.h` - all "not copyrighted /
  public domain" notices (w32api or ReactOS PSDK contributors who put these headers in the public domain;
  `dderror.h` has no notice: mingw-w64's ZPL). Import libraries: mingw-w64's own `libvideoprt.a` / `libwin32k.a`
  (mingw-w64-crt, ZPL); no own `.def` files needed after all.
- **mingw-w64 has no `ddrawint.h` / `d3dnthal.h`** (its `winddi.h` includes them) and its `ddraw.h` is Wine's (LGPL).
  We ship our own `drivers/winnt/include/ddrawint.h` (names only for now) and an empty `d3dnthal.h`. **P4
  (DirectDraw) must write the DirectDraw DDI structures itself from Microsoft's documentation**: about 1-2 days more
  than estimated.
- GNU ld writes a correct PE checksum already; `tools/pefix.py` clears IMAGE_FILE_DLL on the `.sys` and checks the
  checksum (same algorithm as ld: verified). `--no-insert-timestamp`: builds are byte-for-byte reproducible.
- User-mode tools (`ARTYINST`, `GDITEST`) link statically against msvcrt; their imports exist on Windows 2000.

### 12 Dec 2026 - phase 1 in QEMU (both OSes)

Code: core3 branch `winnt`, `drivers/winnt/` (commit 7fbab2e). Runs: `drivers/winnt/test/qemu_p1.sh` (install with
ARTYINST, answer the unsigned-driver warning - XP "Continue Anyway", 2000 "Yes" - restart, `P1TEST.CMD`). Results:
`core3-work/runs/xpvideo/{xp,w2k}_p1.p1.txt`, screens `{xp,w2k}_p1_*.png`.

| Check | XP SP3 | 2000 SP4 |
|---|---|---|
| ARTYINST: root device + INF, no reboot prompt | OK | OK |
| boots into our driver at the default 1024x768x16 (E9 log: find_adapter, EnablePDEV, mode, EnableSurface) | OK | OK |
| mode list | our 6 + 640x480x4 / 800x600x4 "@ 1 Hz" (GDI's VGA fall-back modes, not ours) | same |
| setmode to each of the 6 modes (ChangeDisplaySettings, no restart) | 6/6 PASS | 6/6 PASS |
| screendump vs GDITEST's fixed picture (checkpat.py), each mode | 7/7 PASS, 0 pixels wrong | 7/7 PASS, 0 pixels wrong |
| GDITEST run, 16 bpp (30 s each mode) | PASS: 202k / 264k / 316k operations, 0 failed checks | PASS: 194k / 280k / 303k, 0 failed |
| GDITEST run, 8 bpp (10 s each mode) | PASS: 163k / 137k / 108k | PASS: 147k / 124k / 97k |

Two test findings on the way (test fixes, not driver bugs):
- **XP replaces the four changeable static colours** (system palette 8, 9, 246, 247) with its theme colours
  (ACA899, ECE9D8, FFFBF0, 004E98); `GDITEST palette` showed it. GDITEST and checkpat.py now take the 20 colours
  from the stock default palette (`GDITEST defpal`).
- **At 8 bpp, GDITEST cannot compare operations that work on palette indices** (XOR / invert, stretching a
  compatible bitmap): the screen and a DIB can hold the same colour at different indices. Microsoft's own Cirrus
  driver (XP, `-vga cirrus`) fails the unrestricted 8 bpp test at the same pixels as ours (72 pixels at 552,412 in
  the first batch) and passes the restricted one (4 x 10 s, 34k operations). The 8 bpp run now leaves those
  operations out (decision 3: 8 bpp lightly). At 16 bpp nothing is left out; the Cirrus driver fails it (its
  hardware-accelerated paths differ from GDI), which shows GDITEST sees real differences.

**Wrong assumption found by a mutant (12 Dec): QEMU resets the pitch on ENABLE.** The `BUG_STRIDE` mutant (pitch
written to the hardware 16 pixels too wide) passed every check. QEMU's DISPI sets VIRT_WIDTH back to XRES (and the
offsets to 0) when ENABLE is written; ASVGA keeps any VIRT_WIDTH >= XRES (`asvga.v` line 110). The miniport wrote
the pitch before ENABLE (the VGA BIOS order), so in QEMU a wrong pitch could never show, while on the board it would.
Fix (commit 194be9e): `set_mode` writes VIRT_WIDTH / VIRT_HEIGHT / X / Y offsets again after ENABLE, so both run the
pitch the driver wrote. The whole phase 1 run was repeated with this build (`{xp,w2k}_p1b`).

**Phase 1 final (build `build_p1b`, commits 7fbab2e + 194be9e)**

| Check | XP SP3 | 2000 SP4 |
|---|---|---|
| ARTYINST: root device `ARTY\ASVGA` + INF | exit 0 | exit 0 |
| boots into our driver at 1024x768x16 | yes | yes |
| setmode, each of the 6 modes | 6/6 PASS | 6/6 PASS |
| screendump vs the fixed picture (checkpat) | 7/7 PASS, 0 pixels wrong | 7/7 PASS, 0 pixels wrong |
| GDITEST 16 bpp, 30 s per mode | 198k / 263k / 315k ops, 0 failed | 191k / 262k / 324k, 0 failed |
| GDITEST 8 bpp, 10 s per mode | 162k / 133k / 107k, 0 failed | 148k / 124k / 98k, 0 failed |
| T2.5 stress, 3 seeds x 10 min at 1024x768x16 (build_p1) | 11.87M ops, 0 failed | 11.46M ops, 0 failed |
| T2.4 blue screen (`BSOD.EXE`: NtRaiseHardError) | readable, 640x480 VGA | readable, 640x480 VGA |
| T2.4 hard reset after it | back in our driver at 1024x768x16 | same |
| T2.4 shutdown | "safe to turn off" screen garbled - **identical without our driver** (stock VgaSave on isa-vga): QEMU's planar VGA, not ours | same |
| T2.4 "Enable VGA Mode" (`/BASEVIDEO`: XP via bootcfg, F8 never caught; 2000 via the F8 menu) | 640x480 desktop with Windows' VGA driver; our miniport loads, artydisp not used | same |
| T2.4 normal boot after it | back in our driver | same |

Fails-before checks (XP, each a full phase 1 run): `BUG_STRIDE` (after the fix) 7/7 picture checks FAIL;
`BUG_PAL_SWAP` (red / blue swapped to the DAC) the three 8 bpp pictures FAIL (GDITEST passes: it reads through GDI
and cannot see the DAC - checkpat is the test for the DAC); `BUG_MASKS` (GDI told 5:5:5) the 16 bpp pictures FAIL.

Not done in T2.4: fast user switching (XP), CrashOnCtrlScroll itself (QEMU's sendkey cannot hold Right Ctrl over two
Scroll Lock presses; `BSOD.REG` is kept for the board, where a real keyboard can).

### 12 Dec 2026 - phase 2 in QEMU (both OSes): fills, copies, hardware cursor

Code: commit e35cf4b (`display/accel.c`). Synchronous blitter use; STATUS read at the alias E0FFF7E0h; a wrong ID or
a poll past 4 M reads turns the blitter off and GDI draws the rest. `BLT_SOFT` = a CPU model of the blitter behind
the same register writes (fill, overlap-safe copy as `blt2d.v`: backwards when DST > SRC), which also forwards a
store to a following load at the same offset, as core 3 may. A private escape (`ARTY_ESC_STATS`) reports counters
and the cursor registers as programmed; GDITEST uses it to check that the accelerated paths were really taken and,
in `GDITEST cursor`, the cursor shape / colours / position (hot spot) the driver wrote.

| Check (`TEST=P2 qemu_p1.sh`) | XP SP3 | 2000 SP4 |
|---|---|---|
| `BLT_SOFT` build: checkpat, 7 pictures | 7/7 PASS | 7/7 PASS |
| `BLT_SOFT`: GDITEST, 7 runs (16 bpp 30 s, 8 bpp 10 s) | 0 failed (194k / 252k / 302k / 153k / 127k / 100k / 32k ops) | 0 failed |
| `BLT_SOFT`: accelerated paths taken, blitter stayed on | 7/7 (e.g. 1024x768x16: 102k fills = 137k fill commands, 17k copies = 18k copy commands; GDI kept 29k BitBlts it cannot do: patterns, ROPs) | 7/7 |
| `BLT_SOFT`: cursor test (mono + colour shape, 5 positions incl. corners, hide) | 7/7 PASS | 7/7 PASS |
| normal build (`build_p2`; QEMU has no register page: acceleration off, hooks off) | 21/21 PASS, cursor test skipped | 21/21 PASS |
| normal build after phase 3 (`build_p3`) | 21/21 PASS, accel off | 21/21 PASS, accel off |

Fails-before, `BLT_SOFT` mutants on XP (`run_mutants2.sh`, `P2MTEST.CMD`: 1024x768x16 + 800x600x8):

| Mutant | Result |
|---|---|
| `BUG_FILL_W` (fills one pixel short) | GDITEST FAIL in both modes (1291 pixels in the first batch) |
| `BUG_CLIP_FIRST` (only the first clip rectangle) | GDITEST FAIL in both modes |
| `BUG_COPY_ORDER` (clip rectangles always top-down) | GDITEST FAIL in both modes |
| `BUG_COPY_FWD` (model copies forwards always) | GDITEST FAIL in both modes |
| `BUG_STATUS_SAME_ADDR` (poll at E0FFF000h) | the poll reads back CMD (00000005h), the blitter goes off at once, GDITEST "accel FAIL: the blitter was turned off" in both modes - the #41 failure, reproduced in the model |
| `BUG_CUR_HOT` (no hot spot) | GDITEST cursor FAIL in both modes (positions off by the hot spot) |
| `BUG_NO_WAIT` | board only (the model is synchronous) |

Board steps (for the user; builds in `core3-work/runs/xpvideo/`): `board_p2` (no E9h log) / `board_p2_log`: install
with ARTYINST, `P2TEST.CMD` - expect the real ID 2D42xxxx, accel F, counters rising, cursor 7/7, the #41 checks;
`board_m_STATUS_SAME_ADDR` - shows whether core 3 really forwards (if it does: blitter off at once); `board_m_NO_WAIT`
- GDITEST must fail; `board_m_CUR_HOT`, `board_m_FILL_W` - cross-checks on the real blitter; T8: the same run with
`AccelMask` 0 vs F for speed.

### 12 Dec 2026 - phase 3 in QEMU (both OSes): text through the mono expansion

Code: `display/accel.c` `DrvTextOut`, commit 19bbacc. No hardware change: the existing
blt2d mono expansion (version 5+) from the 2 KB bit buffer; the #61 glyph cache (H1 / P3b) is not part of this.
- Taken when: the destination is the screen, `ACCEL_TEXT`, solid foreground, foreground mix R2_COPYPEN, 1 bpp glyphs
  (no `FO_GRAY16` / ClearType), the opaque brush (if any) solid, fixed-pitch strings horizontal. Else `EngTextOut`.
- `GCAPS_OPAQUERECT`: the driver draws `prclOpaque` itself, as a fill, before the glyphs.
- The string's glyphs are ORed into one 1 bpp bitmap in system RAM (bounding box of all glyphs, rows padded to
  dwords), copied into the bit buffer in bands of up to 2 KB and expanded transparently in the text colour through
  the clip rectangles; then `prclExtra` (underline / strike-out) as fills.
- `BLT_SOFT` models the expansion (bit address = byte * 8 + pixel, bit 7 leftmost, bit buffer little-endian dwords).
- GDITEST: half the strings with `NONANTIALIASED_QUALITY`, strike-out added; `run` also requires text commands.

| Check (`TEST=P2`, `build_p3s`) | XP SP3 | 2000 SP4 |
|---|---|---|
| checkpat 7 pictures, setmode 7, GDITEST 7 runs, accel 7, cursor 7 | 35/35 PASS, 0 FAIL | 35/35 PASS, 0 FAIL |
| text taken (1024x768x16 run) | 9766 strings, 8146 expansions, 0 punted | 13368 strings, 11181 expansions, 0 punted |

Fails-before (XP, `P2MTEST.CMD`): `BUG_GLYPH_SHIFT` (glyphs one bit off) GDITEST FAIL in both modes;
`BUG_NO_OPAQUE` (opaque rectangle skipped, the #52 failure) GDITEST FAIL in both modes.

Board steps: `board_p3` / `board_p3_log` with `P2TEST.CMD` (expect text counters rising, 0 failed, text visibly right
in Explorer, Notepad, menus, the taskbar clock - T7, #52); `board_m3_GLYPH_SHIFT`, `board_m3_NO_OPAQUE` must FAIL;
T8 speed with `AccelMask` 7 vs F (text on / off).
