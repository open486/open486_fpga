# CD-ROM drive from ISO images on the SD card (design, shelved 5 Dec 2026)

Task #59. **10 Dec 2026: step 1 built on core 3** to the newer spec (`core3-work/runs/cdrom_spec.md`, draft 3),
which replaces parts of this page: images may be fragmented (the drive keeps a list of extents per disc), up to
`CD_DISCS` discs sorted by name, the disc chosen in Setup. What exists: docs/IDE_SD.md "CD-ROM drive" (the drive),
docs/SYS_BIOS.md "CD-ROM drive" (the BIOS). **How to use it: [CDROM_SETUP.md](CDROM_SETUP.md).** The text below is the original 5 Dec design, kept for its reasoning
(the board had no room for it then; see [Cost](#cost-and-room)).

## Goal

A CD-ROM drive the PC sees as standard hardware - Windows 95's built-in ATAPI driver, DOS's `OAKCDROM.SYS` + `MSCDEX` -
whose discs are ISO images the user copies onto the SD card from a modern computer, with a way to choose among many
(for example ten games, one chosen at the boot menu, its AutoRun starting it once Windows is up).

## Options considered

| | how | verdict |
|---|---|---|
| Emulated ATAPI drive, images on the SD card | a second IDE device in our controller, sectors from an image area | **chosen**: no hardware, fits the SD-as-disk model |
| A real IDE CD-ROM drive | 40-pin IDE at 5 V: level shifters on ~28 signals, 5 V / 12 V for the drive, a pass-through IDE channel; the Pmods are all used (SD, VGA x 2, USB), so the shield header | later, as a Pmod / shield adapter (the Pmod-design repository) if authentic hardware is wanted |
| A USB CD drive | our USB host is low-speed HID only; mass storage needs full speed and a large host stack | no |

## The SD card

Today the card *is* the PC's hard disk: sector 0 is the PC's MBR, `ide_sd` maps disk sectors straight to card
sectors (the base and the geometry come from the bitstream's boot configuration, `tools/mkbootcfg.py`).

```
SD card:  [ PC hard disk (4 GB today) ][ CDROMS: FAT32 partition, the rest of the card ]
                                          QUAKE.ISO  DOOM2.ISO  C&C.ISO  ...
```

- `tools/sdcard.py` (new; Windows / Linux / macOS) adds the CDROMS partition once, after the PC disk's area, as an MBR
  entry the PC's own disk does not cover. The PC is told nothing new: its IDE disk still reports its 4 GB, so Windows
  95 never sees the partition. A modern computer sees both partitions: the user copies `.iso` files into CDROMS
  (and, as a side effect, can copy files onto the PC's C: drive the same way).
- Images must be contiguous on the card: the drive maps "disc sector n" to "card sector start + 4 n" (2048-byte disc
  sectors, 512-byte card sectors). Files copied onto a freshly formatted FAT32 partition are; the BIOS checks the FAT
  chain and lists a fragmented image as "fragmented - copy it again" instead of offering it. (`sdcard.py` can also
  copy an image in itself, which guarantees it.)
- FAT32 rather than exFAT: simpler to read in the BIOS, every OS writes it, and an ISO is below FAT32's 4 GB file
  limit (a DVD image would need exFAT, whose "no FAT chain" flag even marks contiguous files - a later option).
- Data images (`.iso`, 2048-byte sectors) first. CD audio needs BIN / CUE (2352-byte raw sectors and a cue sheet):
  see [CD audio](#cd-audio-later).

## The disc changer ("magazine")

- At POST the BIOS reads the CDROMS partition's root directory (long names for the menu), checks each `.iso`'s FAT
  chain, and builds a table of up to 32 discs: name (up to 31 characters), start sector, sector count.
- The table goes into a small block RAM in the drive (32 x 40 bytes: half a RAMB18), readable through the drive's
  ports, so programs that run later (DOS, Windows) can list the discs without any file system code of their own.
- The drive itself only holds "the disc in the drive": start sector, size, a "medium present" bit, and a "medium
  changed" flag. Changing the disc = writing those + raising the flag; the drive then answers the next command with
  UNIT ATTENTION (sense 6 / 28h, "medium may have changed"), as a real drive does when a disc is inserted: Windows
  refreshes the drive and runs AutoRun, MSCDEX re-reads the volume.
- The selected disc is kept in the settings flash (a record type, as the display position and the clock are), so the
  drive comes back with it after a power-off.

## Choosing a disc

1. **Boot menu** (the "ten games, the user picks one" case): a key at power-up - or a Setup option "show the disc
   menu at every boot" for a kiosk-style machine - lists the magazine; the choice goes into the drive and Windows
   boots. With AutoRun the game's launcher or installer starts by itself once the desktop is up.
2. **While DOS / Windows runs**: `DISCS.EXE` (DOS) and a small Windows 95 "Disc Changer" program read the magazine
   from the drive's ports and change the disc (the medium-changed path above).
3. **Setup page**: the default disc, or "no disc".

## The drive (hardware)

A second ATA device in `ide_sd.v` (the secondary channel, 170h-177h / 376h, IRQ 15 - or the primary channel's slave;
open), answering the ATAPI packet interface:
- ATA side: the ATAPI signature after reset (cylinder 14h / EBh), IDENTIFY PACKET DEVICE, PACKET (A0h), DEVICE RESET,
  and the abort of the disk-only commands, as the ATAPI spec asks.
- Packet commands (12-byte packets): TEST UNIT READY, REQUEST SENSE, INQUIRY, READ CAPACITY, READ(10) / READ(12),
  READ TOC (format 0: one data track), MODE SENSE(10) (the few pages Windows asks for), START STOP UNIT (eject /
  load: no tray - "load" keeps the disc, "eject" empties the drive), PREVENT ALLOW MEDIUM REMOVAL (accepted),
  GET CONFIGURATION / GET EVENT STATUS NOTIFICATION (minimal answers, for later Windows versions).
- READ(10) is the only command that moves data: it becomes a read stream of 4 card sectors per disc sector through
  the existing SD path and the 32-sector buffer. Every other reply is a fixed or nearly fixed byte string, kept in
  a block RAM (INQUIRY, sense, mode pages, TOC template) with a few fields filled in (capacity, sense key).
- PIO only, as the hard disk (DMA later if ever).

## Software

- Windows 95: nothing to install (ESDI_506.PDR + CDFS); the drive is D: / E:.
- DOS: `OAKCDROM.SYS` (in CONFIG.SYS) + `MSCDEX` (AUTOEXEC.BAT) - the standard pair for an IDE CD on a 486.
- New: `tools/sdcard.py` (card layout), BIOS (FAT32 reader, magazine, menu, Setup page, flash record),
  `DISCS.EXE`, the Windows changer.

## CD audio (later)

Games with Red Book music need BIN / CUE images: the drive's PLAY AUDIO / READ SUB-CHANNEL commands and the audio
sectors streamed into the Sound Blaster mixer as a CD input (the SB16 mixer already has a CD volume). A separate
step after data discs work.

Estimate (6 Dec 2026), on top of the data drive's 600-900 LUTs:
- BIN / CUE data: +200-300 LUTs. A 2352-byte raw sector's data starts 16 bytes in; disc sector n sits at a multiple
  of 16 bytes into a card sector, so the read stream skips a few words and takes 512. The BIOS parses the cue sheet
  into a track table in the drive's block RAM (type, start, which .bin: Redump images have one per track; each
  contiguous). READ TOC returns the table.
- Audio: +400-700 LUTs, 4-5 block RAM tiles. PLAY AUDIO (10 / 12 / MSF), PAUSE / RESUME, STOP, READ SUB-CHANNEL
  (position kept as MSF counters stepping per sector: no divider). 75 sectors/s (176 KB/s, ~2 % of the card). The
  hard part: the SD host runs one stream at a time and games load data while music plays, so ide_sd needs an
  audio-first scheduler (each stream switch ~1 ms) and a ~100 ms audio FIFO (18 KB). Samples held between ticks
  into the mixer's CD input (as FM; linear interpolation would take 1 DSP).
- Software: MSCDEX and Windows 95's CD Player use the same ATAPI commands; the BIOS needs a cue parser (or
  `sdcard.py` converts BIN / CUE to cooked data + a binary track table when copying).
- In all ~1,200-1,900 LUTs: needs room first (T55c: 95.4 % of the slices).

## Cost and room

- Estimate: 600-900 LUTs (the ATAPI register / packet state machine, READ(10) address arithmetic, the medium state,
  the magazine port), 1 RAMB18 (the reply templates + the magazine table). Block RAM is not the problem (21 tiles
  free); LUTs are: the release build is at 99 % of the slices.
- Room would have to be made first, for example: dropping the stack engine for good (its rework and checker), the
  USB mouse sharing the keyboard's USB host, a slimmer debug monitor in release builds, or the area items left in
  docs/TASKS.md.

## Order

1. The drive with one fixed image (start / size set in Setup): the ATAPI device end to end - Windows and DOS see
   the drive and read the disc.
2. The CDROMS partition, `sdcard.py`, the magazine, the boot menu, the flash record.
3. `DISCS.EXE`, the Windows changer, medium-changed / AutoRun.
4. CD audio (BIN / CUE).

## Tests

- Simulation: an ATAPI testbench on `ide_sd` (the packet protocol, sense after a medium change, READ(10) across the
  image), the sysbios simulation booting DOS with OAKCDROM + MSCDEX against a small ISO on the SD model.
- QEMU as the reference for the BIOS menu and the DOS side (its ATAPI drive answers the same commands).
- Board: Windows 95 Explorer on the drive, AutoRun on a disc change, DOS MSCDEX, a game installed from an image.
