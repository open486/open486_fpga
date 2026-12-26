# open486: a 486 PC on an Arty A7

A complete 486-class PC on a single FPGA board: the Digilent **Arty A7-100T** (Xilinx Artix-7). Everything a PC is
made of is designed here: the CPU with its x87 FPU and caches, the chipset, the graphics card with 2D acceleration,
sound, network, hard disk, CD-ROM and floppy drives and USB input. The firmware (system BIOS with Setup, VGA BIOS) and the
Windows display drivers are written here too.

The CPU is **core 3**, an 8-stage pipelined x86 core running at **100 MHz** on the board. The PC boots MS-DOS and
FreeDOS and runs **Windows 95 OSR2** and **Windows 98 SE** with 16-bit colour up to 1024x768, DirectDraw, Sound
Blaster sound with FM music and CD audio, networking, a CD-ROM drive, a floppy drive, and a USB keyboard, mouse and
gamepad.
Windows 2000 / XP run on the optional Pentium build. All of it is our own design except one open-source
third-party core: the DDR3 controller (LiteDRAM). See [Notices](#notices-and-third-party-components).

## Where it started: ao486

This project began as a port of **[ao486](https://github.com/alfikpl/ao486) by Aleksander Osman**, the open-source
486-compatible PC system-on-chip (BSD licence, 2014). Its first board build, on 12 November 2026, ran ao486's CPU,
chipset and VGA on the Arty A7-100T, with the Bochs BIOS and the LGPL VGA BIOS that ao486 used.

That working ao486 PC was the starting point and the reference for everything after it. Each part was replaced
by a design of our own, one at a time, and checked against how ao486 behaved, until the last of it was removed on
1 December 2026 (`docs/AO486_REMOVAL.md` lists what replaced what). The CPU, chipset, graphics, firmware and
drivers in this repository are our own, but the project would not have started without ao486.

Three parts still derive from ao486's code and keep its BSD licence
([LICENSES/ao486-BSD.txt](LICENSES/ao486-BSD.txt), [NOTICE](NOTICE)):

- the VGA display pipeline: `hw/rtl/port/vga_render.v` follows ao486's `vga.v`;
- the CPU's memory-unit interfaces: the `hw/rtl/cpu` units began as drop-in replacements for ao486's;
- the 8042 keyboard controller's scan-code translation table (`hw/rtl/port/kbc8042.v`).

Our thanks to Aleksander Osman for making ao486 open.

## The PC at a glance

| | |
|---|---|
| CPU | **Core 3**: 8-stage pipelined 486-class x86 core, **100 MHz**, with its x87 FPU on the same clock; 16 KB instruction + 16 KB data L1 caches, 256 KB L2. Optional Pentium personality (`CPU586`: CMPXCHG8B, RDTSC, MSRs, CR4, CPUID family 5) for Windows 2000 / XP |
| Memory | 128 MB of system RAM and 16 MB of video memory, in the board's DDR3L |
| Video | VGA (text and graphics modes) plus linear SVGA modes 640x480, 800x600, 1024x768 at 8 / 16 bpp (VBE in the VGA BIOS); 2D blitter (fills, copies, copies from system memory, text), hardware cursor, page flipping and scan-line status for DirectDraw |
| Sound | Sound Blaster 16 (DSP 4.05, mixer, 8- and 16-bit DMA) with an OPL3 FM synthesizer and MPU-401; CD audio in the mix; output to an I2S DAC (Pmod I2S2 or a PCM5102A board) or sigma-delta pins |
| Disk | IDE hard disk on an SD card (4-bit bus, 25 MHz) |
| CD-ROM | ATAPI CD-ROM drive whose discs are `.iso` or `.cue` + `.bin` images in a FAT32 partition on the same SD card; disc chosen in Setup or from a hot-key menu at any time; bootable discs; CD audio tracks play |
| Floppy | Drive A:, whose disks are `.img` / `.ima` images (160 KB to 2.88 MB) in the same partition, writable, changed in Setup or the hot-key menu; bootable; the BIOS serves it to DOS, a floppy controller of our own (82077AA-like) to Windows 95 |
| Network | NE2000-compatible card on the board's 10/100 Ethernet PHY |
| Input | USB keyboard, mouse and gamepad (two low-speed host ports, either device in either port), seen by the PC as PS/2 devices and a game port |
| Firmware | Our system BIOS with a Setup screen (settings kept in the SPI flash), a boot menu (F11), CD and floppy boot; our VGA BIOS |
| Console | USB-UART at 115200 8N1 for BIOS diagnostics, driver logs and a sampling profiler |

### Speed (100 MHz, the board)

| Test | Score |
|---|---|
| TOPBENCH | 471 |
| 3DBench 1.0c | 95.6 fps |
| Doom, Phil's Computer Lab DOS Benchmark Pack, maximum detail | 50.4 fps |
| Quake 1.06, `timedemo demo1`, 320x200 | 17.0 fps |
| PC Player, 320x200 | 22.8 fps |
| CrystalMark Retro 2.1.0 (Windows 95 OSR2, 1024x768x16) | All 20, CPU 54 |

All results, with how they were measured: [docs/PERFORMANCE.md](docs/PERFORMANCE.md).

## Modules

### CPU (`hw/rtl/cpu`, `hw/rtl/fpu3`)
- **Core 3** (`cpu/core3/`): an 8-stage x86 pipeline with at most 12 logic levels per stage - fetch, decode,
  address generation, memory, execute and commit (`c3_*.v`); microcode for the system instructions; real, protected
  and virtual-8086 modes, paging, the 486 instruction set; branch prediction; its own memory unit with a store
  queue, TLB and page walker (`c3_mem.v`, `c3_dmem.v`) (`docs/CORE3_PIPELINE.md`, build log `docs/CORE3_BUILD.md`,
  `docs/CPU_DIFFERENCES.md`).
- **x87 FPU** (`fpu3/`, `fpu3n*.v`): 80-bit add, multiply (DSP blocks), divide and square root (radix-4 SRT), the
  transcendental functions in microcode; runs on the CPU clock (`docs/CORE3_FPU.md`).
- **Core 2** (`cpu/core2/`), the previous core (a staged, microcoded design at 58.8 MHz), stays in the tree as the
  reference: a build without `CORE3` uses it (`docs/CORE2_DESIGN.md`). [open486.com/architecture](https://open486.com/architecture)
  draws core 2 and its FPU as a block diagram.

### Chipset (`hw/rtl/port`, `hw/rtl/top`)
- `pc_soc.v`: the system; `arty_pc_top.v`: clocks, pins and LEDs for the Arty.
- `mem_map.v`: the memory map onto DDR3, and the arbiter for CPU, DMA and blitter (`avm_dma_arb.v`).
- `ddr3_bridge.v`: the L2 cache, write combining and the display's read port, in front of the DDR3 controller:
  LiteDRAM (`third_party/litedram`), started and read-levelled by our own `ddr3_lite_init.v` (no soft CPU) and
  attached through `ddr3_lite_app.v` (`docs/DDR3.md`).
- `pic8259.v` (two 8259s), `pit8254.v` (timer and speaker), `rtc146818.v` (clock and CMOS RAM),
  `kbc8042.v` (keyboard controller, A20, reset), `dma8237.v` (two 8237s and the page registers)
  (`docs/AO486_REMOVAL.md`).
- `boot_loader.v` / `boot_config.v`: copy the BIOS from the configuration flash and set the machine up at power-on;
  `flash_nv.v`: Setup's settings in the SPI flash.

### Video
- **VGA** (`vga_core.v`, `vga_render.v`, `vga_ports.v`): registers, planar memory in DDR3, CRTC timing, text and
  graphics rendering (`docs/VGA_OWN.md`).
- **SVGA** (`asvga.v`, `svga_scanout.v`): linear frame buffer modes at standard pixel clocks, a hardware cursor,
  page flipping at vertical blank, and per-mode picture position for capture adapters.
- **2D blitter** (`blt2d.v`): solid fills, copies within video memory and from paged system memory, mono-to-colour
  expansion for text (`docs/ACCEL_2D.md`, `docs/DIRECTDRAW.md`).

### Sound, network, disk, CD-ROM, input
- `sb16.v` + `opl3.v`: Sound Blaster 16 and OPL3, our own implementations; I2S or sigma-delta output
  (`docs/AUDIO.md`).
- `ne2000.v`: NE2000 (DP8390 register set) on the MII PHY (`docs/NETWORK.md`).
- `ide_sd.v` + `sd_host.v`: an ATA hard disk and an ATAPI CD-ROM drive on the SD card, with read-ahead; the drive
  plays CD audio tracks into the Sound Blaster's mixer (`docs/IDE_SD.md`, `docs/CDROM_SETUP.md`,
  `docs/CDROM_AUDIO.md`).
- `fdc.v`: the floppy controller, with IRQ 6 and DMA channel 2; `ide_sd.v` moves its blocks to and from the disk images
  (`docs/FLOPPY.md`).
- `usb_keyboard.v`, `usb_mouse.v`, `ps2_device.v`, `gameport.v`: USB HID devices turned into PS/2 keyboard /
  mouse and a game port joystick (`docs/GAMEPAD.md`), on our own low-speed USB HID host (`usbh_*.v`).
- `uart_rx.v` / `uart_tx.v`, `debug_monitor.v`, `dbg_snap.v`: the console, debug output and a register snapshot
  button.

### Firmware (`bios/`)
- `bios/sys`: the system BIOS - POST, INT 10h-1Ah services, disk, floppy images, CD-ROM (El Torito boot, `.iso` and
  `.cue` / `.bin` discs found on the card), keyboard, mouse, clock, a Setup screen and a boot menu (`docs/SYS_BIOS.md`).
- `bios/vga`: the VGA BIOS - the standard text and graphics modes, fonts, VBE modes, INT 10h
  (`docs/VGA_BIOS_IMPL.md`).

### Drivers (`drivers/`)
- **Windows 95 / 98** (`drivers/win95`): `ARTYSVGA.DRV`, the display driver "Arty 7 SVGA w HW Acceleration" - SVGA
  modes, blitter-accelerated drawing and text, hardware cursor; `ARTYDD32.DLL`, its DirectDraw driver (page flips,
  blits, video-memory surfaces); `ARTYVDD.VXD`, the mini-VDD. Written in GNU as / C and linked into NE / LE files by
  `tools/mkne.py` and `tools/mkle.py`. Prebuilt, with a CD image: `drivers/win95/bin`.
- **Windows 2000 / XP** (`drivers/winxp`): a display driver of our own, INFs for the NE2000 and Sound Blaster 16, and
  an installer for all three. Prebuilt, with a CD image: `drivers/winxp/bin`.
- How to install them: [drivers/README.md](drivers/README.md).

### Simulation and tools (`sim/`, `tools/`)
- Unit testbenches for most modules (Verilator / Icarus), and whole-SoC simulations that boot the BIOS, DOS and
  Windows 95 from a disk image (`sim/pc_soc`, `sim/sysbios`).
- Lockstep testing against QEMU: directed and generated x86 programs run on the core and in QEMU, compared
  instruction by instruction (`tools/lockstep`, `tools/core3/reg_par.sh`).
- `tools/sdcard.py`: prepares the SD card (hard disk image, CDROMS partition, adding discs and floppy
  images).
- Build scripts: `hw/scripts/build_pc.tcl` (Vivado, non-project), `flash_bitstream.tcl`, `flash_bios.tcl`,
  `program.tcl`. The source list is `hw/rtl/pc_soc.f`.

## Building

Requirements: Vivado 2025.2, GNU binutils (`as`, `ld` for i386), Python 3; Verilator and Icarus Verilog for the
simulations; mingw-w64 (i686) for the Windows drivers.

    make -C bios/sys && make -C bios/vga        # BIOS images -> build/rom/sys, build/rom/vga
    make -C sim/pc_soc image ROM=bios           # build/rom.hex and build/cfg.hex for the bitstream
    mkdir -p build/pc && cd build/pc && \
      BUILD=release PLACE_DIRECTIVE=ExtraTimingOpt PLACE_OVER=0.05 \
      DEFINES='CORE3 FPU3N SYS100 DDR1CLK AUDIO_I2S I2S_XSMT CD_AUDIO FLOPPY FDC EXTBOARD UART_KBD DBGMON_LITE' \
      vivado -mode batch -source ../../hw/scripts/build_pc.tcl
                                                # -> build/pc/arty_pc.bit (the defines - clock, Pentium, audio
                                                #    output, pin set - are listed in the script's header)
    vivado -mode batch -source hw/scripts/flash_bios.tcl -tclargs build/pc/arty_pc.bit
                                                # bitstream at 0 and the BIOS at 12 MB of the configuration flash
    make -C drivers/win95 bin                   # drivers and their CD image -> drivers/win95/bin

**100 MHz is tight.** The FPGA is nearly full, so whether a build meets timing depends on the placement, and the bitstream is
only written when it does. If yours misses, try `PLACE_OVER` 0.1, 0.15 and 0.2, or repair a near miss with the
`hw/scripts/repair_*.tcl` scripts, as was done for the build on our board. `docs/CORE3_BUILD.md` lists the settings that
met timing and how the repair works. `SYS90` in place of
`SYS100 DDR1CLK` asks for 90 MHz, which leaves more room (these sources have not been built that way yet).

`EXTBOARD` selects the pins of the VGA + USB + SD extension board; without it the build uses Pmods (Pmod VGA on
JB + JC, Pmod MicroSD on JA, USB on JD). Board wiring is described in `hw/constraints/*.xdc` and
`docs/PORTING.md`; open work is in `docs/TASKS.md`, known problems in `docs/KNOWN_ISSUES.md`.

## Notices and third-party components

This project is licensed under the **Apache License 2.0** ([LICENSE](LICENSE)). [NOTICE](NOTICE) carries the
project's attribution notice, which redistributions must keep (Apache 2.0 section 4(d)), and lists the
third-party components and their licences. In summary:

| Component | Where | Licence |
|---|---|---|
| **ao486** by Aleksander Osman - parts of the design derive from it: the VGA display pipeline (`vga_render.v`), the CPU memory-unit interfaces, the 8042's scan-code table. ao486 itself is not part of the repository | in-tree | BSD ([LICENSES/ao486-BSD.txt](LICENSES/ao486-BSD.txt)) |
| **VGA BIOS fonts** - Modern DOS 8x16 (Jayvee Enaguas, via PC Face) and font8x8 (Daniel Hepper, from IBM's public-domain VGA fonts) | `bios/vga/fonts/` (source in each file's header) | CC0 / public domain |
| **LiteDRAM** DDR3 controller by Enjoy-Digital (generated with LiteX, Enjoy-Digital, and Migen, M-Labs) - the Arty's DDR3L through the A7DDRPHY, no CPU | `third_party/litedram` (how it was generated: [OPEN486.md](third_party/litedram/OPEN486.md)) | BSD 2-Clause ([LiteDRAM](third_party/litedram/LICENSE.litedram), [LiteX](third_party/litedram/LICENSE.litex), [Migen](third_party/litedram/LICENSE.migen)) |

The Xilinx MIG is no longer used: the board build has run on LiteDRAM since December 2026. A build without
`DDR3_LITE` still generates the MIG from `hw/ip/mig_ddr3.prj` (Vivado's IP licence; nothing of it is stored here).

Not part of the repository, used only to run some tests: Nuked-OPL3 (`sim/opl3`'s reference model) and QEMU with
SeaBIOS / SeaVGABIOS (`bios/vga/test/ref/qemu_sea.txt` holds register dumps from it - data only, no code).
