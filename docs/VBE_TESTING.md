# Testing VBE (VESA BIOS Extensions)

How to check the VGA BIOS's VBE 2.0 functions (`bios/vga/vbe.S`, docs/VGA_BIOS_IMPL.md 8.5) and the ASVGA hardware
under them: in simulation, in QEMU and on the board. Results go at the end of this file.

## What is being tested

| Function | What it does here | Hardware it needs |
|---|---|---|
| 4F00h | controller information: "VESA", version 0200h, video memory (ASVGA register 10), strings, mode list | - |
| 4F01h | mode information: 101h / 103h / 105h (8 bpp), 111h / 114h / 117h (16 bpp, 5:6:5); window A at A000h (64 KB / 64 KB), linear framebuffer at E0000000h | - |
| 4F02h / 4F03h | set / get mode; bit 14 = linear framebuffer only (window off), bit 15 = keep memory | - |
| 4F05h | window A bank, and the far WinFuncPtr; fails (034Fh) in a linear mode | H1 (bank window) |
| 4F06h | logical line length (rounded up to 16 bytes) | - |
| 4F07h | display start; BL=80h waits for the vertical retrace (page flipping); 16-byte start steps | H2 (SVGA retrace in 3DAh) for BL=80h |
| 4F08h | DAC width 6 / 8 bits | - |
| 4F09h | palette set / get; BL=80h at the retrace; get at 8 bits answers 024Fh without H3 | H3 (8-bit DAC read-back) for get at 8 bits |

ASVGA register 28h (read only) lists the optional hardware: bit 0 H1, bit 1 H2, bit 2 H3. It reads 0007h on G7
and later bitstreams; G6 (H1 + H2, no register 28h) and older read 0000h, so on G6 the register says "no" for H1 and
H2 even though both work - VBETEST's window and retrace results show them.

## 1. Simulation (pc_soc, Verilator)

    make -C bios/vga vbetest                    # build/rom/vga/vbedump_rom.bin, vbedump_disk.img
    make -C sim/vgabios run TEST=vbedump        # the whole pc_soc with our VGA BIOS; frames captured at SHOT lines

`bios/vga/test/vbedump.S` calls every function, dumps the ASVGA registers and the BDA after each mode set,
checks the clear, writes through the window and reads through the linear framebuffer, and captures frames.
Compare against QEMU / SeaVGABIOS with `make -C sim/vgabios cmp REF=...` (differences by design are listed in
VGA_BIOS_IMPL.md 8.5). This is the place to test RTL changes (H1-H3, the scanout) before a bitstream exists.

## 2. QEMU

    make -C bios/vga                                       # build/rom/vga/vgabios.bin
    python3 tools/vgabios_qemu.py own OUTDIR --disk build/rom/vga/vbedump_disk.img
    make -C tools/vbetest qemu                             # VBETEST under a DOS stand-in -> build/vbetest/qemu/dump.txt

QEMU's std VGA has the same register interface (1CEh / 1CFh) but no H1-H3 of ours: its 3DAh toggles on every read,
so VBETEST's retrace and flip-rate checks fail there by design (thousands per second, or 0 ticks), and 8-bit
palette get answers 024Fh. Everything else must pass.

## 3. The board: VBETEST.COM

    make -C tools/vbetest                       # build/vbetest/VBETEST.COM

Copy it to the SD card (e.g. `C:\PROGRAMS`) and run it from **plain DOS**: Start > Shut Down > "Restart in MS-DOS
mode", or boot to DOS without EMM386. In V86 mode (EMM386, a Windows DOS box) the linear framebuffer checks are
skipped.

    VBETEST              5 s per picture, or a key; Esc stops
    VBETEST /A           1 s per picture
    VBETEST > VBE.TXT    keep the results

The results are printed at the end and also go out live on the debug UART (port 8888h, the board's USB serial
port at 115200, between the heartbeat lines): `cat /dev/ttyUSB1` on the PC records them.

What it does:
- 4F00h and every 4F01h, printed; ASVGA registers 0 (ID), 10 (memory) and 28h (H1 / H2 / H3).
- Each 8- and 16-bit mode, **banked**: 4F02h, 4F03h, rising edges of 3DAh bit 3 in one second (the refresh rate,
  H2), a picture drawn through window A with 4F05h (H1), read back through the window and through the linear
  framebuffer (both views of the same memory must agree).
- The same mode, **linear** (bit 14): 4F05h must fail, a mirrored picture drawn and read back through the linear
  framebuffer.
- **Page flip** in 101h: pictures at line 0 and line 480, 4F07h set / get, eight slow flips (~0.5 s apart), then 120
  flips with BL=80h - one per frame at the retrace, so about 60 per second.
- **DAC** in 101h: 4F08h to 8 bits, 4F09h set entries 16-19 and read them back (H3), then the same at 6 bits.

What to see on the screen:
- 8 bpp: colour bars from the default palette (24 hues, three brightness bands top to bottom); 16 bpp: red rising
  left to right, blue falling, green rising top to bottom. A white border on all four edges and a white diagonal from
  the top-left. Missing edges, a shifted or wrapped picture, stripes or a repeated band mean a wrong line length,
  start address or bank.
- The linear picture is the mirror image (bars reversed, the diagonal from the top-right).
- Page flip: the two pictures alternate cleanly, each whole, no tearing line.

Expected results (a pass is `done: 0 failure(s)`):

| Line | Expected |
|---|---|
| `retrace/s` | the refresh rate (60); `blank/s` about (lines + blanking) x 60 |
| window / linear read back | `OK` in every mode, `bank errors 0` |
| `4F05h (must fail)` | `ax=034F` |
| `4F07h ... get` | `cx 0 dx 480` |
| `flips/s` | the refresh rate (60) |
| 8-bit 4F09h get | the values set (`0000FF 00FF00 FF0000 80C0FF OK`, printed R G B) with H3 (G7 on) and the BIOS that checks register 28h; `ax=024F` (not supported) otherwise - not a failure |
| 6-bit 4F09h get | `00003F 003F00 3F0000 20303F OK` |

## 4. Other programs

- Plain-DOS VESA programs (games with a VESA option, image viewers) are the next step after VBETEST.
- **Do not use SciTech Display Doctor / UniVBE.** On our board it identifies the hardware as a "WinBond W9970CF with
  1 MB" and replaces our VBE with its own driver for that chip (modes we do not have, banked only, 1 MB, no linear
  framebuffer). Its tests then program registers we do not have: the installer hung the machine (CPU in a tight
  ring-0 loop, interrupts off) and a mode test ended in a fatal exception 0Dh in VFLATD (6 Dec 2026, G6). Its
  "Before" column read our BIOS correctly (VBE 2.0, 6 modes, linear framebuffer at 3584 MB = E0000000h).
  Uninstall it, and check that AUTOEXEC.BAT and SYSTEM.INI have no UNIVBE / SciTech lines left.

## Results

| Date | Bitstream | VGA BIOS | Where | Result |
|---|---|---|---|---|
| 6 Dec 2026 | G7 sources | v0.2 + register 28h check | QEMU (`make -C tools/vbetest qemu`) | all read-backs OK, 4F05h / 4F07h get / 6-bit palette OK, 8-bit get 024Fh; retrace and flip rate fail (QEMU's 3DAh, by design) |
| 6 Dec 2026 | G6 (flash; register 28h reads 0000h) | v0.2 (flash, 5 Dec) | board, plain DOS | **0 failures**: every mode's window and linear pictures read back OK, bank errors 0; retrace 60/s (59 in 111h); 4F05h fails in linear modes; 4F07h get 0 / 480; 120 flips in 36 ticks = 60/s; 8-bit palette get 024Fh (no H3 on G6); 6-bit palette OK |
| 6 Dec 2026 | G9 (JTAG; register 28h 0007h) | v0.2 + register 28h check (flash, 6 Dec; system BIOS half unchanged) | board, plain DOS (`/A`) | **0 failures**: as G6, and the 8-bit palette get returns the values set (`0000FF 00FF00 FF0000 80C0FF`): H3 works; retrace 59-60/s, 120 flips in 36 ticks = 60/s |
| 6 Dec 2026 | G10 (JTAG; G9 + FPU items) | same | board, plain DOS (`/A`) | **0 failures**, identical to G9 |
| 9 Dec 2026 | C3r1 (JTAG; core 3, no DEBUG_SNAP) | v0.2 + full video memory clear (vbeclr 4826d60, flashed 9 Dec; system BIOS half unchanged) | board, PC Player benchmark 640x480 VESA | status bars clean. Before (v0.2, visible-frame clear only): junk behind both bars - the benchmark flips pages and relies on the mode set clearing the other page |
