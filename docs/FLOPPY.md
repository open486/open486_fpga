# Floppy drive A: from images on the SD card

Task #64. Option A, a floppy drive the BIOS serves (INT 13h), built 26 Dec 2026 behind the bitstream define `FLOPPY`.
Option B, a real floppy controller at 3F0h-3F7h (`FDC`), is described at the end.

## Using it

- Copy floppy images, `*.img` or `*.ima`, into the root directory of the card's **CDROMS** partition, beside the discs
  ([CDROM_SETUP.md](CDROM_SETUP.md)). Up to 32, sorted by name. (The plan of 11 Dec had a FLOPPY partition of its own: given up,
  a card already set up for CDs needs no change.) Compressed `.imz` images are not supported.
  `sudo tools/sdcard.py add /dev/sdX disk.img ...` copies them in; `show` lists them under Floppies.
- An image is a drive's whole disk, its size says which: 160, 180, 320, 360, 720 KB, 1.2, 1.44, 1.68 (DMF, 21 sectors),
  1.72 (82 cylinders of 21 sectors) or 2.88 MB. Another size, or a file in more than 8 pieces, is listed grey.
- **Disks are writable**: what a program writes to A: is written into the image file. An image whose file has the
  read-only attribute is write protected.
- POST says `Floppy: 3 disks, Install 1 inserted`. Without images there is no drive A: at all.
- **Ctrl+Alt+Scroll Lock** opens the disc menu, now with two lists, `CD-ROM` and `Floppy A:`: Left / Right (or Tab) change
  over, the other keys as before. The disk can be changed at any time ("insert disk 2").
- Setup: the row **Floppy A:** (No disk / an image) and the floppy in **Boot order** (all six orders; default Hard disk,
  CD-ROM, Floppy). F11 lists it too. The disk is remembered like the CD's disc, through a power-off too.

Without option B software that programs the floppy controller itself finds none: Windows 95 hangs when it opens A: (seen on the
board), if it has a floppy controller in its Device Manager.

## Hardware (`FLOPPY`)

`ide_sd.v` (its header has the port): the disc table's second half (32 slots of 32 dwords, second port for the menu),
which image is in the drive, "changed", and one 512-byte sector buffer with "read / write card block n". A block is one turn of
the state machine that shares the card for CD audio: the open disk or CD stream is parked, closed, the block moved, the
stream opened again where it was; the audio's turns come first. The buffer, the block commands and "clear changed" work with the port
locked; inserting is only for POST and the menu. `cd_menu.v`: the second list. `flash_nv.v`: the menu's record of a floppy is
type 4. Status bit 25 of 8898h tells the BIOS; a BIOS with floppy support works on bitstreams without it, and the other way round.

A slot (dwords): 0-15 the name; 16 { bit 26 write protected, 25 name cut at 64 characters, 24 cannot be used, bits 3-0 extents };
17 512-byte blocks; 18 { sectors, heads, cylinders (16 bits) }; 19-22 the extents' first image blocks (8 x 16 bits); 23-30 their
first card blocks; 31 why it cannot be used (1 too fragmented, 2 its chain is bad, 4 its size).

### Two bugs of the CD audio found with it (fixed 26 Dec 2026, in every build with CD_AUDIO before: ck_M100C3 too)

A disk command that arrived while the audio had the card:

- a **read** could take the old read-ahead's stream, which the turn's end opened again, for its own: another place's sectors were
  handed over, without an error;
- a **write** could see no stream open, and then wait for ever behind the one that was opened again.

Only while CD audio plays (or a floppy block moves). `K_CARD` now waits for the turn's end and `K_ROPEN` closes a stream it finds;
`tb_atapi` section 17c (short reads and writes at random moments while the audio plays) without the fixes
fails with 2 of 10 random seeds (wrong data; a command that never ends), with them with none.

## BIOS (0.2.4)

`floppy.S`: the images (listed by cd.S's directory and FAT walk), the table, INT 13h drive 00h, INT 19h's floppy, the
choice. INT 13h: 00h, 01h, 02h, 03h, 04h, 05h (the disk's own format: the track is filled with the byte of INT 1Eh's table), 08h
(a 1.44 MB drive; type 6 with a 2.88 MB disk; with a disk of 18 sectors or more its geometry), 15h (change line), 16h, 17h, 18h.
Another disk: 16h says 06h until the next 02h-05h, which returns 06h once. No disk: 80h. Write protected: 03h. Past the disk: 04h.
A drive booted by El Torito floppy emulation hides it until the emulation ends.

CMOS 44h-45h: the CRC-16 of the chosen name's first 32 bytes, 4Dh bit 0: one is chosen (the flash: a type 4 record).
CMOS 43h bits 4-2: the boot order (`boot_orders` in boot.S; 0 and 1 as before the floppy).
E_FD_*: EBDA 60h-66h.

## Tests

- `sim/ide_sd/tb_atapi.v` with `-DFLOPPY` (sections 18, 19): 200 card blocks read and written at random while the disk reads and
  writes, the CD reads, CD audio plays; insert / eject / changed; a bad card block; the lock; the menu's change. `-DONLY18`: these
  alone. (It runs in Verilator too: `disable` of a task from inside it becomes `return`.)
- `sim/cd_menu/tb_cd_menu.v`, `sim/flash_nv/tb_flash_nv.v` with `-DFLOPPY`: the floppy list, the type 4 record.
- `sim/sysbios`: `make fdtests QUICK=1 DEFINES="... FLOPPY UART_KBD"`: the whole PC with the BIOS (bios/sys/test/fdtest.S,
  FD_CARDS in mkcddisk.py): every block of images of each kind (one in five pieces), errors, writes over the pieces' ends, format,
  write protection, boot from it / F11 / Setup, the menu's change, a restart, a power-off.

## Option B: a real controller (define `FDC`, needs `FLOPPY`)

Written 26 Dec 2026; on the board since then (ck_M100K4 with BIOS 0.2.5): Windows 95 opens A: with its own driver. `hw/rtl/port/fdc.v`: an 82077AA as software sees it, at 3F0h-3F5h
and 3F7h (3F6h stays the hard disk's), IRQ 6, DMA channel 2 (`dma8237.v`). One drive, A:, whose disk is the one the BIOS or the
menu put in. It is for software that bypasses the BIOS, first of all Windows' own floppy driver, which waits for ever on a
controller that is not there. The BIOS still uses option A's port for INT 13h.

- Commands: SPECIFY, SENSE DRIVE STATUS, RECALIBRATE, SENSE INTERRUPT, SEEK, READ DATA / DELETED / TRACK, WRITE DATA / DELETED,
  READ ID, FORMAT TRACK, VERIFY, VERSION (90h), DUMPREG, PERPENDICULAR, CONFIGURE (implied seek, polling off), LOCK; not SCAN and
  RELATIVE SEEK (80h). DMA or programmed I/O. 512-byte sectors only.
- The data rate must be the format's (2.88 MB 1 Mbit/s, 1.2 MB and up 500 kbit/s, else 250 or 300), else "no address mark": that is
  how drivers find the format. No motor or rotation times; a seek takes 0.5 ms.
- The slot's geometry and extents are read through the menu's table port once per disk; while the menu is open a command waits.
- It shares one sector buffer with the BIOS's port: INT 13h and the controller must not be used at the same moment.

The BIOS must leave IRQ 6 on in the interrupt controller (post.S, since 0.2.5). With 0.2.4 it was masked and Windows 95 hung on
opening A:: a register read showed the controller's reset interrupt pending in the 8259 and masked, and no command after it.

Tests: `sim/fdc/run.sh [+seed=N]` (with the real ide_sd, sd_host, dma8237 and the card model); fdtest.S's check F in the whole PC
(IRQ 6 and DMA 2 against INT 13h), with `FDC` in DEFINES.

## The card stopped sending at a floppy boot (fixed, 26 Dec 2026, ck_M100L2)

DOS 6.22's Disk1.img did not boot on the board ("Non-System disk or disk error" after about a second) and copying its IO.SYS in Windows
failed too, but it booted in simulation. Register reads: the card accepted the read of IO.SYS's first block (R1 good) and sent no
data in 4 tries; later it answered no command at all, so writes to C: failed ("Disk Write Error"). BTN0 (CMD0) brought it back. The
block itself reads in 0.4 ms in a Linux PC, and a second copy of the image elsewhere on the card failed the same way.

What it was, as far as shown: after each floppy block ide_sd reopened the disk's read-ahead even when the ring was full, so the card
got a CMD18, a stopped clock, and at the next floppy block a CMD12 with no block sent. The failing read is the one after the second of
these. That these upset the card is inferred: the build with both changes below boots; they were not tried one at a time.

- `ide_sd.v` (`rv_re`): a full read-ahead is reopened only when there is room. (The CD's read-ahead still can be: `au_kind` 1.)
- `sd_host.v` (`recov`): before a block's last try the card is initialised again (CMD0 ...); `why`, `why_lba`, `why_r1` keep the last
  failure for a register read over JTAG.
- The card model has `+sd_wedge=N` (no data after the Nth stream closed without a block, until CMD0) and images past 2 GB. The empty
  streams only show with a realistic delay (`+sd_nac=400`): the default card sends its block before the reader can park.
