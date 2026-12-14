# Own VGA BIOS and own system BIOS: evaluation and plan (18 Nov 2026)

> History: written on 18 Nov 2026, while the board ran the Bochs BIOS and the LGPL vgabios from `third_party/ao486`.
> Both were replaced by our own (`bios/sys`, `bios/vga`) and went with ao486 on 1 Dec 2026 (docs/AO486_REMOVAL.md),
> so files and modules named here (`third_party/ao486`, `vga.v`, `hdd.v`, `pc_bus`, `sim/pc_soc_ao`) may no longer
> exist.

What it would take to replace the two third-party ROMs with our own code: first the VGA
BIOS (Part 1), then a system BIOS with a classic setup screen (Part 2). This is a plan only;
nothing in the RTL, ROM images, drivers or scripts has been changed.

## Where things stand today (verified in the repo)

- **The ROM image** is 96 KB: `third_party/ao486/sd/bios/bochs_legacy` (64 KB, to 0xF0000)
  then `third_party/ao486/sd/vgabios/vgabios-lgpl` (32 KB, to 0xC0000), concatenated by
  `sim/pc_soc/Makefile` (target `image`, `ROM=bios`) and by `hw/scripts/flash_bios.tcl`
  (which writes it to the QSPI flash at 12 MB). `boot_loader.v` copies it into DDR3 at every
  reset (`ROM_WORDS` 24576, `SPLIT` 16384, `DEST`/`DEST2`); `arty_pc_top.v` builds with
  `BOOT_FLASH = 1`. Both regions are **plain RAM** afterwards (pc_bus maps everything below
  128 MB to DDR3, there is no write protection and no 0xFFFF0000 alias - anything above
  128 MB other than the 0xE0000000 framebuffer window reads a dummy dword).
- **A new ROM needs no bitstream build** as long as the 64 KB + 32 KB split stays: the board
  takes it from flash (`flash_bios.tcl`, which today hard-codes the two input files). A
  different split or size changes `boot_loader` parameters, i.e. a Vivado build.
- **Only binaries are in the repo.** `third_party/ao486/bios/bochs-2.6.2/bochs-2.6.2.diff` and
  `vgabios-0.7a/vgabios-0.7a.diff` are ao486's patches; the sources (Bochs 2.6.2 `rombios.c`,
  LGPL vgabios 0.7a) are not, and their toolchain (bcc / as86 / ld86, dev86) is not installed.
  Modifying either ROM means fetching both first.
- **The VGA BIOS has no VBE.** ao486's vgabios diff builds `vgabios.bin` with
  `VGAFLAGS :=` (`-DVBE -DPCIBIOS` commented out) and leaves `vbe.c` out. The binary is
  0x7F58 bytes used of 32 KB (bcc output) - VBE would not even fit. Strings: "Plex86/Bochs
  VGABios current-cvs 30 Mar 2014". docs/KNOWN_ISSUES.md says the same ("the board's VGA BIOS
  has no VBE").
- **The system BIOS** is Bochs 2.6.2 rombios with `BX_PCIBIOS 0`, `BX_APM 0`, `BX_PNPBIOS 0`,
  `BX_ELTORITO_BOOT 0`, ATA driver on (4 interfaces), floppy support on (no controller exists),
  EBDA on, debug ports moved to 0x8888, and the IDE timeout counter rescaled. About 24 KB of the
  64 KB are zero (16.7 KB in one run at 0xF8A96).
- **CMOS is not persistent.** `tools/mkbootcfg.py` builds the whole CMOS image (date = build
  date, 640 KB + 63 MB / 112 MB above 16 MB = 128 MB, hard disk type 47 geometry, translation
  byte 0x39, boot-from-floppy bit 0x2D.5, equipment 0x14 = 0x0E "VGA + x87") into the
  `boot_config` table in block RAM. `boot_config` replays it on **every** reset (BTN0, 8042 /
  port 92 reset, triple fault - `sys_reset_req` resets everything, `pc_soc.v` lines 150-170),
  so the time, the date and any CMOS setting are back to the bitstream's values after each
  Windows restart. The equipment byte claims an x87 even in `NO_FPU` builds.
- **Video hardware**: ao486 `vga.v` (full register set; several bits stored but not implemented:
  `seq_not_impl_shift_load_2/4`, CRTC `address_clk_div_2/4`, `scan_line_clk_div_2`, vertical
  interrupt, GC `host_odd_even` / `chain_odd_even` / `graphic_mode`, attribute
  `mono_emulation`, misc `odd_even_page`; the misc clock select is exported and drives the
  25/28 MHz BUFGMUX). Reset state: 320x200x256 chain-4, palette and DAC all zero, **no font in
  plane 2** - the VGA BIOS must load it (docs/PORTING.md). ASVGA (`hw/rtl/port/asvga.v`):
  ID 0xB0C5, XRES/YRES/BPP/ENABLE/BANK/VIRT_WIDTH/VIRT_HEIGHT/X_OFFSET/Y_OFFSET, VRAM 2 MB,
  GETCAPS, 8-bit DAC (ENABLE bit 5), no-clear (bit 7). `svga_scanout.v` shows only
  640x480 / 800x600 / 1024x768 at 8 or 16 bpp (RGB565) from 0xE0000000. **BANK is stored but
  does nothing** - there is no A0000 window onto the framebuffer, so VBE banked access
  (4F05) cannot work without new hardware. The SVGA palette is a write-only snoop of
  0x3C8/0x3C9 in `pc_soc.v`; DAC reads (0x3C7/0x3C9) come from `vga.v`, which keeps 6 bits.
  0x3DA's retrace bits come from `vga.v`'s own timing, not from the SVGA scanout.
- **Our Windows drivers do not call INT 10h at all.** `ARTYSVGA.DRV` sets modes through
  ASVGA, loads the palette through 0x3C8/0x3C9, and its `Disable` deliberately has no INT 10h
  mode set (comment at `artysvga.S` ~line 727, KNOWN_ISSUES "Restart hang"). `ARTYVDD.VXD`
  only saves/restores ASVGA and traps 0x1CE/0x1CF for DOS VMs that do not own the screen
  (written because SeaVGABIOS clears ASVGA ENABLE on every mode set). The standard VGA state
  is virtualised by Windows' own VDD.
- **I/O filter**: both CPU front ends (`third_party/ao486/rtl/ao486/avalon_io.v`, our
  `hw/rtl/cpu/core/cpu_io.v`) drop accesses to unlisted ports. 0x22/0x23, 0x3F8 (COM1) and
  0xE9 are dropped; 0x400-0x403 and 0x8888-0x888F pass. Any new configuration port must be
  added to both lists.
- **Fixed resources**: NE2000 `BASE 0x300`, IRQ 3; SB16 0x220, IRQ 5, DMA 1/5, MPU 0x330;
  IDE 0x1F0/0x3F6 IRQ 14; all wired at elaboration (`pc_soc.v`, `pc_peripherals.v` line 155).
  `sb16.v` returns constants for mixer 0x80 (0x02 = IRQ 5) and 0x81 (0x22 = DMA 1 + 5); writes
  are ignored. L2 cache is a build option (`L2_CACHE`), write combining is SW0 only, A20 is
  always on (pc_peripherals: "A20 gating (ao486 has none)").
- **FPGA budget**: G3L is 90.4 % LUTs and 98.9 % BRAM (docs/CHECKPOINTS.md). New hardware
  for either BIOS must be small and use no block RAM.

---

# Part 1 - our own VGA BIOS

## 1.1 What the VGA BIOS provides and who uses it

The LGPL vgabios (no VBE build) implements the standard IBM VGA BIOS: INT 10h functions
00h-13h, 1Ah, 1Bh, 1Ch, the 10xx / 11xx / 12xx groups, the three ROM fonts, the video parameter
table and save-pointer table, and POST-time initialisation (font into plane 2, mode 3, BDA
fields). Who depends on what (sources: our code; KNOWN_ISSUES; the INT 10h trace in 1.1.1;
the rest is the usual behaviour of these programs and is marked "expected" - to be confirmed
by the trace in step 1 of the work order):

| Function | What | Used by |
|---|---|---|
| POST init (C000:0003) | load 8x16 font into plane 2, set mode 3, BDA 40:49-40:66, 40:84-40:8A, 40:A8; hook INT 10h, INT 1Fh / 43h | system BIOS POST (Bochs BIOS calls it), everything after |
| 00h set mode | 03h text (720x400, 9-dot, 8x16), 01h 40x25, 12h, 13h, 0Dh/0Eh/10h EGA, 04h-06h CGA, 11h; bit 7 = no clear | DOS (`mode co80`, DOSSTART.BAT workaround), IO.SYS splash (mode 13h, expected), Windows VGA.DRV (12h / 03h, expected), VDD message mode, every DOS game (Wolf3D / Doom 13h then direct unchained "mode X" register writes; Prince of Persia 13h, or 0Dh / 04h for EGA / CGA), MS-DOS Prompt full screen |
| 01h cursor shape, 02h/03h cursor pos | | DOS, COMMAND.COM, EDIT, every text program |
| 05h page | | rare (some DOS programs, MODE) |
| 06h/07h scroll | CLS, scrolling | COMMAND.COM, ANSI.SYS, EDIT |
| 08h/09h/0Ah read/write char + attr | | DOS programs, setup programs, FreeDOS |
| 0Bh CGA palette, 0Ch/0Dh pixel | | old CGA/EGA games, BASIC, graphics libraries' fallbacks |
| 0Eh teletype, 13h write string | | DOS boot messages, IO.SYS, Bochs BIOS POST messages, boot sectors |
| 0Fh get mode | | IO.SYS (112k calls in the trace), DOS, games' detection |
| 1000h-1003h attribute palette / blink, 1007h-1009h | | DOS programs (bright backgrounds: 1003h), VDD? (expected) |
| 1010h/1012h set DAC, 1015h/1017h read DAC, 1013h, 1018h/1019h, 101Ah, 101Bh grey | | IO.SYS splash palette (expected 1012h; animation via ports), games, Windows' grabber (expected) |
| 1100h-1104h / 1110h-1114h load font | 1112h = 8x8 = 80x50, 1111h = 8x14 = 80x28/43 | `MODE CON LINES=50`, EDIT /H, Norton-style tools, DOS boxes in 50-line mode |
| 1120h-1124h graphics fonts, **1130h get font pointer** | | Windows VDD / grabber (copies the ROM fonts, expected), games drawing text in graphics modes |
| 12h BL=10h EGA info, 30h scan lines, 31h/33h/34h/36h | | detection code (MSD, games), `MODE`, ANSI.SYS, VDD (expected) |
| **1Ah display combination** | "VGA with colour monitor" (BX = 0008h) | games' adapter detection (PoP, Wolf3D), Windows setup / VDD (expected) |
| 1Bh functionality / state info, 1Ch save / restore state | | detection code (1Bh); 1Ch by TSRs and some VDD paths (expected rare) |
| VBE 4F00-4F0A | **not provided today** | nothing on the board can use them; DOS VBE programs (Quake's VESA modes, SVGA demos, UniVBE-era games) fall back to VGA |

### 1.1.1 Trace of the VGA BIOS calls during a Windows 95 boot (QEMU)

To ground the table a gdb script stopped QEMU (`-M isapc -cpu 486 -icount shift=4 -vga std`,
SeaBIOS + SeaVGABIOS, a copy of `build/win95/verify.img` with ARTYSVGA.DRV installed) at the
VGA BIOS's INT 10h entry and logged AX/BX/CX/DX and the caller. Results:

- **Real-mode DOS phase**: IO.SYS (caller segment 0070h) calls `AH=0Fh` (get mode) over and
  over: 112,000 calls before the trace was cut short. The cost is a gdb round trip per call, so
  this loop alone makes a full trace slow. The BIOS has to answer 0Fh quickly and without side
  effects.
- **First call from V86 mode** (Windows running): `AX=0010h` (set mode 10h?) from 0A66:0027,
  repeated 30+ times with the same registers. It could be a real loop or the same instruction
  hit again after page faults; this has to be checked.
- **QEMU `-d int` census of the protected-mode part of the boot to the desktop** (170 s, with
  ARTYSVGA.DRV): **no `INT 10h` instruction ran in protected or V86 mode at all**. The BIOS
  interrupts the VMs did execute were 15h (583), 13h (77), 16h, 1Ah and 11h. So the calls into
  the VGA BIOS while Windows runs are **reflected by VxDs** (VDD / VMM `Exec_Int`-style calls,
  like the `AX=0010h` above). These never show up as an INT, so only a breakpoint at the ROM
  entry (the gdb method) sees them.
- The skip logic I used for the repeated calls (drop the breakpoint, stop QEMU from its
  monitor two seconds later) re-armed only once, so the trace stops early in the Windows boot.
  The splash, VGA.DRV, the DOS boxes and Restart are **not covered yet**. Step 1 of the work
  order turns this into a proper tool: re-arm reliably, collapse repeats, and run it for DOS
  games and for Restart.

### What Windows 95 needs in particular

- **Mode sets through INT 10h from V86 mode** (VGA.DRV, the VDD's message mode, the MS-DOS
  Prompt, and the splash on every boot). They must not touch anything a VM cannot virtualise:
  only VGA ports, VGA memory, the BDA and ASVGA 0x1CE/0x1CF (which ARTYVDD already traps for
  non-owner VMs). No 32-bit registers are a problem (486), but **no BIOS-private memory
  outside the ROM and the BDA/EBDA**: in V86 the ROM may be mapped read-only per VM.
- **1130h font pointers** must point at real 8x8 / 8x14 / 8x16 tables in the ROM (Windows
  copies them for its text-mode screens).
- **The video parameter table and 40:A8 save-pointer table** must exist and be correct: the
  VDD and some games read the register values of a mode from it instead of setting the mode.
- **1Ah = 0008h**, 12h/BL=10h = colour, 256 KB.

## 1.2 Proposed architecture

**Language and build**: GNU as, `.code16`, Intel syntax, linked with `ld -m elf_i386
-Ttext=0 --oformat binary`, exactly like `drivers/win95` and the test ROMs in `sim/*`; a small
Python step (in the style of `tools/mkne.py`) pads to 32 KB and fixes the checksum byte.
Source in a new `rom/vgabios/` (or `bios/vga/`), output `build/rom/vgabios.bin`. 386/486
instructions are allowed (the CPU is a 486); keep 16-bit addressing so the code runs
unchanged in real and V86 mode.

**Structure** (files): `header.S` (55 AA 40, entry jmp, PCI-less, checksum, "IBM" at 0x1E for
old detection code), `init.S` (POST entry, BDA, vectors 10h/1Fh/43h/6Dh), `int10.S` (dispatcher
table by AH), `modes.S` (set mode from the parameter table), `text.S` (cursor, scroll,
char/attr, teletype, write string), `pixel.S` (0Ch/0Dh per memory model), `palette.S` (10xx),
`fonts.S` + `fontdata.S` (11xx and the three fonts, 9-dot fix-up tables), `info.S` (12xx, 1Ah,
1Bh, 1Ch), `vbe.S` (4Fxx over ASVGA), `tables.S` (parameter table, static functionality
table, save-pointer table, VBE mode list).

**Size budget** (estimated, hand-written asm):

| Part | Bytes |
|---|---|
| fonts 8x8 (2 KB), 8x14 (3.5 KB), 8x16 (4 KB), 9x14/9x16 fix-ups | ~9.9 KB |
| video parameter table (29 entries x 64 B), functionality / save-pointer tables | ~2.0 KB |
| INT 10h standard functions + init | 6-9 KB |
| VBE 2.0 (info blocks, 6 modes, 4F00-4F0A) | 1.5-2.5 KB |
| total | **~20-24 KB of the 32 KB** |

So it fits the existing window with room to spare; no boot_loader / bitstream change is needed.
The LGPL BIOS needs 31.8 KB for less, because bcc's output is bulky.

**Mode tables onto our hardware**: the standard modes are the IBM parameter-table values
(sequencer, misc, CRTC, attribute, GC - public in the IBM VGA technical reference and
reproduced by every VGA BIOS); mode set = ASVGA ENABLE := 0 first (this also clears the
8-bit DAC bit, see below), screen off, sequencer reset, write misc (also selects our 25/28 MHz
clock), sequencer, CRTC (unlock 11h first), attribute, GC, DAC (default 64/256-colour palettes
generated at run time to save space), clear memory, load the font for text modes, BDA. VBE
modes are ASVGA writes in the usual order (ENABLE 0, BPP, XRES, YRES, BANK 0, VIRT_WIDTH, offsets,
ENABLE = 0x41 | 0x80 if no-clear | 0x20 if 8-bit DAC), plus an attribute/GC setting that keeps
the standard VGA quiet behind it.

**VBE functions** (VBE 2.0, LFB only):
- 4F00: "VESA", 2.0, OEM string, mode list 0x101/0x103/0x105 (8 bpp) and 0x111/0x114/0x117
  (16 bpp) - only what `svga_scanout` can show; TotalMemory 32 x 64 KB.
- 4F01: ModeInfo with LFB at 0xE0000000, `ModeAttributes` bit 7 (LFB), bit 6 set (no VGA
  window) until a banked window exists, 5-6-5 masks for 16 bpp.
- 4F02 (bit 14 LFB, bit 15 no-clear; a standard mode number goes to 00h), 4F03, 4F04
  (save/restore: the ASVGA registers in the state buffer - this is also what lets a DOS VM's
  VBE mode survive Alt+Tab, the KNOWN_ISSUES limitation), 4F06 (VIRT_WIDTH), 4F07 (X/Y offset;
  BL=80h waits on 0x3DA, which follows the VGA timing - see risks), 4F08 (ENABLE bit 5), 4F09
  (DAC writes; reads come from vga.v, 6-bit), 4F0A (optional, a tiny protected-mode table for
  4F07/4F09). 4F05 returns "not supported" until hardware maps a bank (Part 1.4).

**What to drop**: MDA/Hercules (mode 07h and 0Fh, the 3Bx CRTC, mono emulation - `vga.v`
does not implement mono emulation anyway), CGA snow handling, EGA/CGA *adapter* emulation
(the CGA/EGA *modes* 04h-06h, 0Dh-10h stay: they are just table entries and Prince of Persia,
old games and BASIC use them), light pen (04h), the PCI BIOS hooks, and debug port
output. 1Ch can be implemented simply (save/restore of the register set + DAC + BDA) - it is
rare but cheap.

**Fix-ups for our known issues that come for free**:
- Every INT 10h 00h (and 4F02 with a standard mode) writes ASVGA ENABLE = 0 - like
  SeaVGABIOS. The 8-bit DAC bit is cleared with it, so **"Splash screen colours wrong after a
  Windows-only restart from 256 colours"** and the inverted Doom colours in a DOS box are
  fixed by the BIOS, independent of the driver's Disable. (The windowed-DOS-box side effect
  of this is exactly what ARTYVDD's 0x1CE/0x1CF trap already handles.)
- A debug build can log each call on 0x8888 (simulation console) or into a RAM ring buffer
  on the board (not the UART: on the board each OUT can stall the CPU and change Windows'
  timing - KNOWN_ISSUES, Restart hang). That makes "what did the VGA BIOS do during Restart"
  answerable, which it is not today.
- The same image can be loaded into QEMU (isapc `-vga std`, VGA ROM replaced via `-L`/romfile),
  so **QEMU and the board would run the same VGA BIOS**. Today they cannot: KNOWN_ISSUES records
  that Windows crashes early in QEMU with the board's LGPL VGA BIOS, so the board's video
  path has never had a faithful QEMU copy.

**Licensing**: the LGPL vgabios is LGPL-2.1 (shipping it as a binary obliges us to offer its
source and our patch - today neither is in the repo; ao486 only has the diff). Our own BIOS has
no such obligation and can carry the project's licence. The **fonts** are the one licensing
question: copying the IBM glyphs out of the LGPL BIOS would bring that question back. Options:
draw / convert from a permissively licensed CP437 font (e.g. a public-domain 8x8 set; an OFL or
BSD bitmap font with box-drawing characters for 8x14/8x16), or generate them from a TrueType
"Perfect DOS VGA"-style font whose licence allows it - decide before writing `fontdata.S`.
The practical benefits weigh more than the licence: we can read, debug and change it, it gets
VBE, and it fits.

## 1.3 Testing plan

What exists: `sim/pc_soc` (Verilator) captures frames from the VGA output pins after the
SVGA/standard mux (`CAPTURE=1`, `+capture_at=N`, `+capture_every=N` -> `build/frame_<cycle>.ppm`,
`make frame`, `tools/ppm2png.py`), so text, VGA and ASVGA modes are all captured; `+asvgatrace`
logs ASVGA writes; `tb_pc_soc` reports line/frame rates; test ROMs (`sim/vga_test`,
`sim/svga_test`) run without any BIOS. QEMU 10.2 with SeaBIOS / SeaVGABIOS (`tools/w95run.py`:
screenshots, port 0xE9 log, ASVGA write trace). **Do not reuse sim/pc_soc's build directory**
(other jobs use it; `B := build` and the tb's frame path are fixed): use a copy like the
existing `sim/pc_soc_ao/`, e.g. `sim/vgabios/` with its own Makefile including the same sources.

1. **INT 10h call trace** (QEMU + gdb at the VGA BIOS entry, as in 1.1.1) for: DOS boot, Windows
   boot to the desktop with our driver and with VGA.DRV, MS-DOS Prompt window / full screen /
   `mode con lines=50`, Restart, Wolf3D, Prince of Persia, Doom. This fixes the function list
   and gives the regression cases.
2. **Mode-by-mode register comparison in simulation**: a test "system ROM" (64 KB at 0xF0000, like
   `vga_test.S`: stack, IVT, BDA) that calls the VGA ROM's init at C000:0003, then for every
   mode 00h-13h (+ 80x50, + each VBE mode) calls INT 10h, writes a fixed pattern through INT 10h
   (09h / 0Eh / 0Ch) and then directly, dumps every VGA register (misc, 5 sequencer, 25 CRTC,
   9 GC, 21 attribute, 256 DAC, ASVGA), the BDA video fields and 1Bh's buffer on 0x8888, and
   captures a frame. Run it with the LGPL BIOS and with ours (Makefile: a `VGABIOS=` variable
   instead of the 32 KB of zeros test ROMs get today), diff the dumps (differences must be
   explained: e.g. our ASVGA ENABLE write) and compare the frames pixel by pixel - text modes
   must match exactly when the font is the same, otherwise visually.
3. **QEMU**: the same test as a DOS .COM (logging on 0xE9) under QEMU with our ROM replacing
   SeaVGABIOS, compared with SeaVGABIOS (a second, independent reference, with VBE); then
   `w95run.py` boots of the Windows image with our ROM: splash, desktop in 16 / 256 colours, DOS
   box, Alt+Enter, VGATEST, Restart.
4. **Board** (flash only, no bitstream build; ask before loading): DOS prompt, `mode co80`,
   `mode con lines=50`, EDIT, FreeDOS, Win95 boot / splash after a 256-colour Windows-only
   restart (the KNOWN_ISSUES case), Safe Mode (VGA.DRV), DOS box / full screen, Wolf3D, PoP
   (VGA, EGA and CGA settings), Doom, a VBE program (e.g. a VESA test like `vbetest`, Quake in
   a VESA mode), Restart and Shut Down. Keep the LGPL BIOS image next to it to switch back.

## 1.4 Effort and risks

| Step | Sessions |
|---|---|
| Trace tool + inventory from real software | 1 |
| Skeleton: header, POST init, fonts, mode 03h/13h/12h, teletype/cursor/scroll; sim test ROM + register dump diff | 2-3 |
| All standard modes and functions (00h-13h, 10xx, 11xx, 12xx, 1Ah-1Ch), parameter tables | 2-3 |
| VBE 2.0 over ASVGA (4F00-4F0A, LFB only) | 1-2 |
| QEMU + Windows 95 + DOS games integration, board validation | 2-3 |
| **Total** | **8-12** |
| Optional hardware: A0000 bank window onto the framebuffer (pc_bus route + ASVGA BANK), 0x3DA retrace from the SVGA scanout while ASVGA is on | +1-2 (each needs a Vivado build) |

Risks:
- **Windows 95's VDD and VGA.DRV** depend on the exact register values of modes 03h/12h/13h
  (they save and restore the state they see; a wrong default - e.g. CRTC offset, attribute
  mode control, the 9-dot bit - shows up only after a VM switch). Mitigation: the register
  diff against the LGPL BIOS for every mode, and the Windows VM-switch cases in QEMU.
- **The VDD's INT 10h use is not fully known** (1130h, 1Ah, 1Bh, 12h; message mode, the
  grabber). The trace in step 1 is the mitigation; until then the "expected" rows above are
  assumptions.
- **DOS games programming the VGA directly** (mode X, split screen via line compare, pel
  panning, unchained 360x480) are a `vga.v` question, not a BIOS one - but they start from the
  BIOS's mode 13h state, so that must match the IBM values bit for bit.
- **Fonts**: the look of text mode depends on them; a different 8x16 font is visible to the
  user and to anyone comparing frames with the old BIOS. Decide the font source first.
- **The Restart hang**: an INT 10h mode set inside Windows' shutdown reproduced the symptom
  (KNOWN_ISSUES). The current evidence points at our core / VMM's callback path, not the VGA
  BIOS, so an own VGA BIOS should not be expected to fix it - but it removes one unknown and
  gives a log.
- **V86 restrictions**: code that writes into its own ROM segment (variables in the ROM) works
  on the board (RAM) but not in a VM that maps it read-only, and not in QEMU. Keep all state in
  the BDA / caller buffers.
- **VBE limits of the hardware**: only 6 modes, no 15/24/32 bpp, no 320x200 VBE modes, no banked
  window, DAC reads 6-bit. Programs that need more will still not run; the mode list must
  report only what the scanout shows.

---

# Part 2 - a system BIOS with a setup screen

**Status (19 Nov 2026): implemented as `bios/sys` (S0-S2, no setup UI yet) - see docs/SYS_BIOS.md.**

## 2.1 What the Bochs BIOS does for us, and the minimum a replacement needs

Today (Bochs 2.6.2 rombios as configured above): POST (PIC 08h/70h, PIT 18.2 Hz, DMA, 8042
self-test + keyboard reset - it waits out long timeouts without a keyboard, PORTING.md - PS/2
mouse, RTC), memory size from CMOS 0x15-0x18 / 0x30-0x31 / 0x34-0x35 (no probing), option-ROM
scan at C0000 (calls the VGA BIOS), INT 13h hard disk on IDE (CHS, LBA translation from CMOS
0x39, EDD 41h-48h), INT 13h floppy code without a controller, INT 15h (87h block move, 88h,
C0h, C2h PS/2 mouse, E801h, E820h, 86h/83h wait via RTC, 4Fh, 90h/91h, A20 24xxh), INT 16h,
INT 1Ah (RTC), INT 19h boot (hard disk unless CMOS 0x2D bit 5), INT 09h / 74h / 70h handlers,
Ctrl+Alt+Del, the CMOS shutdown byte. No PCI BIOS, no PnP BIOS, no APM, no El Torito, no
setup screen. Windows 95 then runs its own protected-mode IDE, keyboard, mouse and VGA drivers
and touches the BIOS mostly at boot, through INT 13h until IOS takes over, INT 15h E820/E801/88h,
and in V86 for DOS VMs and on exit (WIN.COM's restart: INT 13h AH=00h per disk, 1234h to 0:472,
`jmp FFFF:0000` - KNOWN_ISSUES).

Minimum for a replacement to boot DOS and Windows 95 here:

- Reset entry at F000:FFF0 with CS base 0xF0000 (no high alias exists), caches already on
  (CPU_DIFFERENCES R1), CPU signature 045Bh in EDX (R2), CPUID present on our core.
- POST: PIC, PIT, DMA 8237 x2 (+ page registers), 8042 (self-test, keyboard enable, mouse
  port), RTC (register B, periodic off), BDA/EBDA, IVT with dummy handlers for every vector
  (KNOWN_ISSUES: the Bochs BIOS leaves 78h-FFh zero), equipment word from what is present
  (probe the FPU - FNINIT/FNSTSW or CPUID EDX bit 0 - instead of trusting CMOS 0x14),
  VGA option ROM call, other option ROMs C8000-DFFFF (none today, but NE2000 boot ROMs exist).
- Memory: trust CMOS / a known 128 MB, or probe in 1 MB steps (fast) - the DDR3 above 128 MB is
  the framebuffer and must not be reported. E820: 0-9FC00 RAM, 9FC00-A0000 EBDA, F0000-100000
  reserved, 1 MB-128 MB RAM; the framebuffer as reserved (optional).
- INT 13h: one IDE disk (ao486 `hdd.v`, PIO, IDENTIFY from `boot_config`): reset, read, write,
  verify, get parameters (CHS with LBA translation), EDD 41h-48h. INT 13h floppy: return "no
  drive" cleanly.
- INT 15h: 87h (block move - needs a protected-mode switch), 88h, 89h optional, C0h, C2h (PS/2
  mouse for DOS drivers), E801h, E820h, 86h, 4Fh, 90h/91h, A20 (always on: report on).
- INT 16h (all AT/enhanced functions), INT 09h (scan code set 1 from the 8042 translation),
  INT 1Ah (RTC + tick count, midnight flag), INT 08h, INT 1Ch, INT 70h, INT 74h, INT 75h (FPU
  IRQ 13 -> NMI chain), INT 11h, 12h, 17h/14h stubs (no ports), INT 18h, INT 19h.
- Warm boot (1234h at 0:472 + jmp FFFF:0): on this board a jump to FFFF:0 does not reset the
  devices, so a clean choice is to request the full reset (8042 FEh / port 92h -> `sys_reset_req`)
  - which also restores the BIOS image and CMOS. Decide deliberately: it changes Windows'
  Restart path (a lead for the Restart hang, KNOWN_ISSUES).

Size: 16-24 KB of hand-written asm for that list, plus the setup screen (below).

## 2.2 A setup screen

Entered with Del / F2 during POST, drawn with INT 10h text (our VGA BIOS), driven by INT 16h.
Settings that make sense on this machine, and what each needs underneath:

| Setting | Where it is decided today | What the hardware would need |
|---|---|---|
| Date / time | build date in `boot_config`, rewritten on every reset | nothing to set it (RTC registers); to keep it across resets `boot_config` must run only after FPGA configuration, not on warm resets; across power-off there is no battery - only "date of the last save in flash" or NTP from DOS |
| Boot device / **disk image on the SD card** | `mkbootcfg --hd/--hd-base`, one disk | a CPU-visible copy of the hdd management registers (geometry, base sector, IDENTIFY) so the BIOS can pick one of several images on the card. The only real "boot order" choice this machine has |
| Sound Blaster IRQ (5/7/10/2) and DMA (1/3 and 5/6/7) | fixed in `pc_soc.v`/`pc_peripherals.v`; mixer 0x80/0x81 read constants | `sb16.v`: writable 0x80/0x81 (as a real SB16), the IRQ routed to the chosen PIC input and the DMA request to the chosen 8237 / `dma16` channel - a mux, small. The BIOS writes 0x80/0x81 at POST; Windows' SB16 driver and BLASTER must agree (the user sets them to match) |
| NE2000 I/O base and IRQ | `BASE 16'h0300`, IRQ 3, and the I/O filter lists only 0x300-0x31F | a runtime base compare in `ne2000.v`, an IRQ mux, and filter entries for the alternatives (both `avalon_io.v` and `cpu_io.v`) |
| L2 cache on/off | build option `L2_CACHE` | a runtime enable (and flush on enable) in `ddr3_bridge` |
| Write combining | SW0 (`wc_disable`) | OR a software bit into `wc_disable` |
| Internal cache (CR0.CD) | on from reset | nothing: the BIOS sets CR0 (CD = 1 with NW = 0) - useful for timing-sensitive old games |
| Memory test (quick / full / off) | - | nothing; full 128 MB test takes tens of seconds |
| Keyboard typematic, NumLock at boot | - | nothing (8042 commands, already handled by `ps2_device`) |
| FPU present (report / disable) | CMOS 0x14 always "x87" | nothing for reporting; actual disable is a build option |
| Video: 8-bit DAC reset at POST, ASVGA off | - | nothing (VGA BIOS) |

**Where the settings live**:
- **Configuration port**: the switches above (SB / NE2000 resources, L2, WC, hdd image) need one
  small register block, e.g. an index/data pair at a free port (0x8890 would need a filter
  entry; a chipset-style 0x22/0x23 would too). Reset only at FPGA configuration.
- **CMOS / RTC** for the values (as on a real PC: 0x10-0x2D checksummed, extended area
  0x40-0x7F for ours). Only useful once `boot_config` stops overwriting it on warm resets.
- **QSPI flash** for persistence across power-off: one 64 KB sector next to the BIOS image
  (e.g. 0xC20000, the S25FL128S has 64 KB sectors) holding a copy of the CMOS settings. Needs a
  CPU-visible SPI port muxed with `boot_loader` after `done` (a byte shift register + CS bit,
  roughly 50-100 LUTs; the loader already drives these pins). The BIOS reads it at POST and
  writes it on "Save & Exit" (write enable, sector erase, page program, poll status).
- `boot_config` keeps the timing entries (PIT/RTC cycles) and the IDENTIFY data; the CMOS image
  becomes defaults only.

## 2.3 Start from the Bochs BIOS, SeaBIOS, or from scratch?

| | Bochs rombios (today) | SeaBIOS | From scratch |
|---|---|---|---|
| Licence | LGPL-2.1 | LGPL-3 | ours |
| Toolchain | bcc / as86 (not installed), source not in repo | gcc + binutils (present) | GNU as (present) |
| Size | 64 KB, ~24 KB free | QEMU's `bios.bin` 128 KB (needs E0000-FFFFF: boot_loader change + build); a trimmed config might fit 64 KB - unmeasured | 20-30 KB with setup |
| Fit for our hardware | known to work (this is what runs) | Windows 95 was installed under it in QEMU isapc; in "QEMU mode" it takes memory from CMOS 0x34/0x35 when fw_cfg is absent; needs a 486 without TSC path (PIT timing) - exercised by QEMU `-cpu 486`, but our CPUID differs | written for exactly this board |
| Setup screen | add in bcc C - awkward | none (F12 boot menu only); C, readable | designed in |
| Debuggability | poor (no source here) | good | best |

Recommendation: **from scratch for the long term**, because the setup screen, the settings
hardware and the warm-reset behaviour are all specific to this board, and the BIOS notes in
docs/CPU_DIFFERENCES.md were collected for exactly this. **But try SeaBIOS on the board early as
a cheap experiment**: QEMU and the board would then run the same BIOS pair (SeaBIOS +
SeaVGABIOS - though SeaVGABIOS's isavga build is 38 KB, so that needs the larger window too),
which directly attacks "no faithful QEMU copy of the board" in the Restart-hang analysis. That
needs a boot_loader with a bigger image (e.g. 128 KB at E0000 + 64 KB at C0000) - one Vivado
build - and is worth doing only if the Restart hang is still open by then.

## 2.4 Effort and risks

| Step | Sessions |
|---|---|
| POST, IVT/BDA, PIC/PIT/DMA/8042/RTC, option ROM call, INT 10h-less debug output on 0x8888 | 2-3 |
| INT 13h IDE (CHS, translation, EDD), INT 19h, boot DOS from the SD image in simulation | 2-3 |
| INT 15h (87h with a PM switch, E820/E801/88h, C2h mouse, 86h), INT 16h/09h, INT 1Ah/70h, warm boot | 3-4 |
| Windows 95 boot + DOS games + Restart in QEMU and on the board | 2-3 |
| Setup screen (menus, CMOS checksum, defaults, save) | 2-3 |
| Hardware for the settings: config port, writable SB16 0x80/0x81 + IRQ/DMA mux, boot_config cold-only, SPI flash port, NE2000 base/IRQ, L2/WC bits | 3-5 (Vivado builds, BRAM-free) |
| **Total** | **14-21** (BIOS ~11-16, hardware ~3-5) |

Risks:
- **INT 15h 87h / E820 / C2h and the 8042 details** are where Windows 95, HIMEM.SYS, EMM386 and
  DOS mouse drivers differ in what they expect; each is a boot that fails in a new way.
- **Warm-boot / Restart semantics** interact with the open Restart hang; changing them can mask
  or move the bug. Change it as its own step, with the hang's diagnostics running.
- **Timing loops**: the Bochs BIOS's IDE timeouts were rescaled by ao486 because they counted
  in loop iterations; ours must time with the PIT or the RTC, not with loops, since our core's
  speed keeps changing (pipeline work).
- **Settings that Windows does not know about**: if the BIOS moves the SB16 to IRQ 7, Windows'
  registry still says 5 until the user changes it in Device Manager (there is no PnP BIOS to
  tell it). A PnP BIOS (or ISA PnP on the cards) is a large extra project; leave it out.
- **FPGA space**: 98.9 % BRAM; every settings register must be LUT-based, and LUTs are at ~90 %
  on the checkpoint builds.

---

# Recommended order of work

1. **Trace tool** (QEMU + gdb at the VGA BIOS's INT 10h entry, a script in `tools/`): record the
   real INT 10h usage of DOS, Windows 95 (boot, VGA.DRV, DOS boxes, Restart) and the games.
   Turns the "expected" rows of 1.1 into facts. 1 session.
2. **Test harness first**: `sim/vgabios/` (own build directory) with the register-dump test ROM
   and a `VGABIOS=` image option; record the LGPL BIOS's dumps and frames as the reference.
3. **Own VGA BIOS, standard VGA part**, mode by mode against the reference; decide the font source
   before writing the font data. Swap it in on the board through `flash_bios.tcl` (parameterise
   its two input files) - no bitstream build. This alone fixes the splash/8-bit-DAC issue.
4. **VBE 2.0 over ASVGA** (LFB only), then decide on the optional bank window / 0x3DA hardware.
5. **Hardware for settings**, smallest and most useful first: `boot_config` on cold reset only
   (keeps the clock and CMOS across Restart), writable SB16 0x80/0x81 with the IRQ/DMA mux, a
   config register for L2/WC, the SPI flash port.
6. **Own system BIOS** from scratch (POST, INT 13h, INT 15h/16h/1Ah, boot), first in simulation
   and QEMU, then the board; optionally a SeaBIOS-on-the-board experiment before it if the
   Restart hang still needs a QEMU-identical machine.
7. **Setup screen** on top of 5 and 6.

Record every CPU difference the BIOS work runs into in docs/CPU_DIFFERENCES.md ("BIOS notes").
