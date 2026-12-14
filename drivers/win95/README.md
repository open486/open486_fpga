# Windows 95 drivers

For Windows 95 (OSR2) on the open486 board:

- **Display driver** "Arty 7 SVGA w HW Acceleration": 640x480, 800x600 and 1024x768 in 256 colours or High
  Color (16-bit), with the board's blitter accelerating fills, copies and text. Resolution and colour-depth changes
  take effect at once (no restart). **DirectDraw** (DirectX games): surfaces in the board's 16 MB of video memory,
  hardware page flips, vertical blank and scan line, fills and copies by the blitter - also copies from system
  memory, such as a game's sprites or a frame drawn in system RAM (ARTYDD32.DLL, the driver's 32-bit half;
  docs/DIRECTDRAW.md). Its mini-VDD (ARTYVDD.VXD) hands the screen to full-screen DOS programs and
  repaints the desktop when they return. Our own code.
- **PATCH48K.COM**: lets Windows' own Sound Blaster 16 driver play 48 kHz sound (MP3s at 48 kHz in Winamp)
  instead of resampling it slowly or refusing it.

The sound card, network card, disks and the rest use Windows 95's own drivers; nothing to install for them.

## What's in `bin/`

| File | What it is |
|---|---|
| `open486w95.iso` | **The CD: everything below, ready for the PC's CD-ROM drive** |
| `ARTYSVGA.INF`, `ARTYSVGA.DRV`, `ARTYVDD.VXD`, `ARTYDD32.DLL` | the display driver (on the CD in `DISPLAY\`) |
| `PATCH48K.COM` | the 48 kHz patch (on the CD's top level) |
| `DDTEST.EXE` | the DirectDraw check (on the CD's top level) |

These are the same files as on the board (the build it runs). `make -C drivers/win95 bin` rebuilds all of them.

## 1. Put the CD on the PC

On Linux, with the board's SD card in the computer:
```
sudo tools/sdcard.py add /dev/sdX drivers/win95/bin/open486w95.iso
```
Put the card back, start the PC, press **Ctrl+Alt+Scroll Lock** and pick `open486w95.iso` (docs/CDROM_SETUP.md).
Windows 95 shows the disc as the CD drive, usually **D:**. (A floppy or a network copy works too: copy the
`DISPLAY` folder's four files to an empty folder such as `C:\ARTY`.)

## 2. Install the display driver

1. Right-click the desktop > **Properties** > **Settings** > **Advanced Properties** > **Adapter** > **Change**.
2. **Have Disk** > type `D:\DISPLAY` (or the folder you copied the four files to) > **OK**.
   Use a folder holding only these files: from a folder with other INFs (like the root of C:) Windows may say it
   finds no information.
3. Pick **Arty 7 SVGA w HW Acceleration** > **OK**. Restart when Windows asks.
4. Back in Display > **Settings**: choose **High Color (16 bit)** or **256 Colors**, and the screen area
   (640x480 to 1024x768). Both change at once, without a restart. (16 Colors uses Windows' own VGA driver and
   needs one.)

Check: Display > Settings shows "Arty 7 SVGA w HW Acceleration"; a full-screen DOS box (Alt+Enter) and back
leaves the desktop intact.

**Updating** an installed driver (a newer build): restart in MS-DOS mode (below), copy the new `ARTYSVGA.DRV`,
`ARTYVDD.VXD` and `ARTYDD32.DLL` over the ones in `C:\WINDOWS\SYSTEM`, type `EXIT` to go back to Windows. (A
driver installed before DirectDraw support has no ARTYDD32.DLL: copy it there too, or reinstall from the CD.)

**DirectDraw check**: `DDTEST.EXE` (on the CD; it waits 15 s first, then takes the screen for about a minute) runs the driver's DirectDraw checks -
page flips at the refresh rate, scan line, fills and copies (also from system memory) against the CPU's, the
palette, a colour-depth change - and shows PASS / FAIL per check (also in `C:\DDTEST.LOG`, which also has the speed
of whole-screen copies from system memory, in MB/s). `dxdiag` (DirectX 6) > Display > Test DirectDraw
should show its tests passing with "DirectDraw Acceleration: Enabled".

**Going back to Windows' driver**: Display > Settings > Advanced Properties > Adapter > Change > **Show all
devices** > (Standard display types) > **Standard Display Adapter (VGA)**, restart.

**If Windows starts with a broken screen**: restart, press **F8** when "Starting Windows 95" appears, choose
**Safe mode** (it uses plain VGA), and go back to Windows' driver as above.

## 3. Sound Blaster 16 at 48 kHz (PATCH48K)

Windows 95's SB16 driver accepts sound only up to 45,000 samples per second (a real Sound Blaster 16's limit), so
48 kHz MP3s are resampled by Windows (slow and lower quality) or refused ("Unsupported PCM format"). The board's
sound card plays 48 kHz fine; PATCH48K raises Windows' limit to 48,000. It changes Windows' own file
`C:\WINDOWS\SYSTEM\CSPMAN.DLL`, which Windows keeps open while it runs, so it runs from MS-DOS mode:

1. **Start** > **Shut Down** > **Restart the computer in MS-DOS mode** > Yes.
2. At the `C:\>` prompt type `D:\PATCH48K` (D: = the CD). It shows
   `patched: PCM up to 48000 Hz. Restart Windows.`
3. Type `EXIT` (or restart) to go back to Windows.

Check: Winamp plays a 48 kHz MP3 with the Sound Blaster chosen as the device in its waveOut output settings
(not the wave mapper), with no "Unsupported PCM format".

| Command | Does |
|---|---|
| `PATCH48K` | patch `C:\WINDOWS\SYSTEM\CSPMAN.DLL` |
| `PATCH48K C:\OTHER\CSPMAN.DLL` | patch another copy |
| `PATCH48K /U` | put the original 45,000 limit back |

It checks the file first (Windows 95 OSR2's CSPMAN.DLL, 18,576 bytes, with the exact instruction it changes) and
changes nothing otherwise; running it twice is harmless ("already patched"). Messages and ERRORLEVEL: 0 done (or
already so), 1 cannot open the file (Windows still running, or a wrong path), 2 not the expected file, 3 the write
failed. On Linux, `python3 drivers/win95/sb16/patch_cspman48k.py CSPMAN.DLL [OUT]` makes the same change.

CSPMAN.DLL is Microsoft's file and comes from your own Windows; only the patch tools are here.
Background: docs/AUDIO.md.

## For developers

| Folder / file | Contents |
|---|---|
| `src/artysvga.S` | the display driver (16-bit NE DLL; GNU as, packed by tools/mkne.py) |
| `src/artyvdd.S` | the mini-VDD (32-bit LE VxD; tools/mkle.py) |
| `arty_svga.inf` | the INF (bin/ARTYSVGA.INF is it with CR LF line ends) |
| `sb16/patch48k.S`, `sb16/patch_cspman48k.py` | PATCH48K.COM (16-bit DOS) and its Linux twin |
| `sb16/test_patch48k.sh` | PATCH48K's test under dosbox-x (`make test`) |
| `src/dd16.inc` | the driver's DirectDraw half (escapes, DDHALINFO, the block shared with ARTYDD32) |
| `dd32/artydd32.c`, `dd32/dd32.h` | ARTYDD32.DLL: the DirectDraw HAL callbacks (32-bit C, no C library) |
| `dd32/peshare.py` | marks ARTYDD32.DLL's sections shared: Windows 95 then loads it in the shared arena |
| `test/vgatest.S` | VGATEST.COM: mode 13h colour bands, then text mode (screen hand-over test) |
| `test/dd/modesw.c`, `test/dd/ddtest.c` | MODESW.EXE (mode changes, flips, blits), DDTEST.EXE (all DirectDraw checks) |
| `mkiso.sh` | builds the CD |

```
make -C drivers/win95           # build/drv/own/: ARTYSVGA.DRV, ARTYVDD.VXD, ARTYDD32.DLL, VGATEST.COM, PATCH48K.COM,
                                #                 MODESW.EXE, DDTEST.EXE
make -C drivers/win95 bin       # bin/ and bin/open486w95.iso
make -C drivers/win95 test      # PATCH48K under dosbox-x
```
`ASDEFS="--defsym NOLOG=1"` drops the drivers' port E9h debug log (QEMU `-debugcon`; the board ignores it).
`ASDEFS="--defsym DD_FAKEBLT=1"` (QEMU, which has no blitter): DirectDraw is told about blits anyway and ARTYDD32
does them with the CPU - tests the HAL's Blt path.
More: docs/PORTING.md ("Windows 95 display"), docs/KNOWN_ISSUES.md.
