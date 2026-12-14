# Floppy drive from images on the SD card - plan (11 Dec 2026, not built)

Task #64. Floppy disk images (`.img`, `.ima`) on the SD card, used as drive A:, swapped from the
Ctrl+Alt+Scroll Lock menu like the CD-ROM's discs. Companion to the CD-ROM drive ([CDROM_SETUP.md](CDROM_SETUP.md),
`core3-work/runs/cdrom_spec.md`), and built the same way: images walked at POST, read through extent lists, so they
may be fragmented.

## Decisions so far

- **Option A: a BIOS floppy drive**, no floppy controller. The BIOS serves drive A: through INT 13h from the image.
  Option B (an 82077-compatible controller at 3F0h-3F7h, IRQ 6, DMA 2, ~1,500-2,500 LUTs) stays possible later if
  software needs a real controller.
- **No `.imz`** (compressed WinImage images): not supported at all.
- **Three partitions on the card:** the PC's hard disk (C:), **FLOPPY** with the floppy images, **CDROMS** with the
  CD images.

## What the user sees

- The card:
  ```
  [ MBR ][ C: Windows 98 / DOS ][ FLOPPY: FAT32 ][ CDROMS: FAT32 ]
  ```
  Both image partitions are found by their label (boot sector or root directory), may be type 0Bh/0Ch or hidden
  1Bh/1Ch (recommended: hidden, so DOS and Windows don't give them empty drive letters), in either order. The BIOS
  ends the hard disk where the first of them starts.
- POST: a line like the CD-ROM's: `Floppy: 12 disks, Install disk 1 inserted`.
- **Ctrl+Alt+Scroll Lock**: the menu gets two lists, **Floppy** and **CD-ROM**, switched with Left / Right (or Tab);
  the same keys otherwise. Swapping a floppy is the main use: "insert disk 2" during an install.
- Setup: a Floppy row (Off / No disk / each image), like the CD-ROM row. Boot order gets the floppy:
  e.g. "Floppy, Hard disk, CD-ROM" (default: Hard disk first, as now). F11 lists it too.
- The choice is remembered across power-up like the CD (a settings-flash record).

## The drive (BIOS, INT 13h drive 00h)

- Functions: 00h reset, 01h status, 02h read, 03h write, 04h verify, 05h format (fails: write-protected / not
  supported), 08h parameters, 15h drive type (change-line support), 16h change line, 17h/18h media type; INT 1Eh points
  at a diskette parameter table matching the image. CMOS 10h and the equipment word report one drive.
- **Geometry from the image size**: 160 / 180 / 320 / 360 KB (5.25"), 720 KB, 1.2 MB, 1.44 MB, 1.68 MB (DMF, 21
  sectors) / 1.72 MB, 2.88 MB; anything else: from the image's boot sector (BPB), or refused.
- **Disk change**: after a swap from the menu, INT 13h reports the change line (16h: 06h "changed") once and the
  next read returns 06h, as a real drive does, so DOS re-reads the FAT. No disk: 80h "not ready".
- **Writes**: in place (an image never changes size, so the FAT of the FLOPPY partition is never touched). An image
  whose file has the FAT read-only attribute is write-protected (03h). (Open: writable by default - recommended - or
  read-only.)
- **Booting from a floppy image**: the boot sector at 0000:7C00, DL = 00h, like any floppy.
- Windows 95 / 98 use drive A: through **MS-DOS compatibility mode** (real-mode INT 13h): it works, more slowly, and
  Device Manager may show a compatibility-mode note. Software that programs the floppy controller directly (some
  copy protection, disk utilities) doesn't work - that needs option B.

## Hardware

Small: the BIOS reads and writes 512-byte blocks of the current image through a few registers in ide_sd (image
block -> card block through the same extent map as the discs, then the existing SD read / write path). It must work
after boot (INT 13h runs at any time), so these registers are not behind the POST lock - only the tables are.
Estimate: 200-400 LUTs, no new block RAM if the floppy table shares the disc table RAM (or one RAMB18).
Plus the menu's second list in cd_menu.v.

## BIOS

- POST: the FAT walk of FLOPPY (the CD walk's code, for a second partition): `*.IMG` and `*.IMA`, long names, sorted,
  extents into the drive. `FD_DISKS` (default 32) like `CD_DISCS`.
- INT 13h drive 00h as above; the CD boot's floppy emulation (already there) becomes one user of the same code, with
  the CD as the source.
- Setup row, boot order, F11 entry, the remembered image.
- About 2-4 KB of BIOS (25 KB free).

## sdcard.py (CD-ROM step 4)

Creates both partitions after the PC's partition (sizes given by the user), formats them FAT32 with the labels and
hidden types, and copies images in.

## Tests (when built)

- INT 13h against QEMU's floppy as a black-box reference (same image, same answers for 02h / 03h / 08h / 15h / 16h).
- sysbios cards: each image size's geometry; a fragmented image read and written back byte for byte; the change
  line after a menu swap; write-protect from the read-only attribute; booting from a floppy image; both partitions
  in either order and the hard disk's end; no FLOPPY partition.
- On the board: DOS `DIR A:` / `COPY` / `DISKCOPY`-free swapping during a multi-disk install, and Windows 98's A:.
