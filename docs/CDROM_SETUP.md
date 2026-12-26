# Using the CD-ROM drive

The PC has a CD-ROM drive whose discs are `.iso` images on the SD card. This page is the how-to: preparing the card,
choosing a disc, and using it in Windows and DOS. The design is in [CDROM.md](CDROM.md) and
`core3-work/runs/cdrom_spec.md`. The hardware is in [IDE_SD.md](IDE_SD.md) "CD-ROM drive", the BIOS side in
[SYS_BIOS.md](SYS_BIOS.md) "CD-ROM drive".

Status (10 Dec 2026): step 3. The drive works in Windows and DOS; the disc is chosen in Setup or, at any time, in the
**Ctrl+Alt+Scroll Lock** disc menu; the PC boots from a bootable disc (boot order in Setup, F11 boot menu at start).
`tools/sdcard.py` (11 Dec 2026) prepares the card.

## What you need

- A core 3 bitstream with the drive (built from the `cdrom` branch or later; C3m1 was the first).
- The system BIOS from the same source, written into the configuration flash (`hw/scripts/flash_bios.tcl`). The
  drive is off until this BIOS turns it on. With an older BIOS, or on a bitstream without the drive, the PC behaves
  as before: no CD drive.
- An SD card with the PC's hard disk and, after it, a FAT32 partition labelled **CDROMS** (below).

## 1. Prepare the SD card

The card's layout:
```
[ MBR ][ PC hard disk: Windows 98 / DOS partition(s) ][ CDROMS: FAT32 ]
```

- The partition table must be **MBR** (not GPT). CDROMS must be **FAT32** (type 0Bh or 0Ch, or the hidden types 1Bh /
  1Ch) and come **after** the PC's partitions, in free space.
- **Make it hidden (type 1Ch)**, once the system BIOS that accepts it (step 2 or later) is in the flash: Windows 98 and
  DOS otherwise give CDROMS a drive letter of its own, which shows as an empty 0-byte drive (the BIOS ends the hard
  disk where CDROMS starts). After step 6 below: `sudo sfdisk --part-type /dev/sdX 2 1c` (or
  `sudo parted /dev/sdX set 2 hidden on`). Linux still mounts a hidden partition (copying images works as before);
  modern Windows gives it no drive letter, so copy images from Linux, or set the type back to 0Ch while copying from
  Windows. An older BIOS doesn't recognise type 1Ch (POST: `no CDROMS partition`): flash the new BIOS first.
- The BIOS recognises it by the volume label **CDROMS**: the one in the FAT32 boot sector, or (BIOS step 2 or later)
  the volume label entry in the root directory, which is where Windows' format and Explorer's rename put it. Set the
  label when formatting. (A step 1 BIOS reads only the boot sector's.)
- Use **32 KB clusters**. Smaller clusters work, but the BIOS walks every image's cluster chain at each power-up, so
  POST gets slower (8 times slower with 4 KB clusters; POST then prints a hint).
- The BIOS ends the PC's hard disk where CDROMS starts (with Setup's "Hard disk size: Auto"). If the PC's partition
  already fills the card, shrink it first (back it up; GParted can shrink FAT32).

### With tools/sdcard.py (Linux; recommended)

```
sudo tools/sdcard.py list                         # which device is the card (e.g. /dev/sdb)
sudo tools/sdcard.py setup /dev/sdX [ISO ...]     # a new card: ERASES it, asks the questions below
sudo tools/sdcard.py cdroms /dev/sdX              # a card with an install already: CDROMS in the free space after it
sudo tools/sdcard.py add /dev/sdX file.iso ...    # copy discs in (in one piece; .cue and .chd too, below)
sudo tools/sdcard.py remove /dev/sdX file.iso     # delete a disc
sudo tools/sdcard.py show /dev/sdX                # partitions, the disk size the PC sees, the discs, the floppies
```

`setup` asks two things (or give `--pc-size` / `--pc-fs`):
- **The PC's hard disk size**, e.g. `16G`. The rest of the card is CDROMS.
- **Its file system**, for the OS you'll install:

  | Choice | For |
  |---|---|
  | FAT32 | DOS 7.1, Windows 95 OSR2 / 98 / ME; also 2000 / XP |
  | NTFS | Windows 2000 / XP. In their Setup choose **"Leave the current file system intact"** |
  | FAT16 | DOS 6.22, Windows 95 (first edition): a 2 GB partition, the rest left free for FDISK |
  | none | an empty partition for the OS installer to format |

It writes a new MBR (with boot code), partition 1 (active, from 1 MiB) and CDROMS (hidden type 1Ch, 4 MiB aligned,
FAT32, label CDROMS, 32 KB clusters), and copies any `.iso` files given, each in one piece. It only works on a whole
removable disk that isn't mounted (or a disk image file), shows the old and new layout, and asks for the device name
to be typed before writing. `--visible` makes CDROMS type 0Ch; `--yes` skips the question.

**Installing an OS: leave CDROMS alone.** The PC's hard disk includes CDROMS (BIOS of 11 Dec 2026 or later; POST
says `(with CDROMS)`), as a hidden second partition: Windows 2000 / XP Setup lists it (e.g. "Partition2 ... OS/2 Boot
Manager", 1Ch), FDISK as a non-DOS partition. Don't delete or format it; format C: (or leave it, on an NTFS card) and
install. An older BIOS ended the disk where CDROMS starts: Windows 2000 / XP then show C: as `[Unknown]` and drop
the CDROMS entry when they rewrite the table. Cards laid out by hand (CDROMS to the card's end) work for DOS /
Windows 9x; for 2000 / XP run `sdcard.py setup` (`show` warns about such a card).

Tests: `tools/sdcard/test_sdcard.sh WORKDIR` (disk image files; fsck.fat, ntfsinfo, a kernel mount if udisks is
there, the MBR code booting in QEMU).

### Step by step on Linux, by hand

Use Linux: its `mkfs.fat` writes the label into the boot sector, where the BIOS looks for it (see the Windows note
below).

**0. Back up the card first.** It holds the PC's hard disk (your Windows 98 install). The backup needs as much free
space as the card's size:
```
sudo dd if=/dev/sdX of=~/sd_backup.img bs=4M status=progress
```
(To restore: `sudo dd if=~/sd_backup.img of=/dev/sdX bs=4M status=progress`.)

**1. Find the card.** Insert it, then:
```
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS
```
Look for the disk the card's size with a `vfat` partition (the PC's disk): `sdb`, `sdc`, ..., or `mmcblk0` in a
built-in reader. Below, **`sdX`** means that disk. **Make sure it isn't your computer's own drive.**

**2. Unmount** anything the computer mounted automatically from the card:
```
sudo umount /dev/sdX?* 2>/dev/null           # a built-in reader: sudo umount /dev/mmcblk0p*
```

**3. Look at the layout** (this changes nothing):
```
sudo parted /dev/sdX unit MiB print free
```
Check three things:
- `Partition Table: msdos` (MBR, good). If it says `gpt`, stop: the BIOS needs MBR.
- The **End** of the last partition, e.g. `4100MiB`.
- A `Free Space` line **after** it. If there's no free space after the last partition, stop: the PC's partition fills
  the card and has to be shrunk first (GParted can shrink FAT32; back up first).

**4. Create the partition** in the free space, from the last partition's End (rounded up to a whole MiB; `4100` in the
example) to the end of the card:
```
sudo parted /dev/sdX unit MiB mkpart primary fat32 4100 100%
```

**5. Find the new partition's name**: `lsblk /dev/sdX` - normally `sdX2` (`mmcblk0p2` in a built-in reader).

**6. Format it** with the label and 32 KB clusters. Make sure it's the **new** partition, not the PC's:
```
sudo mkfs.fat -F 32 -n CDROMS -s 64 /dev/sdX2
```

**7. Check the label**: `sudo dosfslabel /dev/sdX2` must print `CDROMS`. (Fix: `sudo fatlabel /dev/sdX2 CDROMS`.)

**8. Copy the images:**
```
sudo mount /dev/sdX2 /mnt
sudo cp /path/to/*.iso /mnt/
sync
sudo umount /mnt
```

**8a. Hide it from Windows 98 / DOS** (with the step 2 BIOS or later; see above):
```
sudo sfdisk --part-type /dev/sdX 2 1c
```

**9. Put the card back in the board and power up.** POST shows `CD-ROM: N discs, no disc`; choose a disc in Setup
(section 4).

GParted does steps 4-6 in one go (new partition, fat32, label CDROMS); check the label afterwards (step 7) and the
cluster size with `sudo fsck.fat -v -n /dev/sdX2` ("32768 bytes per cluster").

### Windows

Disk Management: New Simple Volume in the free space after the PC's partition, FAT32, allocation unit size 32K, volume
label CDROMS. Windows' FAT32 format may put the label only in the root directory and leave `NO NAME` in the boot
sector; the step 2 BIOS finds it there too (a step 1 BIOS doesn't: POST says `no CDROMS partition`; then set the label
from Linux, step 7). Windows' own tools won't format FAT32 above 32 GB; a third-party FAT32 formatter can.

### macOS

Disk Utility can't add a partition after an existing MBR one without risk to it: use a Linux or Windows machine.

## 2. Copy the discs

- Copy `.iso` files into the **root folder** of CDROMS. Subfolders aren't searched.
- Long names are fine; up to 64 characters are kept and shown, and the discs are **sorted by name**. A longer name
  is cut at 64 (shown ending in "..."). The POST line, Setup and the F11 menu show as much as fits on their line,
  ending in "..." when cut; the disc menu (Ctrl+Alt+Scroll Lock) shows all 64.
- Each image must be under 4 GB (a FAT32 limit). CD images are; DVD images may not be.
  With bitstreams before 26 Dec 2026's floppy build, images of 1 GiB and more read wrong data past 1 GiB: do not use them there.
- Images don't need to be contiguous: copy, delete and replace freely. The drive follows each file's clusters.
- The drive reads data discs (2048-byte sectors). `sdcard.py add` also takes a **`.cue`** (with its `.bin` files)
  or a **`.chd`** (MAME's compressed format; needs MAME's `chdman`: `sudo apt install mame-tools`) and writes the
  disc's data track as `NAME.iso`; a disc's audio tracks are left out (it says how many) until the drive plays CD
  audio (docs/CDROM_AUDIO.md). Audio-only discs, multi-session discs and CD+G are refused. To make the `.iso`
  without a card: `python3 tools/discimg.py game.chd game.iso`.

## 3. Power up

POST shows one CD-ROM line:

| POST line | Meaning |
|---|---|
| `CD-ROM: 5 discs, Quake loaded` | 5 images found; "Quake" is in the drive |
| `CD-ROM: 5 discs, no disc` | images found, none chosen yet (or the chosen one is gone) |
| `CD-ROM: 40 of 45 discs, ...` | more images than the drive holds (32 in the standard build): the first 32 by name are kept |
| `..., 1 too fragmented` | an image is split into more pieces than fit in the drive's map; copy it again to get it in fewer pieces |
| `CD-ROM: no CDROMS partition` | no FAT32 partition with the label CDROMS in its boot sector, or no card |
| `CD-ROM: off` | the drive is turned off in Setup |
| `(small clusters: slow start; ...)` | the partition has clusters under 16 KB: works, but POST is slow |

## 4. Choose a disc

- Press **DEL** at POST for Setup. Go to the **CD-ROM** row with Up / Down; **+ / -** (or PgUp / PgDn, or Enter) cycles
  through **Off** → **No disc** → each disc by name. **F10** saves and restarts.
- The choice is remembered (CMOS and the settings flash) by the disc's name (its first 32 characters, as BIOS builds
  before 64-character names had it, so a choice made with one of them still holds) and size. If the card's contents change
  and the image is gone, the drive comes up empty.
- Or at any time with the disc menu (section 4a), without a restart.

## 4a. The disc menu: Ctrl+Alt+Scroll Lock

(With the floppy drive in the bitstream the menu has a second list, `Floppy A:`, for the `.img` / `.ima` files in the
same partition: Left / Right change over. [FLOPPY.md](FLOPPY.md))

Hold **Ctrl** and **Alt** and press **Scroll Lock** - in Windows, in DOS, in a game, in Setup or at the start screen.
A box opens in the middle of the screen, over whatever is there (text or graphics, any resolution):
```
 CD-ROM
 ► (no disc)
   Alpha disc
   Microsoft Windows 2000 Professional SP4 OEM [X05-07175]
   A name of more than sixty-four characters is cut and shown end...  ↓
 ↑↓ select  Enter load  Esc close
```
  The box is 72 characters wide, so a name shows in full up to its 64 characters.
- The list: **(no disc)**, then the discs by name. **►** marks the one in the drive. A greyed disc is too fragmented
  and can't be chosen. 8 lines at a time; ↑ / ↓ at the right edge: more above / below.
- **Up / Down** move the selection (the keypad's 8 / 2 too), **PgUp / PgDn** by 8, **Home / End** to the ends. Typing a
  **letter or digit** jumps to the first disc whose name starts with it.
- **Enter** puts the selected disc in the drive (or empties it, on "(no disc)") and closes the box; **Esc** (or
  Ctrl+Alt+Scroll Lock again) closes it without a change.
- While the box is open, no key reaches the PC; the PC keeps running underneath. When it opens, the PC is told that
  Ctrl and Alt were let go, so nothing is left "held" afterwards; the Enter / Esc that closed it isn't seen either.
- The change works like swapping a real disc: Windows 98 notices the new disc within a second or two (Explorer
  refreshes, **AutoRun** starts), and DOS / MSCDEX reads the new disc at its next access ("medium changed").
- The choice is **remembered** as Setup's is: it's in the drive again after a restart and after a power-off. (After the
  boot the drive's controller writes it into the settings flash itself; at the start screen or in the F11 menu the
  BIOS saves it, and the F11 menu's CD-ROM line shows the new disc.)
- It works with a USB keyboard. On a build with `UART_KBD` (debug) the same key bytes typed over the serial port open
  it too.
- If the box shows only "(no disc)", the drive is off (Setup) or the card has no CDROMS partition.

## 5. Booting from a CD

A bootable disc (an El Torito CD: the Windows 98 CD, a DOS boot CD, Linux / tool CDs) can start the PC, as from a
real drive.

- **Choose the disc** in Setup (section 4), or have it in the drive from before.
- **Boot order** - Setup's **Boot order** row (+ / -): `Hard disk, CD-ROM` (the default) or `CD-ROM, Hard disk`. The
  PC tries the drives in that order; one that can't start (no boot sector, no disc, a disc that isn't bootable) is
  skipped with a line on the start screen, e.g. `Not booting from the CD-ROM: not a bootable disc`. With the default
  order a bootable disc starts only if the hard disk can't (a blank disk), so to install from a CD either set
  `CD-ROM, Hard disk` or use F11.
- **F11 at start** ("DEL: Setup   F11: boot menu" below the logo) opens the **boot menu**: the drives in the boot order,
  the CD-ROM with the disc's name (`CD-ROM: no disc`, greyed, can't be chosen). Up / Down, **Enter** starts from the
  one selected - once: the boot order in Setup stays as it is, and the next restart uses it again. If that drive
  can't start, the others follow in the boot order. **Esc** starts in the boot order.
- The disc kinds: **no emulation** (Linux, Windows 2000 and later, most tools; the CD is BIOS drive E0h), **floppy
  emulation** 1.2 / 1.44 / 2.88 MB (the Windows 98 CD's boot menu, DOS boot CDs: the disc's floppy image is drive A:,
  read-only) and **hard disk emulation** (rare: the image is drive C:, the real disk moves to the second disk).
  Only the disc's first (default) boot entry is used.
- **Installing Windows 98 from the ISO**: F11, CD-ROM, then in the CD's menu "Boot from CD-ROM" and "Start Windows 98
  Setup from CD-ROM". Its startup disk loads its own CD-ROM driver (OAKCDROM) for the drive. "Boot from Hard Disk" in
  the same menu starts the hard disk as usual.

## 6. Windows 95 / 98

Nothing to install. Windows finds the drive at startup (the primary IDE channel's slave) and shows it as the next
drive letter after the hard disk's partitions (usually D:). Explorer, AutoRun on startup and installing from the disc
work as with a real drive.

## 7. DOS

DOS needs a CD-ROM driver and MSCDEX, as for any IDE CD drive in a 486:
```
CONFIG.SYS:    DEVICE=C:\DOS\OAKCDROM.SYS /D:MSCD001
AUTOEXEC.BAT:  C:\WINDOWS\COMMAND\MSCDEX.EXE /D:MSCD001 /L:D
```
- `OAKCDROM.SYS` comes with Windows 98's startup disk (also inside `EBD.CAB` on the Windows 98 CD). `MSCDEX.EXE`
  comes with DOS 6 and Windows 95 / 98 (`C:\WINDOWS\COMMAND`).
- `/D:` names the driver, and MSCDEX must use the same name. `/L:D` picks the drive letter.
- Other generic ATAPI DOS drivers work too: the drive answers the standard ATAPI commands.

## 8. Building with more discs

The drive holds 32 discs in the standard build. To hold 64 or 128, add `CD_DISCS=64` (or `128`) to the build's
DEFINES, e.g. `DEFINES='SYS75 SYS85 CORE3 FPU3N UART_KBD CD_DISCS=64'`. The BIOS reads the limit from the drive, so
the same BIOS works with any build. Cost: the extent map grows with the limit (32 extents per disc: 2 block RAM
tiles at 32 discs, 4 at 64, 8 at 128), and the names table by one RAMB18 above 64.

## Troubleshooting

| Symptom | Check |
|---|---|
| `no CDROMS partition`, but the partition exists | The label isn't CDROMS (or, with a step 1 BIOS, it isn't in the boot sector): set it with `sudo fatlabel /dev/sdX2 CDROMS`. Also: FAT32 (not exFAT / FAT16), MBR (not GPT). Type 1Ch with a BIOS older than step 2: flash the new BIOS. |
| An empty 0-byte drive (D:) in Windows 98 / DOS | That's the CDROMS partition: set its type to hidden, `sudo sfdisk --part-type /dev/sdX 2 1c` (section 1). |
| A bootable disc doesn't start | Boot order `Hard disk, CD-ROM` and a bootable hard disk: use F11, or set `CD-ROM, Hard disk`. The start screen says why the CD was skipped (`no disc`, `not a bootable disc`, `no usable boot image`, `read error`). |
| The hard disk shows the card's whole size | The PC's partition reaches the end of the card, so there's no room for CDROMS after it. |
| `No bootable device` and the hard disk shows "(bitstream size)" | The SD card isn't in the slot, or isn't being read. |
| An image doesn't appear | It's in a subfolder, or doesn't end in `.iso`, or it's past the 32-disc limit (`32 of N discs`). |
| `too fragmented` | Copy the image again (ideally to a freshly formatted partition), or rebuild with a higher `CD_DISCS` (more extents). |
| Windows doesn't show a CD drive | POST says `off`? Turn it on in Setup. Otherwise check Device Manager: CD-ROM, and the primary IDE controller's slave. |
| DOS: `No drives found` (MSCDEX) | OAKCDROM.SYS not loaded (check CONFIG.SYS), or the `/D:` names differ. |
| Ctrl+Alt+Scroll Lock does nothing | The keyboard must be a USB keyboard on either USB port (or the UART_KBD debug line). A keyboard whose Scroll Lock needs Fn: hold Fn too. |
| The menu's choice is gone after a power-off | It was changed in Setup afterwards (Setup's choice is newer), or the settings flash's block was full at that boot (once in ~250 saves; the next Setup save frees it). |
