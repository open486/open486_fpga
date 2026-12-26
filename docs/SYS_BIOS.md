# Our system BIOS (bios/sys)

"Vayner Systems BIOS v0.2" (`VERSION` in bios/sys/Makefile; v0.1 until 11 Dec 2026): the 64 KB system BIOS at F0000h,
which replaced the Bochs legacy BIOS (the only system BIOS since 1 Dec 2026; Part 2 of docs/OWN_BIOS_PLAN.md; the VGA
BIOS is docs/VGA_BIOS_IMPL.md). GNU as, one assembly unit, built with `make -C bios/sys` ->
`build/rom/sys/sysbios.bin`.

## Status (19 Nov 2026)

| Milestone | State |
|---|---|
| S0 harness | `sim/sysbios/` (own build dir), `bios/sys/test/disktest.S` + `mkdisk.py`, QEMU runs through `tools/vgabios_boot.py --sysbios own` |
| S1 POST, INT 13h, INT 19h | done: DOS (Windows 95's MS-DOS 7 from the hard disk) and FreeDOS 1.3 boot in QEMU; the INT 13h test passes in QEMU and in the simulation |
| S2 INT 15h/16h/1Ah/... , Windows 95 | done in QEMU: Windows 95 OSR2 to the desktop, MS-DOS Prompt window and full screen, Restart, with our system BIOS + our VGA BIOS |
| S3 board | prepared, not done (see "Board step") |

Size: about 17.3 KB of code and tables below E000h (39 KB free; 8 KB of it the mode 12h logo), the fixed-address area at
E000h-FFFFh.

## Layout

| File | What |
|---|---|
| `sysbios.S` | top file (includes everything), `sysbios.ld` (code + tables < E000h, fixed area E000h-FFFFh, 64 KB) |
| `inc/config.inc` | build configuration (EBDA segment, memory cap); the warm-boot behaviour is documented here |
| `inc/sys.inc` | BDA / EBDA layout, ports, the INT frame (`INT_ENTER` / `INT_LEAVE`: DS, ES, PUSHAD, FS; 32-bit registers preserved) |
| `post.S` | reset path, POST, option ROMs, messages |
| `kbc.S`, `keyboard.S`, `keytab.S` | 8042, INT 09h (scan code set 1 via the 8042 translation, E0/E1, Pause, Ctrl+Break, SysReq, Alt+keypad), INT 16h |
| `disk.S` | IDE (PIO, polled, LBA28 / CHS), INT 13h (drive 80h, EDD 41h-48h), INT 40h, INT 76h |
| `floppy.S` | drive A: from images: INT 13h drive 00h, POST, its boot sector ([FLOPPY.md](FLOPPY.md)) |
| `cd.S`, `cdboot.S` | the CD-ROM drive's discs at POST; CD boot (El Torito), INT 13h for the CD's drive, 4Bh |
| `boot.S` | INT 19h (the boot order: hard disk / CD-ROM / floppy), INT 18h, the F11 boot menu |
| `int15.S` | INT 15h (A20, 4Fh, 83h/86h, 87h, 88h, C0h/C1h, C2h mouse, E801h, E820h, 80h-82h/85h/90h/91h) and INT 74h |
| `time.S` | INT 08h, INT 1Ah, INT 70h |
| `misc.S` | INT 02h, 05h, 11h, 12h, 14h/17h stubs, 71h, 75h, unused IRQs |
| `settings.S` | the CMOS settings block; restores it and the clock from the settings flash at power-up |
| `nv.S` | records in the settings flash (`hw/rtl/port/flash_nv.v`) |
| `pos.S` | display position: POST loads it into the hardware; Setup's screen to change it live |
| `logo.S`, `logo_data.S` | the POST logo (`tools/mklogo.py`) |
| `setup.S` | BIOS Setup (DEL during the 5 s POST hold), see "Setup" |
| `qemu.S` | QEMU only: loads the VGA BIOS from fw_cfg (QEMU does not map it at C0000h) |
| `fixed.S` | IBM entry points and tables at their fixed addresses, reset vector, date, model byte FCh |
| `test/disktest.S`, `test/mkdisk.py` | test disk: INT 13h (AH 02/03/08/41/42/48, CHS across tracks / heads, odd buffers, 1..200 sectors), INT 15h (E820, 88h, E801h, C0h, 87h, 86h, C2h), INT 16h, INT 1Ah |

## Hardware facts used (checked in the repo)

- Reset: CS base F0000h at reset on the board (`mem_map.v` also aliases the BIOS at FFFF0000h since 1 Dec 2026);
  QEMU uses FFFF0000h - both reach F000:E05B through the far jump at FFF0h. The CPU starts with the caches
  on; POST clears CR0.CD/NW anyway (docs/CPU_DIFFERENCES.md R1).
- The ROM area is RAM loaded by `boot_loader.v` at every reset; the BIOS never writes it.
- CMOS: `tools/mkbootcfg.py` writes all 128 bytes through `boot_config` at power-up / bitstream load
  only (`cfg_warm`; resets keep the CMOS and the running clock):
  memory (30h/31h, 34h/35h), the disk geometry, date,
  translation byte. The BIOS reads memory from it (capped at 128 MB: the DDR3 above is the
  framebuffer at E0000000h and is never reported).
- IDE: `ide_sd.v` (docs/IDE_SD.md), one master drive on 1F0h-1F7h / 3F6h, IRQ 14, PIO (16-bit words), LBA
  supported (IDENTIFY word 49 bit 9), IDENTIFY words from `boot_config`; the slave reads as
  absent. Commands used: ECh, 91h, 20h, 30h.
- 8042: `kbc8042.v` (self test AAh -> 55h, translation, D4h to the mouse, FEh reset ->
  `sys_reset_req`), with `ps2_device.v` on byte links answering keyboard and mouse commands.
- The CPU's I/O filter drops unknown ports: 8888h (console), 888Ch (simulation exit, settings flash at 888Eh) and
  8890h / 8894h (the disk size port, docs/IDE_SD.md) pass;
  fw_cfg 510h/511h do not (so the QEMU path is inert on the board).

## POST

PIC (08h / 70h; IRQ 0, 1, 2, 13, 14 unmasked), PIT (18.2 Hz; counter 2 for the speaker), both DMA
controllers + page registers, RTC (register A 26h, B 02h), every IVT entry (no zero vectors:
unused ones point at an IRET, unused IRQs at EOI handlers), BDA and a 1 KB EBDA at 9FC00h,
memory from CMOS, x87 probe (FNINIT / FNSTSW / FNSTCW -> equipment bit 1), 8042 self test,
keyboard reset, mouse probe (equipment bit 2), VGA BIOS at C0000h (55 AA + checksum), then the
logo, banner and messages, option ROMs C8000h-DFFFFh in 2 KB steps, IDE (IDENTIFY, the size from the
card - "Hard disk size" below, INITIALIZE DEVICE PARAMETERS, BIOS geometry: as IDENTIFY up to 1024 cylinders,
else LBA-assisted with 63 sectors and the heads of an existing partition table, or 16/32/64/128/255 heads, as
SeaBIOS's "lba" translation), INT 19h. POST codes on
port 80h (01h-0Ah), messages also on the console port 8888h.

**Warm boot** (decided by the user): 1234h at 40:72h + a jump to the reset entry (Ctrl+Alt+Del,
Windows' Restart) clears the flag and requests a full hardware reset - 8042 FEh, then port 92h
bit 0; on the board that is `sys_reset_req` (ROM image and every device reset, like the
reset button; CMOS and clock kept). Only if no reset happens does POST continue in place. The CMOS shutdown codes 05h
and 0Ah (286-style returns from protected mode) are honoured; on the board they cannot work,
since the BIOS image and all devices start over (no known user of them on this machine).

## Hard disk size

Since 10 Dec 2026 the disk is not always the bitstream's size (`tools/mkbootcfg.py --hd`, 4 GB on the board): with
Setup's **Hard disk size: Auto** (the default) POST sizes it from the SD card (`disk.S` `hd_size`, before the BIOS
geometry is chosen):

1. The card's size from its CSD (`sd_host` reads it at init; ide_sd's port 8894h, docs/IDE_SD.md), after sector 0 was
   read (which also waits for the card). Unknown (no CSD, bad CRC, a bitstream without the port, sector 0 unreadable):
   the bitstream's size, as before.
2. Sector 0's partition table (55 AA): an entry of type 0Bh / 0Ch (or hidden 1Bh / 1Ch) whose boot sector has the
   volume label `CDROMS` (or, failing that, the root directory's first sector has a volume label entry `CDROMS`)
   (docs/CDROM.md) counts like any other partition (since 11 Dec 2026; before, the disk ended where CDROMS
   started). With partitions: the disk ends at the **last partition's end, rounded up to a whole cylinder** - free
   space after it stays outside the disk. No partitions at all (a blank card): **the whole card**, so FDISK can use
   it. CDROMS is inside the disk because Windows 2000 / XP reject a partition table with an entry past the disk's end
   (C: shows as `[Unknown]` in their Setup) and drop such an entry when they rewrite the table; hidden (type 1Ch),
   DOS and Windows give it no drive letter. `tools/sdcard.py` ends it where the BIOS's disk and NT's whole cylinders
   agree.
3. Never past the card, at most **32 GiB** (67,108,864 sectors, Windows 95's limit), always whole cylinders of the
   IDENTIFY template (16 heads x 63 sectors = 1008): at most 66,576 cylinders = 67,108,608 sectors.
4. A new size goes to ide_sd through the port (cylinders, total, the 128 IDENTIFY dwords: words 1 and 54 =
   min(cylinders, 16383), 57-58, 60-61 and 100-101 = total, the rest the bitstream's - what mkbootcfg.py builds for
   that size), then IDENTIFY is read again and everything after (translation, INT 41h table, INT 13h 08h / 15h / 48h,
   Windows' ESDI_506) follows. CMOS 1Bh-1Ch / 21h-22h (cylinders, at most 65535), 39h (translation) and the checksum
   2Eh-2Fh are updated to match (nothing reads them).
5. **Translation**: an existing install keeps its CHS geometry. When there are partitions, the heads come from their end
   CHS (end sector 63, end head + 1) if that gives at most 1024 cylinders; otherwise the 16/32/64/128/255 ladder. A
   "4 GB" card is often a little smaller than 1024 x 128 x 63 sectors: the ladder would pick 128 heads there and
   every CHS value of a 255-head install would point elsewhere.
6. The port is locked before INT 19h (`hd_lock`, next to `nv_lock`). The POST summary says where the size came from:
   `(card)`, `(partitions)`, `(with CDROMS)` or `(bitstream size)`.

**Hard disk size: Bitstream** (CMOS 43h bit 0) keeps the bitstream's fixed size and the plain ladder: the behaviour
before 10 Dec 2026 (the CMOS disk bytes are written for that size, as they are whenever the bitstream's size stays:
an earlier POST since the power-up may have changed them; Setup's switch is followed by a restart that keeps CMOS).

The Win98 card made with 8322/16/63 (IDENTIFY; 522/255/63 for the BIOS): its FAT32 partition ends at the end of BIOS
cylinder 521 (8,385,930 sectors), so the disk becomes 8,320 cylinders (8,386,560 sectors, 2,016 fewer than the
bitstream's - beyond the partition, unused) and the BIOS geometry stays 522/255/63 (heads from the partition table).


The POST screen is in **mode 12h** (640x480, 16 colours; 23 Nov 2026 - until then the logo was
8 x 3 text cells of redefined characters, coarse, with one ink colour per cell).
`tools/mklogo.py --mode12h` renders the logo's SVG (`vayner_systems_logo.svg`, not in the repo) with headless
Chrome (red parts red, dark parts blue on black, so each channel is one part's anti-aliased
coverage; 8x supersampled), and lays out the symbol (96 px high) and, to its right, the "VAYNER /
SYSTEMS" wordmark (VAYNER 36 px high) as one 320 x 96 bitmap at (0, 16). Colours: the dark grey
is drawn white on black, the red is the logo's #AB192D; 16-colour palette = 0 black, 1-6 white at
1/7..6/7, 7 light grey (text), 8-13 red at 1/7..6/7, 14 red, 15 white. Stored as the four bit
planes, PackBits-compressed one after the other (about 8 KB of the 15 KB raw), with the DAC table
(`logo_data.S`). `logo.S` sets mode 12h (if the VGA BIOS cannot - AH=0Fh does not report 12h - the
banner goes to a plain mode 03h screen), the attribute registers to 0-15 (AX=1002h) and DAC 0-15
(AX=1012h), and writes each plane through the sequencer map mask (write mode 0). The banner goes
beside the symbol under the wordmark (row 6, column 17), the POST messages from row 8 down (INT 10h
teletype, which our VGA BIOS does in mode 12h); POST draws the screen after every option ROM (the
VGA BIOS included) has run and the disk is set up. Then the screen is **held for 5 s** (91 ticks;
0.5 s with quick boot) with "DEL: Setup   F11: boot menu" (Setup is a text screen: it sets mode 03h
itself). (First board run, 19 Nov: the logo was drawn before the option-ROM scan and gone within the
40 ms POST - fixed by this order and the hold.)

**The logo stays until the OS draws**: INT 19h prints "Booting from hard disk..." and hooks INT 10h
once (`logo_defer`); the OS's first video call takes the hook out and, unless it is a mode set
(AH=0, which replaces the screen anyway), sets mode 03h first - so DOS / Windows find the standard
80x25 text mode (font, palette, cursor top left) on a clean screen, as after a text-mode POST
(the old text logo left the POST messages on screen; the graphics screen cannot be kept for a
text-mode OS). A boot loader that writes to B8000h directly without ever calling INT 10h would
write to an invisible buffer while the logo stays up (DOS, Windows 95, FreeDOS all use INT 10h).
Checked in QEMU (23 Nov): POST screen, Setup (DEL) and back (Esc), Windows 95 boot (the first call
is IO.SYS's mode set for its logo), and a test boot sector whose first INT 10h (AH=0Fh) returns 03h
with the cursor at 0,0.
Regenerate: `python3 tools/mklogo.py <svg> -o bios/sys/logo_data.S --mode12h --png preview.png`
(`--height` / `--word`: symbol / wordmark size).

## CD-ROM drive

`cd.S` (since 10 Dec 2026; the drive: docs/IDE_SD.md "CD-ROM drive", the design: docs/CDROM.md). At POST, after the
hard disk (`cd_init`):
1. Port 8898h gives `CD_DISCS` (32 / 64 / 128; all ones: no drive, nothing done). Setup's CD-ROM row off (CMOS 43h
   bit 1): the drive stays off. Else it is turned on with no disc.
2. The CDROMS partition: the MBR's FAT32 entry (0Bh / 0Ch, or hidden 1Bh / 1Ch) whose boot sector has the label
   CDROMS (or whose root directory's first sector has the volume label entry CDROMS: Windows' FAT32 format may leave
   "NO NAME" in the BPB) and a usable BPB
   (512-byte sectors, 1-128 sectors per cluster, 1-2 FATs). The disk's end (mgmt 5) is moved to the card's end
   for the reads and back after.
3. The root directory (its cluster chain): every `*.ISO` entry of at least 2048 bytes (not a directory, label or
   deleted entry), named by its long name (checksum right, ".iso" off, characters above FFh as '?', 64 bytes - a longer one is cut
   and flagged, since 11 Dec 2026, task #62; 32 before) or else
   the 8.3 base (lower case if the entry says so), insertion-sorted by name with case ignored; the first `CD_DISCS`
   kept, the rest counted.
4. The FAT walk: all images at once. The FAT is read in 64-sector chunks (8192 entries), always the chunk holding
   the smallest cluster any image still waits for; every image whose next cluster is in it follows its chain while
   it stays there. Images stored in order cost one pass over the FAT; a chain that jumps back reads its chunk again.
   Runs of consecutive clusters become extents (up to 8192 found in all).
5. Into the drive: the extents in name order (a disc whose extents do not fit in what is left - 32 x `CD_DISCS` in
   all - or that has more than 4095, or whose chain is bad, is marked too fragmented and gets none), then the whole
   disc table (32 dwords per disc: the 64-byte name, `{ flags, extents, first }` - flag 1: the name was cut -, size in
   2048-byte sectors, lead-out MSF; empty slots zero).
6. The disc Setup chose is loaded if the card has it: CMOS 46h bit 0, the CRC-16 (CCITT, FFFFh) of its name's first
   32 bytes in 47h-48h and its size in 49h-4Ch must match a loadable disc (the first such disc by name). The rule is
   the one BIOS builds with 32-character names used, so their saved choice still loads after the upgrade; two names
   alike in their first 32 characters are told apart by size only.
7. The POST line: `CD-ROM: 12 discs, Quake loaded` (the name cut to what fits in 79 columns with " loaded", then
   "...") / `..., no disc` / `32 of 40 discs` / `, 1 too fragmented` /
   `off` / `no CDROMS partition`; clusters under 16 KB add "(small clusters: slow start; reformat with
   tools/sdcard.py)".
8. Before INT 19h the port is locked (`cd_lock`, with `hd_lock`). A POST that finds it locked (a restart that did not
   reset the drive) takes the drive's state as it is.
Memory at POST: 1000h-1FFFh a directory cluster, 2000h the disc list (128 bytes each) and a long name, 3000h a FAT
chunk, 4000h the extents found (8 bytes each). EBDA B8h-E5h: state, counts, the walk's variables (sys.inc).

Setup's **CD-ROM** row: Off / No disc / the discs by name (read from the drive's table; 45 columns, "..." when cut),
+ / - through them. The F11 menu's CD-ROM line likewise (56 columns). F10
keeps it: Off is CMOS 43h bit 1 (in the type 1 flash record with 43h); a new disc (or none) writes CMOS 46h-4Ch and a
type 3 flash record.

**The disc menu** (Ctrl+Alt+Scroll Lock, hardware: docs/IDE_SD.md "The disc menu") can change the disc at any time.
After `cd_put` the BIOS sets the drive's control bit 3 (the tables are complete: the menu lists the discs). Before the
boot, a change is taken as a choice (`cd_poll_save`): E_CD_CUR follows the drive, and CMOS 46h-4Ch and a type 3 flash
record remember it. It runs in the POST hold's loop, in the F11 menu's loop (its lines are drawn again: the CD-ROM
line names the new disc, padded to the box's edge), at Setup's F10 (before Setup's own CD-ROM row, which wins if it
was changed) and once more before the locks. After the boot the port is locked and the BIOS is gone, so the settings
flash is written by the hardware: just before `nv_lock`, `nv_arm` scans the flash and gives `flash_nv` the next free
slot of the newest record's block and the next sequence number; `flash_nv` then writes each of the menu's choices
there as a type 3 record with byte 12 = 1. A power-up (no CMOS block) takes the newest type 3 record as always; a warm
POST (a restart: CMOS valid) takes the newest type 3 record over CMOS 46h-4Ch when byte 12 = 1 (`nv_cd_adopt`,
after `clock_save`'s scan) - a later Setup F10 writes a newer record with byte 12 = 0.

## Boot order, F11, CD boot

`boot.S`, `cdboot.S` (since 10 Dec 2026, step 2 of the CD-ROM design).
- **Boot order**: Setup's "Boot order" row, `Hard disk, CD-ROM` (default) / `CD-ROM, Hard disk`: CMOS 43h bit 2 (kept in
  the type 1 flash record with 43h; older BIOS builds ignore the bit). Bits 4-2 since 26 Dec 2026: with the
  floppy drive ([FLOPPY.md](FLOPPY.md)) all six orders of the three; 0 and 1 are these two, the floppy last.
- **F11** at the POST hold ("DEL: Setup   F11: boot menu"; the hold reads keys with INT 16h 10h / 11h, which report F11):
  a text screen with the two devices in the boot order, the CD-ROM with its disc's name; a device that cannot boot (no
  hard disk, "no disc", the drive off or absent) is grey and cannot be selected. Enter: E_BOOT1 (EBDA F9h) = that
  device, which INT 19h tries first, once; then the others in the boot order. Esc: the boot order.
- **INT 19h**: ends any emulation of an earlier CD boot, then tries the devices. Hard disk: sector 0 to 0:7C00h, 3 tries,
  55h AAh. A device that does not boot prints `Not booting from the hard disk: no boot sector` / `none`, `Not booting
  from the CD-ROM: no disc` / `not a bootable disc` / `no usable boot image` / `read error`; none left: INT 18h, "No
  bootable device - press a key to retry".
- **CD boot**: the disc loaded (E_CD_CUR); its sector 17 must be the boot record volume descriptor (0, "CD001", 1, "EL
  TORITO SPECIFICATION"); its catalog's validation entry (header 1, key 55h AAh, the 16 words summing to 0; the platform
  is not checked) and initial / default entry (88h bootable; media 0-4; load segment, 0 = 07C0h; sector count, 0 = 1;
  the image's sector). Section entries after it are not used. The image (count x 512 bytes) goes to load segment:0,
  then a far jump there with DL = the drive: E0h (no emulation), 00h (floppy 1.2 / 1.44 / 2.88 MB: 80 cylinders, 2
  heads, 15 / 18 / 36 sectors), 80h (hard disk: the geometry from the image's first partition's end CHS; the real
  disk becomes 81h, B_HDCOUNT + 1). Floppy: the equipment word gets one floppy, INT 1Eh points at the size's table.
- The disc is read by the BIOS's own ATAPI code (`cd_rdb`): PACKET (A0h) with READ(10) on the primary channel's slave,
  byte count limit F800h, polled; the 2048-byte sectors holding the 512-byte blocks asked for, the others dropped; a
  failed command (UNIT ATTENTION after a load, not ready) is tried 4 times.
- **INT 13h** for the CD's drive (DL = E_EL_DRV, also through INT 40h): 00h, 01h, 02h (CHS of the emulated geometry,
  from the image), 03h / 05h / 43h write protected (03h), 04h, 08h (a floppy: type 2 / 4 / 6, one drive, ES:DI the
  table; a disk: B_HDCOUNT drives), 0Ch-11h, 14h, 16h-18h, 15h (floppy without change line; disk: sectors); no
  emulation: 41h (packet access), 42h / 44h (2048-byte sectors, up to the disc's end), 48h (removable, 2048 bytes per
  sector, the disc's size, no CHS); 47h. Under hard disk emulation 81h is the real disk.
- **INT 13h 4Bh** (any drive; after a CD boot only): AL = 01h the specification packet (13h bytes: media, drive,
  controller 0, the image's sector, device 1 = the slave, load segment, count, CHS as 08h gives them); AL = 00h the same
  and the emulation ends (drives as before; under no emulation E0h stays).
- EBDA E6h-F9h: the CD boot's state (sys.inc). Memory at boot: 9000:0000 the boot record and the catalog.

## Setup

80x25 text (mode 03h, CP437 boxes, everything from column 4 to 75): a "Settings" box - **date and time in one row**
(Left / Right through year, month, day, hour, minute), NumLock at boot, quick boot, display position, hard disk size
(Auto / Bitstream: "Hard disk size" above), CD-ROM (Off / No disc / a disc: "CD-ROM drive" above), boot order (rows
1-9) - a "This computer" box (processor, memory, disk, mouse, BIOS, where settings are kept; rows 10-17), a help box
for the selected row (rows 18-23: up to 4 lines of 66 columns, '\n' breaks the line, a longer line wraps at the box's
edge; messages such as an impossible value show there too) and the key line (the ways out: F10 / Esc; no Save / Exit
rows since v0.2). Values change with + / - / PgUp / PgDn or by typing digits (a full field moves on; two
digits are enough for a year; impossible values are refused with a message). Days follow the month's length and leap
years. Enter / Space / Left / Right switch On / Off. F10 saves and restarts, Esc leaves; as before. The clock runs
on the screen until it is changed, and only a changed clock is written to the RTC (seconds 0).

## Display position

For VGA-to-HDMI / capture adapters that sample the picture off-centre (a monitor centres the standard position;
1 Dec 2026, the board's adapter has no controls). One offset per group of video modes - 720x400 text, the 400-line
VGA graphics modes (640x400, 320x200), 640x480 (VGA and Windows), 800x600, 1024x768 - H pixels right and V lines
down, in ASVGA registers 20h-24h (`{ V, H }`, signed; `hw/rtl/port/asvga.v`). The hardware picks the group from the
mode: `vga_render` moves the picture against its syncs (H: the pixel delay line, 64 taps; V: the output vertical
sync, from the CRTC's line counter; the status bit software reads keeps the CRTC's own), `svga_scanout` moves its
syncs. Line and frame lengths stay the same. Limits: H -15..+15; V -15 up, down at most 12 / 12 / 10 / 1 / 3 lines
(the front porches: further would put the sync into the picture). 0 everywhere is the standard VGA / VESA timing.
Test: `sim/svga_pos` (sync shifts by H / V, line length unchanged).

Setup: the "Display position" row (Enter) lists the groups with their values; Enter shows that mode with a frame
at its outermost pixels and a centre cross (text: blocks; 13h / 12h: lines and the values; 800x600 / 1024x768:
ASVGA 8 bpp drawn with INT 15h AH=87h, no text), the arrow keys move the picture at once, 0 re-centres, Enter /
Esc goes back. F10 keeps the changes, Esc out of Setup restores what was there.

Kept in E_POS (EBDA A8h, 10 bytes), CMOS 50h-5Bh (50h 'P', 51h-5Ah H / V per group, 5Bh the 8-bit sum of
50h-5Ah: through resets) and settings flash records of type 2 (through power-off); POST (`pos_init`, after the
settings) takes the CMOS block, else the newest flash record (and writes it to CMOS), else 0.

## Settings block

CMOS 40h-4Fh, copied to the EBDA at POST (`settings.S`): 40h signature 56h ('V'), 41h version 1, 42h flags (bit 0:
NumLock on at boot, bit 1: quick boot - 0.5 s instead of the 5 s logo hold; default 0), 43h bit 0: hard disk size
Bitstream (0 = Auto, the default; kept in the type 1 flash record), bit 1: the CD-ROM drive off, bits 4-2: the boot order, 44h-45h the
floppy disk's name's CRC-16, 4Dh bit 0 a floppy disk chosen (a type 4 flash record), 46h bit 0 a CD disc chosen, 47h-48h its name's CRC-16,
49h-4Ch its size (a type 3 flash record), 4Eh/4Fh checksum (16-bit sum of 40h-4Dh, high byte first). Written by
Setup. Resets and restarts keep it (and the clock); a power-off or bitstream load does not. A valid block wins; without
one the newest flash record supplies the block **and the date and time it was saved with**; without that: defaults.

There is no battery: after a power-off the clock continues from the newest record's time (stale, but never the
bitstream's build date once something was saved). Every F10 records the current time, also when only a switch changed,
and so does every **warm POST** (a restart, Ctrl+Alt+Del, the reset button - the clock kept running, and DOS / Windows
may have set it) when the clock's minute differs from the newest record's (`clock_save`, since 5 Dec 2026: "Clock saved
to flash" on the console). Without any record the defaults are written to CMOS too, so a restart is seen as warm.
Test: `bios/sys/test/clocktest.S` (sim/sysbios with `+board_reset`, then `+nv_in` = that run's flash).

## Settings flash

`hw/rtl/port/flash_nv.v`, one 16-bit port **888Eh** (word accesses only; the CPU's I/O filter passes 8888h-888Fh, and
no ISA / Windows probe goes there). Read: `5h | unlocked | error | open | busy | last byte`; write: `Ah | command |
data`: 1 key (56 4E A9 B1 in a row), 2 / 3 address low / high (+ block in bit 4), 4 read, 5 program, 6 erase block, 7
transfer a byte, 8 close, 9 lock until reset, B shift in a byte of the disc record's slot (slot, block, sequence
number high, low), C arm it (since 10 Dec 2026, the CD-ROM disc menu). A bitstream without it reads FFFFh: the BIOS
then writes nothing there and Setup says "CMOS (lost when the power goes off)".

What the hardware guarantees, whatever software writes to the port:
- Opcodes are constants in the sequencer: 03, 05, 06, 02, D8, 30, 04. No register write (quad enable!), no bulk erase.
- The address sent is always `{ F9h or FDh, 0h, 12 bits }`. A page program cannot leave its page. D8 erases the 64 KB
  block (S25FL128S "0" type, 64 KB + thirty-two 4 KB sectors) or the 256 KB one (type "1": F80000h-FBFFFFh /
  FC0000h-FFFFFFh). **F80000h-FFFFFFh is reserved**; the bitstream (0 - about 3 MB) and the BIOS (C00000h + 96 KB) are
  out of reach. Neither block is in the first or last 128 KB (the 4 KB parameter sectors, where D8 takes 2-10 s).
- Program and erase need the key and lock again; POST sends "lock until reset" before INT 19h, so no OS can get in.
- The one write after the lock: the disc menu's type 3 record (`hw_req` from `cd_menu.v`, the user's Enter), only if
  the BIOS armed a slot before the lock, only into slots from that one up to 253 of that block's first 4 KB (page
  programs of 16 bytes, no erase), with the CRC computed in hardware. Software cannot reach it after the lock.
- While the flash is busy after a reset (reset pressed during a save) the boot loader waits. A failed operation (the
  S25FL-S stays busy with P_ERR / E_ERR) is cleared with CLSR + WRDI.

Records (`nv.S`): 16 bytes (aligned: one ECC unit), 256 per block: 'VS', type, ..., sequence number (16 bits, one
count for all types), ..., CRC-16. Type 1 (settings): flags, year, century, month, day, hour, minute (BCD), CMOS 43h.
Type 2 (display position, since 1 Dec 2026; older BIOS builds skip it): the ten values + 16, 5 bits each, in
bytes 6-12. Type 3 (the CD-ROM disc, since 10 Dec 2026; older builds skip it): CMOS 46h in byte 3, 47h-4Ch in 6-11,
byte 12 = 1 when the disc menu's hardware wrote it. Type 4 (the floppy disk, since 26 Dec 2026; older builds skip it): CMOS 4Dh
in byte 3, 44h-45h in 6-7, byte 12 as type 3.
The newest valid record of each type counts. A save appends and reads back (three tries); a full block
is left alone and the *other* one is erased, takes the other types' newest records first, then the new one - so a
power cut at any point leaves the previous record (an erase-then-cut can lose the other type's copy). One erase per 256 saves (100,000 cycles). POST reads both blocks
(about 15 ms) only when the CMOS block is invalid.

Not protected: pressing PROG during an erase (130 ms, once in 256 saves) makes the FPGA read a busy flash - press PROG
again. Vivado's flash scripts erase only the sectors of their file, so the records survive them.

## Testing

- QEMU (`-M isapc -cpu 486 -m 128`, our ROMs given as `bios.bin` / `vgabios.bin` in a private
  `-L` directory; scratch copies of the disk images):
  `tools/vgabios_boot.py own OUT --sysbios own --hd IMAGE [--icount] --shots ... --keys ...`
  (console.txt = port 8888h). `make -C bios/sys LOG=1`: every INT 13h / 15h / 16h / 1Ah call is
  logged on 8888h.
- `bios/sys/test/disktest.S` on a test disk (`mkdisk.py`): PASS with SeaBIOS and with ours.
- Simulation: `make -C sim/sysbios run DISK=test` (pc_soc in Verilator, the SD card holds the
  test disk, `boot_config` the geometry 4/16/63): see "Results".

- Hard disk size: `sim/sysbios` `make sizetests QUICK=1` (`bios/sys/test/sizetest.S`; the cards from
  `bios/sys/test/mksizedisk.py`: blank 600 MB, an existing 255-head FAT32 install on a card a little under 4 GB, the
  board's 8322/16/63 Win98 layout on 8 GB, FAT16 + CDROMS, a card that does not answer CMD9, 200 GB (the cap), a
  2 GB SDSC card, Setup "Bitstream" in CMOS) and `make run TEST=sizetest CARD=setup QUICK=1 DEFINES=UART_KBD` (Setup
  typed: DEL, the row, '=', F10, the restart). Each checks INT 13h 48h / 08h, IDENTIFY word for word and the CMOS
  disk bytes against mkbootcfg.py's for the expected size, READ NATIVE MAX, the last sector, the port's bits and
  the lock.
- CD-ROM drive: `sim/sysbios` `make cdtests QUICK=1` (`bios/sys/test/cdtest.S`; the cards from
  `bios/sys/test/mkcddisk.py`, which lays out the FAT32 volume itself and works out what the drive must hold from the
  rule): `frag` (1 KB clusters, a chain jumping between FAT chunks forward and back, a run across a chunk boundary, a
  run ending inside a disc sector, short and lower-case 8.3 names, entries that do not count, the root directory in 2
  clusters), `names` (40 long names in scrambled order, 32 kept, a non-Latin-1 character, the root directory in 3
  clusters out of order), `toofrag` (two interleaved 600-extent images: the second does not fit), `nocd`, `cdoff`.
  `hidden` (CDROMS as type 1Ch), `rootlabel` ("NO NAME" in the BPB, CDROMS only in the root directory's label entry),
  `longnames` (task #62: names of 33, 55, 64 and 80 characters sharing their first 32, sorted by what follows; the 80
  cut at 64 and flagged; Setup chose it: the POST line must be exactly the card's `post`, the name cut to fit with
  "..." - the Makefile compares it). Each checks the EBDA counts, the drive's status, the disc table and the extents read back through the port, the
  lock, and the loaded disc through ATAPI (UNIT ATTENTION, READ CAPACITY, every sector's blocks).
- CD-ROM disc menu: `sim/sysbios` `make menutests QUICK=1 DEFINES=UART_KBD` (`bios/sys/test/menutest.S`, cards
  `menu` / `menucold` / `menuold` from `mkcddisk.py`): Ctrl+Alt+Scroll Lock typed as set-2 bytes, Down, Enter; the program sees
  UNIT ATTENTION and the new disc's capacity and data; after a restart (+board_reset) disc B is back (the hardware's
  flash record over CMOS), and again from that flash with no CMOS block (a power-off). `menuold`: names over 32
  characters and a flash as a BIOS with 32-character names wrote it (a type 3 record with the CRC of the first 32,
  byte 12 = 0), no CMOS block: the disc must load after the upgrade. Mutants caught: tables never
  marked complete (FAIL 3), no `nv_cd_adopt` (FAIL 5), no `nv_arm` (FAIL 5 in both). `boottest` card `f11menu`: the
  menu changes the disc while the F11 menu is open, which then boots the new disc.
- CD boot: `sim/sysbios` `make boottests QUICK=1 DEFINES=UART_KBD` (`bios/sys/test/boottest.S`, one program for the
  hard disk and every kind of boot image; the discs from `bios/sys/test/mkiso.py`, ISO 9660 + El Torito written from
  the specifications; the cards: BOOT_CARDS in `mkcddisk.py`, the disc's clusters in two runs out of order): `noemu`,
  `floppy` (1.44 MB), `fd288` (the CD's 2.88 MB emulation; the floppy test's card is `fd2880`), `hdemu`, `nonboot` (no boot record), `noentry` (entry not bootable), `nodisc`, `hdfirst`
  (the default order), and typed keys: `f11` (F11, the CD), `f11hd` (F11, the hard disk), `f11esc` (F11, Esc). The
  program compares how it was started (DL, 4Bh 01h) with the card's expectation (sector 17) and checks the drive's
  INT 13h answers (see the file's header). The same discs boot in QEMU (SeaBIOS) as the same kinds with the same drive
  numbers; QEMU differs in details the test checks: 48h gives no size, 08h one cylinder less, a real floppy drive after
  4Bh 00h.
- Settings flash: `sim/flash_nv/tb_flash_nv.v` (unit test) and `sim/sysbios` with `+keys=FILE` (typed keys,
  `DEFINES=UART_KBD`), `+board_reset`, `+nv_in=` / `+nv_out=` (the flash contents across power-offs) and the fault
  options of `sim/common/spi_flash_model.v`.

## Results

- **QEMU, test disk** (`bios/sys/test/disktest.S`): PASS with our BIOS and with SeaBIOS
  (E820h: our 4 entries - 0-9FBFFh RAM, EBDA, E0000h-FFFFFh reserved, 1 MB-128 MB RAM; 88h =
  FC00h, E801h = 3C00h / 0700h; 86h waits 110 ms = 1-4 ticks; 87h copies through 2 MB).
- **Simulation** (`make -C sim/sysbios run DISK=test`, the board's devices of the time: ao486 hdd.v on the SD
  card model, ps2.v + ps2_device keyboard and mouse, rtc.v): POST in about 2M cycles, the whole
  test (INT 13h incl. writes, INT 15h incl. 87h / 86h / C2h mouse, INT 16h, INT 1Ah) PASS at
  30.6M cycles. The Bochs BIOS passed the same test in the same model (`SYSBIOS=bochs`, gone with it on
  1 Dec 2026), so the test itself was checked against the reference on the board's devices. 1 Dec 2026, after
  ao486 was removed (`ide_sd`, `kbc8042`, `rtc146818`, ...): PASS with `QUICK=1`, console identical except the
  INT 1Ah tick count (docs/AO486_REMOVAL.md).
- **MS-DOS 7** (Windows 95's DOS, `BootGUI=0`, QEMU `-icount shift=4`): boots to the prompt;
  `dir`, `mem` (640 KB, 130,048 KB XMS - the same as with SeaBIOS), `ver`; keyboard input.
- **FreeDOS 1.3** (the Lite USB image as a hard disk): boots to its installer.
- **Windows 95 OSR2** with our system BIOS + our VGA BIOS (QEMU, scratch copies of
  `build/win95/verify.img`, today's ARTYSVGA.DRV + ARTYVDD.VXD copied in): logon, desktop,
  Start menu, MS-DOS Prompt in a window, Alt+Enter full screen and back, Shut Down -> "It's now
  safe to turn off your computer", Restart -> the BIOS runs again (warm boot = reset) -> Windows
  comes back to the logon screen.
- The POST logo checked in QEMU (an unbootable disk keeps the POST screen up).

## Known limitations

- No floppy controller: drive A: exists only through INT 13h, from an image on the card (docs/FLOPPY.md). Programs that use
  the ports 3F0h-3F7h find nothing. No serial or printer ports (INT 14h / 17h return time-outs), no APM, PnP or PCI BIOS.
- No battery: the clock stops at power-off and comes back with the time it was last saved - the last Setup F10 or
  restart ("Settings flash") - or the bitstream's date if nothing was saved.
- QEMU shows FreeDOS "suspect partition ... 64-15-63 instead of 65-15-63" for its USB image: the
  image's partition table does not match QEMU's guessed geometry; not a BIOS issue.

## Board step (S3 - for the coordinator, after the user's go-ahead)

    make -C bios/sys && make -C bios/vga
    BIOS_IMG=build/rom/sys/sysbios.bin VGABIOS_IMG=build/rom/vga/vgabios.bin \
        vivado -mode batch -nojournal -nolog -source hw/scripts/flash_bios.tcl -tclargs build/pc/arty_pc.bit

The 96 KB flash image is the 64 KB system BIOS (F0000h) + the 32 KB VGA BIOS (C0000h) at 12 MB;
no bitstream build. Without `BIOS_IMG` / `VGABIOS_IMG` the script takes our two images (the Bochs BIOS was the
default until 1 Dec 2026). The CMOS
contents come from the bitstream as before (`mkbootcfg.py`), so the build that is on the board
already has the right disk geometry. To check on the board: the logo and banner (and their
POST codes on the UART), DOS / Windows boot from the SD card (the SD-backed IDE is slower than
QEMU's: the 10 s IDE time-out is generous), keyboard (USB -> PS/2), the PS/2 mouse in DOS (INT 15h
C2h, e.g. CTMOUSE) and in Windows, Ctrl+Alt+Del and Windows' Restart (= a full board reset),
Shut Down.
