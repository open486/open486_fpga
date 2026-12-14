# Own VGA BIOS: implementation plan (18 Nov 2026)

The coding plan for Part 1 of docs/OWN_BIOS_PLAN.md: a VGA BIOS of our own for the 32 KB slot at
0xC0000, with the standard IBM VGA functions on the VGA (ao486's `vga.v` when this was written, now our
`vga_core.v` / `vga_render.v`, docs/VGA_OWN.md) and VBE 2.0 on our ASVGA hardware.
The background (what the LGPL BIOS of the time did, the trace findings, why) is in OWN_BIOS_PLAN.md
and is not repeated here. **Status (18 Nov 2026): M0-M3 implemented** - see section 8 for what
was built, how it was tested, the known differences from the reference BIOS and the board step.
Since 1 Dec 2026 (ao486 removed, docs/AO486_REMOVAL.md) this is the only VGA BIOS: the LGPL vgabios image and its
reference dumps are gone, and comparisons use SeaVGABIOS (`bios/vga/test/ref/qemu_sea.txt`, `make -C sim/vgabios cmp`).

Ground rules for all of the code:
- **No glyph data, tables or code are taken from the LGPL vgabios** (nor from SeaVGABIOS).
  Register values come from the IBM VGA documentation and from register **dumps** of the running
  hardware, which record what the hardware is in, not anyone's source.
- **The ROM is never written.** In a Windows VM it can be mapped read-only, and in QEMU it is
  ROM. All state lives in the BDA (40:xx), in caller buffers, or in the hardware.
- **Code runs in real mode and in V86 mode unchanged**: 16-bit addressing, no protected-mode
  tricks except where the mode is checked first (see VBE memory clear), and nothing above i486
  (`.arch i486`).

---

## 1. Source layout, toolchain, ROM rules, flash image

### 1.1 Files

```
bios/vga/
  Makefile         build (drivers/win95 style), output build/rom/vga/vgabios.bin
  vgabios.ld       linker script: header first at 0, .text, .rodata, fonts last; size assert
  vgabios.S        top file: .include of everything below, in this order
  inc/bda.inc      BDA offsets (40:49 ... 40:A8), ports, ASVGA indices, constants
  inc/macros.inc   CS-relative access helpers, debug-log macro (off in release builds)
  header.S         ROM header, entry jump, "IBM" signature, version string
  init.S           POST entry (C000:0003): hardware reset state, font, mode 03h, vectors, BDA
  int10.S          INT 10h entry, register save/restore, dispatch table by AH (and 4Fh -> vbe.S)
  modeset.S        AH=00h: table lookup, register programming, memory clear, font, BDA
  regs.S           low-level writers: seq / CRTC / attribute (flip-flop) / GC / misc / DAC
  text.S           01h-03h, 05h-0Ah, 0Eh, 13h in text modes
  gfx.S            0Ch/0Dh and the graphics-mode paths of 09h/0Ah/0Eh/13h (per memory model)
  palette.S        0Bh, 1000h-101Bh
  font.S           1100h-1124h, 1130h, the font loader into plane 2
  info.S           12h (BL=10h, 20h, 30h-36h), 1Ah, 1Bh, 1Ch
  vbe.S            4F00h-4F0Ah over ASVGA
  tables/modes.S   video parameter table (IBM layout, 29 x 64 bytes) + per-mode extras
  tables/vbe.S     VBE mode list, mode descriptors, controller info strings
  tables/misc.S    save-pointer table, secondary save-pointer table, DCC table, 1Bh static table,
                   default palettes (64-entry EGA, 256-entry mode 13h)
  fonts/           *.txt font sources (format in 1.5); converted at build time
  test/            the sim/QEMU test program sources (vgadump.S, see 3.1)
```

`bios/` leaves room for `bios/system/` (Part 2) later.

### 1.2 Toolchain and Makefile

As in `drivers/win95/Makefile`: GNU as (`--32`, `.code16`, `.intel_syntax noprefix`,
`.arch i486`), ld, objcopy, plus Python tools in `tools/`:

```make
ROOT := ../..
B    := $(ROOT)/build/rom/vga
FONTS := $(B)/font8x8.bin $(B)/font8x14.bin $(B)/font8x16.bin $(B)/font8x14alt.bin $(B)/font8x16alt.bin
LOG  ?= 0                          # 1: debug log of every call (see 2.9)

all: $(B)/vgabios.bin

$(B)/font%.bin: fonts/vga%.txt $(ROOT)/tools/mkfont.py
	mkdir -p $(B)
	python3 $(ROOT)/tools/mkfont.py build $< -o $@

$(B)/vgabios.bin: vgabios.S vgabios.ld $(wildcard *.S inc/*.inc tables/*.S) $(FONTS) $(ROOT)/tools/mkrom.py
	as --32 -I . -I inc -I $(B) --defsym LOG=$(LOG) -o $(B)/vgabios.o vgabios.S
	ld -m elf_i386 -T vgabios.ld -o $(B)/vgabios.elf $(B)/vgabios.o
	objcopy -O binary $(B)/vgabios.elf $(B)/vgabios.raw
	python3 $(ROOT)/tools/mkrom.py $(B)/vgabios.raw -o $@ --size 32768 --map $(B)/vgabios.map
```

Fonts are pulled in with `.incbin "font8x16.bin"` (found through `-I $(B)`). `vgabios.ld`
places `.text` at 0, then `.rodata`, then the fonts, and ends with
`ASSERT(. <= 0x7FFF, "VGA BIOS larger than 32 KB - 1")`; the last byte is the checksum.

`tools/mkrom.py` (new, about 40 lines): it pads to `--size` with zeros, checks that byte 2
(`size / 512`) is correct, sets the last byte so that all bytes sum to 0 mod 256, and fails if
the raw image is too big. It writes a size report: bytes used by each section, taken from
`--map` / `nm`.

### 1.3 ROM header and rules

| Offset | Content |
|---|---|
| 0x00 | `55 AA` |
| 0x02 | `0x40` (32 KB in 512-byte blocks; stays 0x40 even if the code is smaller - the slot is 32 KB) |
| 0x03 | `jmp near init` (3 bytes; the system BIOS far-calls C000:0003) |
| 0x06-0x17 | version / date string space ("ARTY VGA BIOS x.y") |
| 0x18 | 0x0000 (no PCI data structure: ISA card) |
| 0x1E | `"IBM"` - some old detection code checks C000:001E for it |
| 0x7FFF | checksum byte (mkrom.py) |

`init` must `retf`, keep every register except flags, and run with any DS/ES. All ROM data is
reached through `cs:`; `CS` is always `C000h`, and nothing depends on the ROM being at any other
segment.

### 1.4 Landing in the flash image (the plan; done - `BIOS_IMG` / `VGABIOS_IMG`, both defaulting to our images
since 1 Dec 2026)

- Then `hw/scripts/flash_bios.tcl` concatenates two hard-coded files
  (`third_party/ao486/sd/bios/bochs_legacy`, `third_party/ao486/sd/vgabios/vgabios-lgpl`) and
  checks for 98304 bytes. **Change needed**: take the two images as optional arguments, e.g.
  `-tclargs <bit> [part] [bios.bin] [vgabios.bin]`, or through environment variables `BIOS_IMG` /
  `VGABIOS_IMG` with the current files as defaults. Check that each image is exactly 65536 /
  32768 bytes, not only the total. Nothing else changes: the boot loader takes
  words 16384-24575 of the image to 0xC0000 whatever they contain. No Vivado *build* is needed,
  only the flash-programming run (ask the user before loading the board).
- `sim/pc_soc/Makefile` has `VGABIOS_BIN := ...vgabios-lgpl`. In the harness copy (3.1) it
  becomes `VGABIOS ?= lgpl|own|<path>`. Non-`bios` test ROMs also get the VGA BIOS appended
  instead of 32 KB of zeros.
- Keep the LGPL image next to ours on the PC: switching back is one more flash run. (Until 1 Dec 2026.)

### 1.5 Fonts

**(a) Freely usable CP437 fonts found**

| Font | Sizes | Licence | Provenance / coverage | Source |
|---|---|---|---|---|
| **Spleen** (Frederic Cambus) | 8x16 (also 5x8, 6x12, larger) | **BSD 2-Clause** | Original design. "As of Spleen 2.0.0, the 8x16 ... versions have full support for Code page 437". BDF sources, PSF/FON releases. Modern look, not IBM-like | https://github.com/fcambus/spleen |
| **Modern DOS** (Jayvee Enaguas) | 8x16 (an 8x14 existed in 2017 versions) | **CC0 1.0** | Based on the IBM VGA 8x16 and Verite 8x16 fonts: some glyphs are exactly IBM's, others adapted. Its changelog says later versions dropped the CP437 variants. Available as all-256-glyph CP437 bitmap arrays through PC Face (code MIT, Modern DOS bitmaps MIT or CC0) | https://github.com/susam/pcface, https://www.dafont.com/modern-dos.font |
| **font8x8** (Daniel Hepper) | 8x8 | **Public domain** | From Marcel Sondaar's `font8_8.asm`, whose header credits "International Business Machines (public domain VGA fonts)" - so the glyphs are IBM's, declared public domain. Organised by Unicode block (basic, latin, box, block, greek, misc, ...), not in CP437 order; the CP437 symbols 01h-1Fh may not all be there | https://github.com/dhepper/font8x8 |

Not usable under the rule (public domain / MIT / BSD / CC0 only): Terminus (OFL), the
Ultimate Oldschool PC Font Pack (CC BY-SA, IBM copies), the Linux / kbd console fonts and
FreeDOS CPI fonts (GPL), and the LGPL vgabios fonts (excluded anyway). **I found no 8x14 CP437
font with both a permissive licence and a clean provenance.**

**Recommendation**: start M1 with **Spleen 8x16**, which has a clean licence and an original
design, imported with the converter. The user draws **8x14 and 8x8** in our format; the
converter can produce a starting point from the 8x16 (see `derive` below). If the user wants the
classic IBM look, they can redraw 8x16 later in the same file. Modern DOS (CC0) or font8x8 (PD)
are legally usable but carry IBM-derived glyphs - the user decides (open question Q1).

**(b) Font source format (what the user draws into)**

One text file per font in `bios/vga/fonts/`: `vga8x16.txt`, `vga8x14.txt`, `vga8x8.txt`, and
optionally `vga8x16alt.txt` / `vga8x14alt.txt` (the 9-dot alternates, see below). UTF-8 text:

```
; Arty VGA BIOS font - 8x16, code page 437
; licence: <text> ; source: <where it came from / "drawn by ...">
size 8x16
glyph 00
........
........
(16 rows in all)
glyph 01  ☺
........
.######.
#......#
...
glyph 41  A
...
```

Rules, all checked by the converter:
- Lines starting with `;` are comments, and blank lines are ignored - except inside a glyph,
  which is exactly *H* rows.
- `size WxH`: W must be 8; H is 8, 14 or 16.
- `glyph XX [label]`: XX is the two-digit hex CP437 code. For a full font, all 256 glyphs
  appear in ascending order, 00 to FF, with no gaps. The label is free text (the converter
  writes the Unicode character there on import and ignores it on build).
- Each row is exactly 8 characters: `#` = pixel on, `.` = pixel off. Any other character is an
  error with file:line.
- Alternate files (`size 8x16 alt`) hold only the glyphs that need a 9-dot replacement, in
  ascending order. For each one, the BIOS uses the alternate instead of the normal glyph when
  the mode is 9 dots wide (the IBM scheme for M, W, T and similar glyphs whose right column
  would otherwise touch the next character).

Binary output (`mkfont.py build`): 256 x H bytes; glyph *n* at offset *n* x H; one byte per row,
top row first; bit 7 = leftmost pixel. This is the layout the BIOS copies into plane 2 (each
glyph padded to 32 bytes there) and that INT 43h / 1Fh / 1130h hand to programs. Alternate
output: for each glyph, its code byte followed by H bytes, then a `00` terminator (the
format the 1130h alternate pointers use).

**`tools/mkfont.py`** (new; Python standard library only, to match the other tools):
- `build FILE.txt -o FILE.bin` - validate and convert, as above.
- `import-bdf FONT.bdf --size 8x16 -o FILE.txt` - pick the 256 CP437 glyphs from a BDF by
  Unicode code point, through a built-in CP437 -> Unicode table that includes the graphic
  meanings of 00h-1Fh (☺ ☻ ♥ ... ▼) and 7Fh (⌂) - Python's `cp437` codec maps those to control
  characters, so the table must be explicit. It places the BDF bitmap in the 8xH cell using
  the BDF's bounding box and ascent, writes the licence comment from the BDF properties, and
  lists missing glyphs as empty glyphs with a `; MISSING` comment.
- `derive FILE.txt --to 8x14 -o FILE14.txt` - a starting point for drawing: drops rows by a
  fixed rule (the top and bottom blank rows of the 8x16 cell). `--to 8x8` downsamples. The
  output is meant to be edited, not used as-is.
- `preview FILE.txt -o FILE.png` - a 16x16 glyph sheet (PPM written, then `tools/ppm2png.py`),
  with a 9-dot rendering option that duplicates column 8 for C0h-DFh, as the hardware does
  with attribute mode bit 2.
- `check` - the build validation alone, for use while drawing.

---

## 2. Modules, in implementation order

Sizes are estimates for hand-written code; the fonts are exact. The running total must stay
under 32,767 bytes.

### 2.1 Core: header, init, INT 10h entry, register writers (M1) - ~1.2 KB

- **init (C000:0003)**:
  1. Unlock CRTC (11h bit 7 = 0).
  2. ASVGA: write ENABLE = 0 (also clears the 8-bit DAC bit).
  3. Set the hardware to the mode 03h state (`modeset` with AL = 03h, no BDA assumptions).
  4. Set the vectors: INT 10h -> `int10`, INT 1Fh -> upper half of the 8x8 font, INT 43h ->
     8x16 font, INT 6Dh -> `int10` (some programs call the "original" VGA BIOS entry), and INT
     1Dh -> a small CGA 6845 parameter table (old CGA software reads it).
  5. BDA: 40:10 bits 4-5 = 10b (80x25 colour), 40:87 = 60h, 40:88 = 09h (feature/switch
     setting for a colour display), 40:89 = 11h (VGA active, 400 lines, default palette loading
     on), 40:8A = DCC index for "VGA colour", and 40:A8 = far pointer to the save-pointer table.
  6. Print nothing (the system BIOS prints its own banner).
- **int10**: `sti`, save registers, `cld`, dispatch on AH through a jump table (00h-1Ch, and
  4Fh to `vbe`); unknown functions return with registers unchanged (AH as the caller left it,
  the IBM behaviour). Keep a fast path for 0Eh / 0Fh / 02h (IO.SYS calls 0Fh about 112,000
  times at boot).
- **regs.S**: `crtc_out(index, value)` using the CRTC base from 40:63; `seq_out`; `gc_out`;
  `attr_out` (read 3DAh first to reset the flip-flop, write index with bit 5 handled -
  `attr_end` sets bit 5 to re-enable video); `misc_out`; `dac_write(first, count, ds:si)`;
  `dac_read`; `wait_retrace`.

### 2.2 Text output (M1) - ~1.8 KB

Functions: 01h (cursor shape - CRTC 0Ah/0Bh, with the CGA-to-VGA cursor emulation when 40:87
bit 0 = 0), 02h/03h (cursor position per page, CRTC 0Eh/0Fh for the active page), 05h (active
page: CRTC 0Ch/0Dh start address), 06h/07h (scroll window up/down, fill attribute BH),
08h (read character/attribute), 09h/0Ah (write character [+attribute] CX times, no cursor
move), 0Eh (teletype: BEL / BS / CR / LF handled, wrap, scroll at the bottom using the
attribute under the cursor), 13h (write string, AL modes 0-3).

BDA fields maintained: 40:49 mode, 40:4A columns, 40:4C page size, 40:4E page offset, 40:50-5F
cursor positions (8 pages), 40:60 cursor shape, 40:62 active page, 40:63 CRTC port (3D4h),
40:65 mode-control (3D8h value), 40:66 palette (3D9h value), 40:84 rows - 1, 40:85 character
height.

### 2.3 Mode set, text modes 03h (M1) and 00h/01h/02h (M3) - ~1.0 KB code + tables

`modeset` (AH=00h; AL bit 7 = do not clear memory - it sets 40:87 bit 7):
1. Look up the entry: mode number -> parameter-table index, with the IBM VGA rule (00h-03h use
   the 400-line entries 17h-18h when 40:89 bit 4 = 400 lines, the 350-line entries 13h-16h when
   it selects 350, and 0-3 for 200; 07h -> 19h; 11h/12h/13h -> 1Ah/1Bh/1Ch).
2. ASVGA ENABLE = 0.
3. Screen off (seq 01h bit 5), synchronous reset (seq 00h = 01h).
4. Misc output (this also selects our 25 / 28 MHz pixel clock through bits 3:2 - 720-wide text
   modes need 28 MHz); seq 01h-04h; seq 00h = 03h.
5. CRTC 00h-18h, with 11h written with bit 7 cleared first.
6. Attribute 00h-13h (palette, mode control, overscan, plane enable, pel panning); GC 00h-08h.
7. DAC: 64-entry EGA palette for 16-colour and text modes, the 256-entry default for 13h, a
   grey-summed version if 40:89 bit 1 says so (101Bh semantics). Skipped if 40:89 bit 3 =
   "default palette loading disabled".
8. Clear memory (unless AL bit 7): text = 0720h words for 16 KB (B8000h) or 32 KB, graphics = all
   planes 0 (map mask 0Fh, 64 KB at A0000h).
9. Text modes: load the font into plane 2 (`font_load`, 2.6), set the cursor shape (06h/07h for
   8x16 = CRTC 0Ah/0Bh = 0Dh/0Eh), point INT 43h at the 8x16 font, and for 9-dot modes apply
   the alternates.
10. BDA (2.2 list), screen on, attribute index bit 5 set.

**Parameter table (tables/modes.S)**: the IBM VGA "video parameter table" layout, because
programs read it through 40:A8 and use mode-specific entries. 29 entries of 64 bytes each:
columns, rows - 1, character height, page length (word), seq 01h-04h, misc, CRTC 00h-18h (25
bytes), attribute 00h-13h (20), GC 00h-08h (9). Values come from the IBM VGA Technical
Reference. Each one is then checked against the register dump of the same mode in simulation
(3.2), so a typo shows up as a dump difference.

| Mode | Use | Resolution | Clock | Memory | Font / cell | Entry |
|---|---|---|---|---|---|---|
| 00h/01h | 40x25 text | 360x400 | 28 MHz | B8000, 2 KB pages x 8 | 8x16 (9-dot) | 17h |
| 02h/03h | 80x25 text | 720x400 | 28 MHz | B8000, 4 KB pages x 8 | 8x16 (9-dot) | 18h |
| 03h + 1112h | 80x50 text | 720x400 | 28 MHz | B8000 | 8x8 | 18h + font |
| 03h 350-line + 1111h | 80x43 | 640x350 | 25 MHz | B8000 | 8x8 | 16h |
| 04h/05h | CGA 4-colour | 320x200 (doubled) | 25 MHz | B8000, CGA interleave (CRTC 17h bit 0 = 0), GC 05h shift = interleave | 8x8 | 04h/05h |
| 06h | CGA 2-colour | 640x200 (doubled) | 25 MHz | B8000, interleave | 8x8 | 06h |
| 07h | MDA text | 720x400 | 28 MHz | B0000, 3B4h CRTC | 8x16 | 19h (M6, optional) |
| 0Dh | EGA 16-colour | 320x200 | 25 MHz, dot clock / 2 | A0000 planar | 8x8 | 0Dh |
| 0Eh | EGA 16-colour | 640x200 | 25 MHz | A0000 planar | 8x8 | 0Eh |
| 0Fh | EGA mono graphics | 640x350 | 25 MHz | A0000 planes 0+2 | 8x14 | 11h (M6, optional) |
| 10h | EGA 16-colour | 640x350 | 25 MHz | A0000 planar | 8x14 | 12h |
| 11h | 2-colour | 640x480 | 25 MHz | A0000 | 8x16 | 1Ah |
| 12h | 16-colour | 640x480 | 25 MHz | A0000 planar | 8x16 | 1Bh |
| 13h | 256-colour | 320x200 (doubled) | 25 MHz | A0000 chain-4, GC 05h bit 6 | 8x8 | 1Ch |

`vga.v` (the VGA at the time) stored but did not implement several bits these modes set: seq 01h shift-load 2/4,
CRTC 14h/17h clock dividers, GC 05h host odd/even and GC 06h chain odd/even, the attribute
mono emulation and misc odd/even page. The CGA and mono modes were the ones most at risk. The
harness showed whether `vga.v` drew them right **with the LGPL BIOS too** - if not, that was a
`vga.v` issue to note, not a BIOS bug.

### 2.4 Graphics output (M2) - ~1.2 KB

0Ch/0Dh pixel write/read, in four variants by memory model:
- CGA 2/4-colour (interleaved B8000, bit 7 of AL = XOR);
- planar 16-colour (write mode 2 with bit mask, or set/reset; read through read map select over
  4 planes);
- 256-colour chain-4 (byte at A000:y*320+x);
- mono 640x350 (M6).

Graphics-mode text (09h/0Ah/0Eh/13h with a font from INT 43h, or INT 1Fh for 80h-FFh in CGA
modes): foreground colour BL, BL bit 7 = XOR, background 0. Scroll (06h/07h) in graphics modes:
move character rows with write mode 1 (planar) or byte moves (13h, CGA).

### 2.5 Palette (M2 for 10xx/1012h/1015h/1017h/1003h, M3 for the rest) - ~0.9 KB + 0.96 KB tables

0Bh (CGA background/palette, through the attribute palette and 40:66), 1000h/1001h/1002h
(attribute palette register / overscan / all + overscan), 1003h (blink vs. bright background,
attribute 10h bit 3), 1007h/1008h/1009h (reads), 1010h/1012h (DAC set one / block),
1013h (colour paging, attribute 10h bit 7 / 14h), 1015h/1017h (DAC read one / block),
1018h/1019h (pel mask 3C6h), 101Ah (colour page state), 101Bh (sum to grey).

Tables: 64-entry EGA DAC palette (192 B) and 256-entry mode 13h default (768 B; 16 EGA colours,
16 grey steps, 9 blocks of 24 hues). The values follow the documented IBM default palette; to
save space they can be generated at run time from the documented rule. Nothing here keeps a
palette copy in RAM (there is none). Reads come from the VGA's DAC (6-bit). In 8-bit DAC VBE modes see
hardware item H3.

### 2.6 Fonts and character generator (M1: 1114h-style load of 8x16 and 1130h; M3: all) - ~0.8 KB code + 9.6 KB fonts + alternates ~0.4 KB

`font_load(table, height, count, first, block)`:
1. Set seq 02h = 04h (plane 2), seq 04h = 07h, GC 04h = 02h, GC 05h = 00h, GC 06h = 04h (A0000,
   64 KB, no odd/even).
2. Copy the glyphs at 32-byte stride into block *n* (block bases 0, 16 KB, 32 KB, 48 KB, 8 KB,
   24 KB, 40 KB, 56 KB).
3. Restore the text-mode sequencer and GC values, the latter from the current mode's
   parameter entry.

Functions:
- 1100h/1110h (user font, ES:BP, CX glyphs from DX, BH bytes per glyph, BL block; 1110h also
  recalculates rows: CRTC 09h max scan line, 12h vertical display end, 0Ah/0Bh cursor, 40:84,
  40:85, 40:4C);
- 1101h/1111h (8x14), 1102h/1112h (8x8), 1104h/1114h (8x16);
- 1103h (block specifier, seq 03h);
- 1120h (INT 1Fh), 1121h (INT 43h user font), 1122h/1123h/1124h (ROM 8x14 / 8x8 / 8x16 for
  graphics, with the row count in BL/DL);
- 1130h (pointers: BH = 0 INT 1Fh, 1 INT 43h, 2 8x14, 3 8x8, 4 8x8 upper half, 5 9x14
  alternates, 6 8x16, 7 9x16 alternates; returns CX = 40:85, DL = 40:84).

The Windows VDD/grabber is expected to use 1130h. Fonts in the ROM are 2,048 + 3,584 + 4,096 =
**9,728 bytes**.

### 2.7 Information and state (M1: 1Ah, 12h BL=10h; M3: the rest) - ~1.0 KB + 0.3 KB tables

- **1Ah**: AL=00h returns BX = 0008h (VGA colour) from the DCC table and 40:8A; AL=01h sets it.
- **12h**:
  - BL=10h: BH = 0 colour, BL = 3 (256 KB), CX = switch / feature bits.
  - BL=20h: alternate print screen (no-op).
  - BL=30h: scan lines 200 / 350 / 400 for the next text mode set, in 40:89 bits 4 and 7.
  - BL=31h: default palette loading on/off.
  - BL=32h: video enable/disable (3C3h; the VGA - check).
  - BL=33h: grey summing.
  - BL=34h: cursor emulation.
  - BL=35h: display switch (return "not supported", AL = 0).
  - BL=36h: screen on/off (seq 01h bit 5).
  - All return AL = 12h on success.
- **1Bh**: a 64-byte state buffer at ES:DI, with a far pointer at its start to the 16-byte
  static functionality table: supported modes bitmap, scan lines 200/350/400, 8 font blocks,
  and the functions that exist.
- **1Ch**: AL=00h size of the buffer for CX's mask (bit 0 hardware, bit 1 BDA, bit 2 DAC), AL=01h
  save, AL=02h restore. Hardware = misc, seq 00h-04h, CRTC 00h-18h, attribute 00h-13h,
  GC 00h-08h, and the latch/index registers as far as the VGA reads them back. DAC = 256x3 +
  pel mask + index. This is also where the ASVGA registers go, in an extension block flagged
  in CX bit 15 (see 2.8).
- **Tables**:
  - 40:A8 save-pointer table: 7 far pointers - parameter table, dynamic save area 0, alpha
    font override 0, graphics font override 0, secondary table, 0, 0.
  - Secondary save-pointer table: length, DCC table, alpha font auxiliary 0, user palette 0.
  - DCC table: 4 header bytes + 2-byte entries.

### 2.8 VBE 2.0 over ASVGA (M4) - ~1.8 KB

ASVGA mode set sequence (`asvga_out(index, value)` = word OUT to 1CEh then 1CFh):

```
ENABLE(4) = 0
BPP(3)    = 8 | 16
XRES(1)   = w        YRES(2) = h
BANK(5)   = 0
VIRT_WIDTH(6) = w    VIRT_HEIGHT(7) = 2 MB / (w * bytes per pixel)
X_OFFSET(8) = 0      Y_OFFSET(9) = 0
ENABLE(4) = 0x01 | 0x40 (LFB) | 0x80 (no clear, always - asvga.v does not clear) | 0x20 if 8-bit DAC was selected
```

The standard VGA behind it is left in mode 13h-like state with the attribute controller on, so
that the DAC snoop path matches what `ARTYSVGA.DRV` does. Check this against the driver's
`asvga_set` before coding.

**Mode table (tables/vbe.S)** - only what `svga_scanout` shows:

| VBE mode | Resolution | bpp | Pitch | Pixel clock (svga_clock_select) | ASVGA XRES/YRES/BPP |
|---|---|---|---|---|---|
| 101h | 640x480 | 8 | 640 | 0 (25.175) | 640/480/8 |
| 103h | 800x600 | 8 | 800 | 1 (40) | 800/600/8 |
| 105h | 1024x768 | 8 | 1024 | 2 (65 / 66.7) | 1024/768/8 |
| 111h | 640x480 | 16 (5:6:5) | 1280 | 0 | 640/480/16 |
| 114h | 800x600 | 16 | 1600 | 1 | 800/600/16 |
| 117h | 1024x768 | 16 | 2048 | 2 | 1024/768/16 |

Functions:
- **4F00h**: VbeInfoBlock.
  - "VESA", version 0200h; OEM string / vendor / product / revision pointers into the ROM.
  - Capabilities: bit 0 = DAC switchable to 8 bits, bit 1 = 1 (not VGA compatible in VBE
    modes).
  - The mode list pointer goes into the ROM, ending in FFFFh; TotalMemory = 32 (x 64 KB).
  - If the caller filled in "VBE2", the VBE 2.0 fields are filled too: OemSoftwareRev and the
    string pointers. Strings are placed in the caller's buffer at offset 100h and beyond, as
    VBE 2.0 requires.
- **4F01h**: ModeInfoBlock.
  - ModeAttributes: bit 0 supported, bit 1 (optional info present), bit 3 colour, bit 4
    graphics, bit 5 not VGA-compatible, bit 7 LFB; bit 6 (no windowed memory) stays set until
    H1 exists.
  - WinA = 0 / granularity 64 / size 64 / segment A000h only with H1.
  - BytesPerScanLine, X/YResolution, char size 8x16, planes 1, BitsPerPixel, banks 1, memory
    model 4 (packed) or 6 (direct), image pages = 2 MB / frame - 1.
  - 5:6:5 mask fields, PhysBasePtr E0000000h, LinBytesPerScanLine.
- **4F02h**: BX bits 0-8 mode, bit 14 LFB (required unless H1), bit 15 no clear. A standard
  mode number (< 100h) goes to `modeset`. 40:49 keeps the last standard mode; the VBE mode
  goes into a free BDA byte (open question Q4).
  - **Memory clear**: in real mode (CR0.PE = 0, from `smsw`), 32-bit stores through an unreal-mode
    FS. In V86 mode use INT 15h AH=87h block moves from a zeroed source: clear 64 KB of plane
    memory at A0000h, then move it repeatedly. That is slow (VGA memory reads; through vga_bridge then) but
    correct. With H1, clear through the bank window instead. Q5 asks whether skipping the clear in V86 is
    acceptable.
- **4F03h**: current mode (VBE mode if ASVGA is on, else 40:49).
- **4F04h**: save/restore state; CX bit 3 = "SVGA state" = the ASVGA registers (9 words) plus
  the 8-bit DAC flag. This gives a DOS program's VBE mode a chance to survive a VM switch if the
  VDD calls it (KNOWN_ISSUES limitation).
- **4F05h**: AX = 014Fh (failed) without H1; with H1, BH=0 set / BH=1 get on window A, DX =
  BANK, plus the far-call entry (WinFuncPtr).
- **4F06h**: BL=0 set logical width in pixels (VIRT_WIDTH), 1 get, 2 set in bytes, 3 get maximum.
- **4F07h**: BL=00h/80h set display start (X_OFFSET / Y_OFFSET; 80h waits for vertical retrace
  first - without H2 that is the standard VGA's retrace), BL=01h get.
- **4F08h**: BL=0 set DAC width (BH = 6 or 8 -> ENABLE bit 5, keeping the other ENABLE bits),
  BL=1 get.
- **4F09h**: BL=00h/80h set palette (RGBx, 4 bytes per entry, written to 3C8h/3C9h - the snoop
  delivers them to the SVGA palette), BL=01h get (from 3C7h/3C9h: 6-bit unless H3).
- **4F0Ah**: optional (M5): a protected-mode table with 4F05h/4F07h/4F09h stubs; return 014Fh
  until then.

All return AX = 004Fh on success, 014Fh on failure, 024Fh "not supported in this hardware
configuration", 034Fh "invalid in current mode".

### 2.9 Debug log (all milestones, LOG=1 builds only) - ~0.2 KB

On every INT 10h entry write `AX BX CX DX` to a 64-entry ring in the **EBDA** (only if the
system BIOS has one: 40:0E) or to port 0x8888 in simulation. Never send it to the board UART:
there each OUT can stall the CPU, which changes Windows' timing (KNOWN_ISSUES).
`tools/board_run.py`'s snapshot can then read the ring. Off in release builds.

### 2.10 Size budget

| Module | Bytes |
|---|---|
| header, init, int10 core, regs | 1,200 |
| text | 1,800 |
| modeset code | 1,000 |
| parameter table (29 x 64) + mode extras | 2,000 |
| graphics output | 1,200 |
| palette code + default palettes | 900 + 960 |
| font code + fonts + alternates | 800 + 9,728 + 400 |
| info / state + tables | 1,000 + 300 |
| VBE | 1,800 |
| debug log | 200 |
| **total** | **~23,300 of 32,767** (~9 KB spare) |

---

## 3. Milestones and acceptance tests

Each milestone is a complete ROM that can be swapped in through the flash. The parts that are
not implemented yet return "unsupported" cleanly; nothing hangs.

### 3.1 The harness (M0, before any BIOS code) - 1 session

**`sim/vgabios/`**, its own directory and `build/`, like the then existing `sim/pc_soc_ao/`. Its
Makefile repeats `sim/pc_soc/Makefile`'s source lists and reads `../pc_soc/tb_pc_soc.v` through
a local copy, `tb_vgabios.v`, which adds one thing: a write to port 0x888D captures a frame to
`build/frame_<value>.ppm` (0x888D passes the CPU I/O filter: 0x8888-0x888F do). The copy is
needed because `sim/pc_soc/build` is in use and the testbench writes `build/...` relative to the
working directory. Variables: `VGABIOS = lgpl | own | <file>` (`lgpl` gone since 1 Dec 2026), `CASES = <list>`,
`DEFINES` as on the board.

**`bios/vga/test/vgadump.S`** - one source, two wrappers:
- **ROM wrapper** (64 KB at 0xF0000, for simulation, no system BIOS):
  1. Stack, IVT (all vectors -> `iret`), BDA cleared, 40:10 = 0020h, 40:13 = 639 KB, 40:0E = EBDA
     at 9FC0h.
  2. Far call C000:0003.
  3. Run the cases. A few million cycles per case, so the whole list takes minutes, not the
     ~60M cycles of a Bochs POST.
- **Boot-sector wrapper** (a raw disk image, like `sim/disk_test`), for QEMU with SeaBIOS (and
  for the simulation with the Bochs BIOS, as a cross-check).

Per **case** (a table entry: INT 10h register values to call, then a drawing step):
1. Call INT 10h with the case's registers and print the returned AX BX CX DX ES:DI.
2. Draw a fixed pattern through the BIOS (text: 09h with all 256 characters x a few attributes,
   0Eh with wrap and scroll; graphics: 0Ch pixels, 09h text, colour bars).
3. **Dump** on the console (0x8888; in QEMU 0xE9), one line per group in hex:
   - misc (3CCh), seq 00h-04h, CRTC 00h-18h, GC 00h-08h, attribute 00h-14h (with the flip-flop
     reset each time and video re-enabled afterwards);
   - DAC 256x3 and the pel mask;
   - ASVGA 0-10;
   - BDA 40:49-40:66, 40:84-40:8A, 40:A8;
   - a CRC32 of each plane's 64 KB (read map select 0-3, GC 05h read mode 0, GC 06h saved and
     restored);
   - for 1Bh / 1130h / 4F00h / 4F01h, the returned buffer (and the bytes the returned pointers
     point at, by CRC).
4. Capture a frame (OUT 0x888D in simulation; in QEMU the harness script sees `SHOT n` on the
   debugcon and runs `screendump`).

**Cases** (grown per milestone): every mode 00h-13h with and without AL bit 7; 03h + 1111h /
1112h / 1114h; 1110h with a user font; 12h BL=30h + 03h (200 / 350 / 400 lines); 01h shapes;
05h pages; 06h/07h scroll; 0Eh in every mode; the 10xx functions; 1Ah, 1Bh, 1Ch round trip;
the VBE modes and 4F00h-4F09h.

**Comparison** (`tools/vgadump_cmp.py`, new):
- **Registers / BDA / plane CRCs: ours vs the LGPL BIOS** in simulation must be identical, except
  for an allowlist file (`bios/vga/test/allowed_diffs.txt`) where each line names a register
  and gives the reason - e.g. "ASVGA ENABLE written", "font differs -> plane 2 CRC".
- **Frames**: text modes are compared after the test loads the same font into both BIOSes
  (1110h with the font from our font file), so pixels must match exactly; graphics modes must
  match exactly. Where the LGPL BIOS is the odd one out, SeaVGABIOS in QEMU is the tie-breaker.
- **QEMU**: the boot-sector wrapper run with `-L <dir>` holding SeaBIOS's `bios.bin` and either
  our ROM or SeaVGABIOS as `vgabios.bin`. Checked: QEMU 10.2 `isapc -vga std` loads
  `vgaroms/vgabios.bin` from the `-L` directory (`info roms`: `vgabios.bin size=0x008000`).
  The register dumps of QEMU's VGA model are a second reference for the IBM values, and VBE is
  compared against SeaVGABIOS's VBE on QEMU's ASVGA.
- **INT 10h trace** (OWN_BIOS_PLAN.md step 1): the gdb breakpoint script on the ROM entry, made
  reliable, records real call sequences (DOS, Windows boot / VGA.DRV / DOS boxes / Restart,
  games). Each sequence is replayed as a case list and also run live in QEMU with our ROM.

### 3.2 M1 - DOS in text mode - 2 sessions

Content: 2.1, 2.2, mode 03h (2.3), 8x16 font load + 1104h/1114h + 1130h (2.6), 1Ah + 12h BL=10h
(2.7). Any other mode number sets 03h and returns (logged). Size ~11 KB.

Acceptance:
- Harness: mode 03h case identical to the LGPL dump except the allowlist; the text frame
  matches pixel for pixel after the common-font load; 0Eh scroll/wrap frames match.
- QEMU: MS-DOS 6.22 boot floppy (`build/win95/dos622_boot.img`) and the Windows image with
  `BootGUI=0` boot to the prompt; `dir`, `mode co80`, `cls`, `edit`.
- Board (after the user's go-ahead): DOS prompt from the F8 menu "Command prompt only", EDIT,
  FreeDOS. Windows is **not** expected to work yet.

### 3.3 M2 - Windows 95 and the common games - 2 sessions

Content: modes 12h and 13h, 0Ch/0Dh, graphics text, palette functions (2.5, M2 set), 8x8 font
(user-drawn or derived) for INT 43h in 13h. Size ~16 KB.

Acceptance:
- Harness: 12h / 13h dumps and frames identical.
- QEMU: Windows 95 boot with the splash (`w95run.py` screenshots), the desktop in 16 colours
  (VGA.DRV, Safe Mode) and with ARTYSVGA.DRV, MS-DOS Prompt in a window and full screen
  (Alt+Enter), VGATEST.COM, Restart and Shut Down.
- Board: the same, plus Wolf3D and Doom from DOS and from a DOS box. Specifically: **the
  splash-colour issue after a 256-colour Windows-only restart is gone** (the mode set clears
  the 8-bit DAC).

### 3.4 M3 - complete standard VGA - 2-3 sessions

Content: all other modes (00h/01h/02h, 04h-06h, 0Dh, 0Eh, 10h, 11h), 200/350/400-line text,
the complete 10xx, 11xx and 12xx sets, 1Bh, 1Ch, the complete parameter / save-pointer / DCC
tables, the 8x14 font and the alternates. Size ~21 KB.

Acceptance:
- Harness: every case identical (allowlist only).
- Prince of Persia with VGA, EGA and CGA selected; `mode con lines=43/50`; EDIT /H; MSD's video
  report; a 1Ch save/restore round trip.
- Windows: a DOS box in 50-line mode, switched to full screen and back.

### 3.5 M4 - VBE 2.0, LFB only - 1-2 sessions

Content: 2.8 without 4F05h / 4F0Ah. Size ~23 KB.

Acceptance:
- Harness: each VBE mode's ASVGA dump equals the values that ARTYSVGA.DRV writes for the same
  mode; frames show the test pattern at 640/800/1024 and 8/16 bpp.
- QEMU: the same against SeaVGABIOS's 4F00h/4F01h output (field by field, with the expected
  differences listed).
- Board: a VBE test program (a small `vbetest.com` of our own: list modes, set each, draw,
  4F07h scroll, 4F08h/4F09h), and a VESA program (e.g. Quake's 640x480 VESA mode, if
  available). Windows DOS-box switching with a VBE mode active (ARTYVDD traps), and the
  Windows desktop unaffected by a VBE mode set in a windowed DOS box.

### 3.6 M5 - with the optional hardware (H1-H3) - 1 session each, after the RTL items

4F05h + banked attributes in 4F01h (H1), 4F07h BL=80h on the real SVGA retrace (H2), 4F09h get
in 8-bit DAC mode (H3), and 4F0Ah.

### 3.7 M6 - polish (optional)

Mode 07h / 0Fh (if the VGA supports 3B4h / mono properly), 9-dot alternates tuned, the
INT 1Dh table, printing an "ARTY VGA BIOS" line in LOG builds.

---

## 4. Hardware additions for VBE (optional, each a Vivado build)

M1-M4 work with **none** of them.

| Item | What | Where | Cost | Enables |
|---|---|---|---|---|
| **H1** banked A0000 window | While ASVGA is enabled (and LFB not required), CPU accesses to A0000-AFFFF go to DDR3 0x08000000 + BANK x 64 KB instead of the VGA | `mem_map.v`'s region decode (where the 0xE0000000 window is): inputs `asvga_enabled`, `asvga_bank` from `asvga.v` (export BANK, today internal), select SDRAM instead of the VGA master for A0000-AFFFF, address = `{5'b00001, bank[4:0], addr[15:0]}`. `asvga.v`: an output port for `bank` | ~50 LUTs, no BRAM | 4F05h, VBE 1.2 banked programs, fast framebuffer clear in V86 |
| **H2** SVGA retrace in 3DAh | While ASVGA is enabled, the 3DAh read returns bit 3 = SVGA vertical sync and bit 0 = SVGA blank | `pc_soc.v`: synchronize `sv_vs` / `sv_blank_n` (clk_svga) into `clk`, and patch bits 0 and 3 of the VGA read data for dword 3D8h byte 2. The read still goes to the VGA, so the attribute flip-flop reset keeps working | ~10 LUTs | 4F07h BL=80h, tear-free page flipping in DOS VBE programs and in our driver |
| **H3** 8-bit DAC readback | A 256 x 24 shadow of the snooped palette in the `clk` domain, and a snoop of the 3C7h read index; a 3C9h read while `asvga_dac8` is set returns the shadow byte | `pc_soc.v` next to `dac_snoop` (it already produces `pal_we` / `pal_we_idx` / `pal_rgb`); read mux on the VGA I/O read data | ~100 LUTs as distributed RAM, no BRAM | exact 4F09h get and 1015h/1017h in 8-bit DAC mode (otherwise the BIOS returns the 6-bit value x 4) |
| (H4) clear engine | ASVGA clears the framebuffer when ENABLE is written without bit 7 | would need a write port from `asvga` into the MIG arbiter - not small | - | not recommended; H1 or unreal mode covers it |

BRAM is at 98.9 % and LUTs at about 90 % on the checkpoint builds (docs/CHECKPOINTS.md), so all
three must stay LUT-only and small. H2 is the cheapest and the most useful.

---

## 5. Effort summary

| Milestone | Sessions |
|---|---|
| M0 harness + font tools + reference dumps | 1-2 |
| M1 DOS text | 2 |
| M2 Windows + games | 2 |
| M3 full standard VGA | 2-3 |
| M4 VBE LFB | 1-2 |
| M5 (with H1-H3 RTL) | 2-3 incl. builds |
| **M0-M4** | **8-11** |

---

## 6. Open questions for the user

1. **Fonts**: start with Spleen 8x16 (BSD-2, modern look) and you draw 8x8 / 8x14? Or should you
   draw all three from the start for a consistent IBM-like look? Modern DOS (CC0) / font8x8 (PD)
   are legally usable but contain IBM-derived glyphs - acceptable to you, or not?
2. **9-dot alternates**: worth drawing (the IBM look of M, W, T etc. in 720-wide text), or skip
   them?
3. **Mode 07h / 0Fh (monochrome)**: drop entirely (return "unsupported"), or emulate on the colour
   monitor?
4. **BDA byte for the current VBE mode**: real BIOSes vary; is a byte in the inter-application area
   acceptable, or only the EBDA? (Only matters for 4F03h after a direct ASVGA program changed the
   mode.)
5. **VBE memory clear in V86 mode** without H1: slow but correct (INT 15h 87h moves), or skip the
   clear in V86?
6. **H1-H3**: which of them, and when - after M4, or not at all until a program needs them?
7. **Banner**: should the VGA BIOS print a line at POST (most do; the Bochs BIOS then in use printed its own
   right after)?
8. **Licence** for `bios/`: the repo has no top-level licence file; which one should the new
   sources carry?
9. **Windows VDD expectations** that the trace has not covered yet (1130h, 1Ah, 1Bh in message
   mode / the grabber): OK to treat M2's QEMU + board Windows tests as the acceptance, with
   the trace tool run alongside?

## 7. Decisions (18 Nov 2026)

1. **Fonts**: IBM-derived starting points are fine. `bios/vga/fonts/` now holds
   `vga8x16.txt` (Modern DOS 8x16, CC0), `vga8x8.txt` (font8x8, public domain; 45 CP437
   symbols it lacks are empty, to draw) and `vga8x14.txt` (cropped automatically from the 8x16:
   a starting point to redraw). The user refines them in `tools/font_editor.html` (open in a
   browser: character map, pixel grid, reference overlay, live text preview, saves the same
   text format). The Oldschool PC Font Pack is excluded: GPL / CC BY-SA would force share-alike.
   `tools/mkfont.py` builds / checks / imports / derives / previews.
2. **9-dot alternates**: skipped for now.
3. **Mono modes 07h / 0Fh**: included. BIOS work only - vga.v (then; ours kept it) already decoded 3B4h/3B5h/3BAh,
   the B0000h window (GC 06h memory map 2) and underline / blink: two mode tables (~130 bytes),
   the CRTC base switch (40:63), equipment bits; ~0.5 KB, half a session, plus testing the
   350-line timing on the board (never run there). Scheduled with M6 unless needed earlier.
4. **Current VBE mode**: the existing convention plus a hardware fallback ("1 + 3"): keep the
   VBE flags / mode in the BDA bytes at 40:B9h onward that the LGPL vgabios and SeaVGABIOS use
   (confirm SeaVGABIOS's exact layout from its source before coding), and when ASVGA is enabled
   but no longer matches the stored mode (our Windows driver programs ASVGA directly), 4F03h
   derives the mode number from the ASVGA XRES / YRES / BPP registers.
5. **Memory clear**: write zeros the way other BIOSes do - standard modes through the A0000h /
   B0000h / B8000h window (rep stosw), VBE modes bank by bank through the 64 KB window (needs
   H1), so it works the same in real and V86 mode. (Replaces the unreal-mode / INT 15h 87h
   clear of 2.x and Q5.)
6. **Hardware**: H1 (banked window) and H2 (SVGA retrace in 3DAh) wanted; H3 (8-bit DAC read
   back) not for now - palette reads stay 6-bit (4F09h get returns 6-bit values shifted up).
7. **Banner**: "Vayner Systems VGA BIOS v<version>".
8. **Licence**: Apache 2.0 for the project (LICENSE + NOTICE at the top level): attribution
   notices must be kept; closed-source and commercial use allowed.
9. **Acceptance**: real Windows tests on the board (QEMU + board), with the trace tool alongside.

## 8. Status: M0-M3 implemented (18 Nov 2026)

### 8.1 What exists

| Part | Where |
|---|---|
| The BIOS (standard VGA: every AH=00h-1Ch function, all modes 00h-07h, 0Dh-13h) | `bios/vga/*.S`, `bios/vga/inc/bda.inc`, `bios/vga/tables/` |
| Build | `make -C bios/vga` -> `build/rom/vga/vgabios.bin` (32 KB, checksummed by `tools/mkrom.py`); `LOG=1`: every call on port 0x8888 (simulation only) |
| Parameter table + default palettes | `bios/vga/tables/modes.S`, first generated by `tools/vgabios_tables.py` from the LGPL BIOS's register dump (`qemu_lgpl.txt`, register values only; removed 1 Dec 2026), now maintained by hand |
| Mode info, save-pointer / DCC / functionality tables | `bios/vga/tables/misc.S` |
| Test program (sim + QEMU) | `bios/vga/test/vgadump.S`, `cases.inc` (93 cases), `rom_wrap.S`, `boot.S`; `make -C bios/vga test` |
| Simulation harness | `sim/vgabios/` (own build dir): `make run VGABIOS=own\|<file>`, `make cmp` (`lgpl` until 1 Dec 2026) |
| QEMU tools | `tools/vgabios_qemu.py` (vgadump run), `tools/vgabios_boot.py` (boot a disk image copy with a chosen VGA ROM: screenshots, keys, montage, optional SB16 / extra FAT dir) |
| Comparison | `tools/vgadump_cmp.py REF NEW --frames --allow bios/vga/test/allowed_diffs.txt` |
| Reference logs | `bios/vga/test/ref/qemu_sea.txt` (SeaVGABIOS in QEMU; the LGPL logs, QEMU and simulation, removed 1 Dec 2026) |

Size: **18,976 of 32,767 bytes** (9,728 of them the three fonts), 13.8 KB free for VBE (M4).
The banner "Vayner Systems VGA BIOS v0.1" is printed at POST. Every source file carries the
one-line Apache 2.0 header.

Implementation notes that differ from the plan above:
- **One parameter table for text**: neither reference BIOS implements the 200- and 350-line
  text variants (12h/30h only sets the 40:89h flags); ours does the same - text modes are always
  400 lines (720/360 x 400). The IBM-layout table still has all 29 entries (the 200/350-line
  ones hold the 400-line values) because programs read it through 40:A8h.
- **Mono modes 07h / 0Fh** fell out naturally (B0000h / 3B4h for 7, planes 0+2 for 0Fh) and are
  in; the equipment word is left alone on a mode 7 set, as both references do.
- **13h**: in the 256-colour mode bit 7 of the colour is colour, not XOR (0Ch, 09h, 0Eh), as the
  IBM BIOS and the LGPL BIOS do.
- **Fonts**: graphics text uses INT 43h (and INT 1Fh for 80h-FFh in the CGA modes) like
  SeaVGABIOS; INT 43h is set per mode (8x8 for the 200-line modes, 8x14 for 0Fh/10h, 8x16 for
  text, 11h, 12h). No 9-dot alternates (1130h BH=5/7 return an empty list).
- **1110h recalculation** keeps CRTC 12h (vertical display end) as both references do; rows =
  400 / height, page length = rows x columns x 2, cursor (height-4, height-3) as the LGPL BIOS.
- **1C01h/1C02h** use our own buffer layout (header of three block offsets, hardware 67 bytes,
  BDA 49, DAC 770); 1C00h returns the IBM-style block count.
- **08h in graphics modes** reads the character by matching the cell against the font (INT 43h,
  INT 1Fh for 80h-FFh in the CGA modes), as SeaVGABIOS; the LGPL BIOS does not implement it.
- VBE (AH=4Fh): see 8.5.

### 8.2 Test results

- **QEMU, vgadump, all 93 cases**: against the LGPL BIOS **0 unexplained differences** (656
  allowed, listed in 8.3); frames identical wherever the same font is drawn.
- **Simulation (pc_soc in Verilator with the board's `vga.v` of the time, `sim/vgabios`)**: our BIOS and
  the LGPL BIOS each run the 85 cases of the M1 test build to PASS (about 33 min of one core
  each); compared with each other **0 unexplained differences** (1131 allowed: the QEMU list plus
  three simulation-only LGPL effects), and every captured frame of text drawn in the same font,
  and of every graphics mode, is pixel-identical. Our register state in the simulation equals
  our state in QEMU apart from platform defaults (ASVGA reset values, pel mask read-back, the
  equipment word the system BIOS leaves). (The run used the build before the 08h-in-graphics
  fix; those 8 cases were added afterwards and run in QEMU.)
- **MS-DOS (QEMU)**: the MS-DOS 6.22 boot floppy (setup screen) and Windows 95's DOS from the
  hard disk (`BootGUI=0`): prompt, `dir /w`, `mem`, `ver`, scrolling - identical to the LGPL BIOS
  (including the odd spaced "Importing file" line, which DOS draws itself); with ANSI.SYS,
  `mode con lines=50` gives the 80x50 screen (1112h).
- **Windows 95 (QEMU, `-icount shift=4`)**: `build/win95/board.img` (Standard VGA driver): the
  LOGO.SYS splash and the 16-colour VGA.DRV logon screen. Scratch copies of
  `build/win95/verify.img`:
  - with its installed driver: boot (splash), logon, desktop, Start menu, MS-DOS Prompt, Shut Down
    -> Restart, logon again - the same screens as with SeaVGABIOS (with that older driver the
    windowed DOS box loses the desktop with either BIOS: no mini-VDD in that image);
  - with today's ARTYSVGA.DRV + ARTYVDD.VXD copied in (static `device=artyvdd.vxd`): desktop,
    MS-DOS Prompt in a window (`dir`), Alt+Enter full screen (text), `exit` back to the desktop
    (driver log: "ASVGA off for VM", "screen switch away / back", "RepaintScreen"), Shut Down ->
    reboot -> logon again.
- **Prince of Persia (QEMU, SB16)**: title screen and the first level in VGA.
  **Wolf3D** shows only a black screen in QEMU - with SeaVGABIOS too, so a QEMU setup problem,
  not the BIOS; to be checked on the board.

### 8.3 Known differences from the reference (LGPL) BIOS

All were in `bios/vga/test/allowed_diffs.txt`; none of them is a register value of a mode. (The LGPL entries left
the file with the LGPL BIOS on 1 Dec 2026; it now lists the differences from a reference such as SeaVGABIOS.)
- **Ours by design**: different fonts (and so frames of text in the BIOS font, plane 2, font
  hashes); ROM addresses (INT 1Fh / 43h, 40:A8h, 1Bh static table, 1130h pointers); the POST
  banner; 1Bh misc flags filled in (LGPL: 0); 1C00h returns blocks (LGPL: 0374h bytes);
  0Bh keeps 40:66h; 12h/30h sets 40:89h bit 7 for 200 lines (IBM); 12h/36h blanks the screen
  (as SeaVGABIOS; LGPL ignores it); the read map select is left at 0 after 0Dh (LGPL: 3);
  08h works in graphics modes (LGPL: not implemented).
- **LGPL quirks (SeaVGABIOS agrees with ours)**: after mode 7 the LGPL BIOS programs the next
  colour mode's attribute (and in the simulation, CRTC) registers through the wrong status port;
  it draws graphics text with its built-in font, ignoring INT 43h; 0Dh in mode 6 reads the wrong
  bit; 1C02h restores CRTC 11h wrongly; both references restore misc = 63h for a saved mode 12h.
  In the simulation only: its 1C01h saves the DAC as all 3Fh, and in mode 13h the plane bytes
  outside the 64 KB chain-4 window keep the previous mode's (font-dependent) text.
- **Not implemented (as in both references)**: 200 / 350-line text modes, 9-dot alternates.

### 8.5 VBE 2.0: M4 and M5 (H1, H2) implemented (5 Dec 2026)

`bios/vga/vbe.S`, `bios/vga/tables/vbe.S`; version 0.2, 20,944 bytes. Functions 4F00h-4F09h; 4F0Ah fails
(AX=014Fh). Modes 101h / 103h / 105h (8 bpp) and 111h / 114h / 117h (5:6:5), LFB at E0000000h, VRAM size from
ASVGA register 10. 4F00h with "VBE2" puts the strings at +100h and the mode list at +22h of the caller's block.
The mode and the VBE flag are kept at 40:BAh / 40:B9h (as the LGPL BIOS and SeaVGABIOS); a standard mode set
clears the flag. 1Ch / 4F04h save and restore the ASVGA registers too (CX bit 3).

- **Mode set without bit 14**: ENABLE = 81h, the bank window (H1) on: 4F05h (BH=0 set / 1 get, window A only)
  and the far WinFuncPtr work; 4F01h reports window A (07h, 64 KB granularity and size, A000h).
- **With bit 14**: ENABLE = C1h, A0000h stays on the VGA; 4F05h fails (AX=034Fh).
- **Clear** (unless bit 15): bank by bank through the window at A000h, the same in real mode and V86 (decision 5);
  it needs H1 - on a bitstream without H1 (G5 and older) the framebuffer is not cleared.
- **4F07h / 4F09h BL=80h** wait for 3DAh bit 3, which is the SVGA's vertical retrace with H2.
- **4F09h get** in 8-bit DAC mode: the 8-bit values where the hardware has H3 (ASVGA register 28h bit 2, G7 on: a copy
  of the SVGA palette in pc_soc answers 3C9h reads while the 8-bit DAC is on), otherwise AX=024Fh (the VGA DAC keeps
  only 6 bits per write).
- **4F07h** display start: the scanout takes it in 16-byte steps (8 pixels at 16 bpp, 16 at 8 bpp); finer X offsets
  are stored and read back but shown rounded down.
- 4F06h rounds the logical width up to 16 bytes (the scanout's word).

Tests: `bios/vga/test/vbedump.S` (`make -C bios/vga vbetest`; `make -C sim/vgabios run TEST=vbedump`).
- QEMU (isa-vga) against SeaVGABIOS: every frame pixel-identical, the window writes read back identically through
  the LFB; differences by design: version 0200h, six modes, ENABLE bit 7, 40:49h = 13h, 4F06h rounding, 4F09h
  get in 8-bit mode, 4F0Bh leaves AX unchanged.
- Simulation (pc_soc with H1 / H2): PASS; ASVGA programmed as expected for every mode against 2 MB, the clear
  checks 0 in every mode, the window test identical to QEMU, the 16 bpp frames identical to QEMU, the 8 bpp frames
  within 3 (the 6-bit DAC's expansion). Frame 7 (4F07h BL=80h to (8, 0)) first
  showed the old start for a frame: the scanout took the start in the 8 lines *before* the sync, so a start written
  in the retrace showed a frame late (a page flip would draw into the visible page). Fixed (G7): the window is now
  the 8 lines after the sync, and 3DAh bit 3 is the mode's nominal sync (not moved by the display position). With
  that the frame matches QEMU but for the 16-byte start granularity (two 8-pixel columns); H3 read-back returns
  the values written.
- vgadump (93 cases, QEMU) against v0.1: only ROM addresses differ.
- Board (docs/VBE_TESTING.md, VBETEST.COM): 0 failures on G6 with v0.2 (8-bit palette get 024Fh, no H3), and on
  G9 / G10 with v0.2 + the register 28h check (flashed 6 Dec 2026): window and linear pictures read back in every
  mode, retrace 59-60/s, page flips at 60/s, 8-bit palette read back exactly (H3).

### 8.4 Board step (not done - for the coordinator, after the user's go-ahead)

    make -C bios/vga                                  # build/rom/vga/vgabios.bin
    VGABIOS_IMG=build/rom/vga/vgabios.bin vivado -mode batch -nojournal -nolog \
        -source hw/scripts/flash_bios.tcl -tclargs build/pc/arty_pc.bit

`flash_bios.tcl` checks both sizes and writes the 96 KB image at 12 MB; no bitstream build. (On 18 Nov it kept
the Bochs BIOS as the default `BIOS_IMG` and the LGPL BIOS without `VGABIOS_IMG`; since 1 Dec 2026 both
default to our images.) Things to look at on the board (never tested there): the banner and DOS prompt;
mode 7 (720x400 through the 3B4h CRTC) and 0Fh (640x350, never shown by the board yet); the Windows splash after a 256-colour
Windows-only restart (the 8-bit DAC is now switched off by every mode set); DOS games (Wolf3D,
Doom, Prince of Persia with VGA / EGA / CGA settings); Restart.
