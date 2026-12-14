# Windows 2000 / XP drivers

For Windows 2000 and XP on the open486 board, all on one CD:

- **Display driver** "Arty 7 SVGA w HW Acceleration": 640x480, 800x600 and 1024x768 in 256 colours or 16-bit
  colour, with the board's blitter accelerating fills, copies, text and the mouse cursor. Our own code. Without it
  Windows runs in 640x480, 16 colours.
- **NE2000 network card** and **Sound Blaster 16**: Windows has the drivers but never finds the cards (they are
  old-style ISA cards and the board has no Plug and Play BIOS). Our INFs tell Windows they are there and where.
- **The installer** (`INSTALL.CMD` with `ARTYINST.EXE`): sets up all three in one go.

## What's in `bin/`

| File | What it is |
|---|---|
| `open486xp.iso` | **The CD: everything below, ready for the PC's CD-ROM drive** |
| `ARTYSVGA.SYS`, `ARTYDISP.DLL`, `ARTYSVGA.INF` | the display driver (miniport, display DLL, INF) |
| `ARTYINST.EXE` | the installer program |
| `GDITEST.EXE` | the display driver's test program (TEST.CMD runs it) |
| `BSOD.EXE` | **don't run it on a PC you use**: it stops Windows with a blue screen on purpose (tests that the driver hands the screen back) |

On the CD: `INSTALL.CMD` (run this), `AUTORUN.INF` (Windows offers the installer when the disc is inserted),
`TEST.CMD` (display driver board test), `DRV\` (all the files the installer copies), `O486NE.INF` and
`O486SB16.INF` on the top level for installing by hand, `README.TXT` (this file).

`make -C drivers/winxp bin` rebuilds all of `bin/` (the board build, without the debug log).

## 1. Put the CD on the PC

On Linux, with the board's SD card in the computer:
```
sudo tools/sdcard.py add /dev/sdX drivers/winxp/bin/open486xp.iso
```
Put the card back, start the PC, press **Ctrl+Alt+Scroll Lock** and pick `open486xp.iso` (docs/CDROM_SETUP.md).

## 2. Install (the installer)

1. Once Windows is up, insert the CD (pick it in the Ctrl+Alt+Scroll Lock menu). Windows offers **Install the
   open486 drivers**: choose it. If nothing appears, open My Computer > the CD drive > `INSTALL.CMD`.
2. Read the notes in the window, press a key. It copies the drivers to `C:\ARTY` and installs the display
   driver, the NE2000 and the Sound Blaster 16, one after the other.
3. For each one Windows warns that the software "has not passed Windows Logo testing": **Continue Anyway**
   (up to three times; our files are not signed by Microsoft).
4. If Windows asks for files (ne2000.sys, ctlsb16.sys, ...), point it at the Windows CD's `I386` folder.
5. The window lists what was installed (also saved in `C:\ARTY\inst.txt`) and asks **Restart now? [Y/N]**:
   Y restarts, N closes the window (restart later yourself).

After the restart: Windows runs at 1024x768, 16-bit colour, on the display driver; the network card gets its
address by DHCP; sounds play. Set another resolution or colour depth in Display Properties > Settings as usual.

Check in Device Manager (right-click My Computer > Properties > Hardware > Device Manager): **Display adapters**
shows Arty 7 SVGA w HW Acceleration, **Network adapters** open486 NE2000, **Sound, video and game controllers**
open486 Sound Blaster 16, none with a yellow mark.

### Options

From a command prompt on the CD drive (or `C:\ARTY`):

| Command | Does |
|---|---|
| `INSTALL` | all three |
| `INSTALL /display`, `INSTALL /net`, `INSTALL /sound` | only those (they can be combined) |
| `C:\ARTY\ARTYINST /u` | remove all three devices (`/display` etc. for one); restart afterwards |

Running the installer again updates the drivers (no duplicate devices).

### If something goes wrong

- **The screen is wrong after the restart**: restart, press **F8** before the Windows logo, choose **Enable VGA
  Mode**; then remove the display driver (`C:\ARTY\ARTYINST /u /display`) or run the installer again.
- **The Sound Blaster shows Code 12** (not enough resources): see "Check the HAL" below.
- **A device failed** (the window says so): the others are still installed; the details are in
  `C:\ARTY\inst.txt`. Each card can also be installed by hand (below).

## 3. Display driver board test (optional)

`TEST.CMD` on the CD switches through all six modes and draws for about 3 minutes, then opens `C:\ARTY\p1.txt`.
Look for: the blitter ID 2D42..., "accel" F, failed 0, the cursor tests passing.

## 4. Installing the network card and Sound Blaster by hand

The installer does this for you; this is the manual way, and the background.

The PC's NE2000 (I/O 300h-31Fh, IRQ 3) and Sound Blaster 16 (220h-22Fh, IRQ 5, DMA 1 and 5, MPU-401 330h,
OPL3 388h) are legacy ISA cards with fixed resources: no ISA PnP, and the BIOS has no PnP BIOS or ACPI. Windows
XP never detects them, and XP hides its NE2000 entries from Add Hardware (they are PnP-only). The two INFs add
them as selectable models with exactly those resources:

| File | Shows as | Driver used (Windows' own) |
|---|---|---|
| `O486NE.INF` | open486 NE2000 (ISA, 300h IRQ 3) | ne2000.sys, from NETNOVEL.INF |
| `O486SB16.INF` | open486 Sound Blaster 16 (220h IRQ 5 DMA 1/5) | ctlsb16.sys, from WDMA_CTL.INF |

They hold no driver: they `Include` Windows' own INF and run its install sections (`Needs`), so the files come
from Windows' driver cache (or ask for the Windows CD). Nothing from Microsoft is in this repository. The INFs are
on the CD's top level; a floppy or USB stick works too.

### Windows XP

Once for each card:

1. Control Panel > **Add Hardware** > Next. Windows searches and finds nothing new.
2. **Yes, I have already connected the hardware** > Next.
3. Last line of the list: **Add a new hardware device** > Next.
4. **Install the hardware that I manually select from a list (Advanced)** > Next.
5. **Network adapters** (for the NE2000) or **Sound, video and game controllers** (for the SB16) > Next.
6. **Have Disk...** > Browse > the CD drive > `O486NE.INF` (or `O486SB16.INF`) > OK.
7. Pick the open486 entry > Next > Next. Windows warns that the driver "has not passed Windows Logo testing":
   **Continue Anyway** (the INF is ours and unsigned; the driver it installs is Windows' signed one).
8. If Windows asks for files (ne2000.sys, ctlsb16.sys, ...), point it at the Windows CD's `I386` folder.
9. Finish. Resources are set by the INF; nothing to type. The network card gets its address by DHCP as usual.

### Windows 2000

The same, through Control Panel > Add/Remove Hardware > Add/Troubleshoot a device > Add a new device >
No, I want to select the hardware from a list.

The Sound Blaster INF is a convenience: XP's own "Creative Technology Ltd. > Sound Blaster 16 or AWE32 or compatible
(WDM)" entry is selectable and picks the same resources by default; ours allows only the card's one configuration.
Windows 2000 (in QEMU) finds both cards during its own Setup; the INFs work there too.

### Check the HAL first

: Device Manager > Computer must say **Standard PC**. Under the "MPS Uniprocessor PC" HAL
(an XP installed on a machine with an APIC, e.g. QEMU's default CPU) ISA IRQ 5 can't be used and the Sound Blaster
gets Code 12. The board has no APIC, so an XP installed on the board has Standard PC.

## Tested

QEMU, 12 Dec 2026: XP SP3 and 2000 SP4 (`-machine pc,acpi=off -cpu pentium,-apic`, `ne2k_isa` 300h / IRQ 3,
`sb16` 220h / 5 / 1 / 5). Both INFs install without a restart and without asking for files; DHCP address and
`ping 10.0.2.2` work; tada.wav and the logon sound play; both still work after a restart. Details in "Windows 2000 /
XP" in docs/NETWORK.md and docs/AUDIO.md.

Board, 14 Dec 2026 (Windows XP on the Pentium build ck_EXTw, 90 MHz): the installer (INSTALL.CMD from the CD)
installed all three devices; the display driver, the network card and the Sound Blaster all work.

## For developers

| Folder / file | Contents |
|---|---|
| `miniport/`, `display/`, `include/` | the display driver: miniport ARTYSVGA.SYS and display DLL ARTYDISP.DLL (C, MinGW-w64 i686, no Microsoft tools) |
| `artysvga.inf` | its INF |
| `installer/artyinst.c` | ARTYINST.EXE: creates root-enumerated devices with our hardware IDs and installs each INF on them (as `devcon install`) |
| `O486NE.INF`, `O486SB16.INF` | the network card and Sound Blaster INFs |
| `cd/` | INSTALL.CMD, TEST.CMD, AUTORUN.INF |
| `mkiso.sh` | builds the CD |
| `test/` | GDITEST (drawing compared pixel by pixel), BSOD, QEMU scripts, mutant runs |
| `tools/` | pefix.py (PE fix-ups for kernel-mode images), nocmov.py (no P6 instructions: the CPU is a 486 / Pentium) |
| [SPEC.md](SPEC.md) | the display driver's design and test record |

```
make -C drivers/winxp                    # build/drv/winxp/ (with the port E9h debug log)
make -C drivers/winxp bin                # bin/ (board build: DEFS=-DNOLOG) and bin/open486xp.iso
make -C drivers/winxp DEFS="-DBLT_SOFT" B=...   # the CPU model of the blitter (QEMU tests)
```
