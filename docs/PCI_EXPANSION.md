# PCI: an internal host bridge, and a slot board on the Arty's shield header

Plan (11 Dec 2026), not built. A PCI bus for the PC, in three parts:

1. **Inside the FPGA:** a PCI host bridge (configuration space), with the IDE controller shown as an Intel 82371SB
   (PIIX3) IDE function, including bus-master DMA.
2. **A link** from the Arty's shield header to an expansion board.
3. **The expansion board:** a small FPGA as the PCI bus host, with 2-4 real PCI slots for cards. This adds features
   beyond what fits in the XC7A100T (96.9 % of slices are used at 90 MHz).

Part 1 is useful on its own, for Windows 2000 / XP (see "Why now") and for DMA disk transfers in all Windows
versions. Parts 2-3 reuse everything part 1 builds: the configuration mechanism, the BIOS's PCI support, the address
windows, interrupt routing and bus mastering.

## Why now

- **Windows 2000 / XP and the IDE controller.** NT 5's ATAPI driver is known to work with PCI IDE: in QEMU with
  core 3's planned Pentium identity (core3-work/runs/pentium_spec.md, B0), Windows 2000 SP4 installed on a PIIX3.
  On QEMU's ISA-only machine (legacy IDE at 1F0h only, like our board), setup either stopped with STOP 7B
  INACCESSIBLE_BOOT_DEVICE or hung at "Setup is starting Windows 2000". That machine model is rarely used, so this is
  not proof. B1 (simulating NTLDR / NTDETECT and the setup kernel on our design) settles it. If NT does not find our
  legacy IDE, part 1 becomes required for 2000 / XP. If it does, part 1 is a speed-up.
- **DMA disk:** Windows 98 / 2000 / XP would use the PIIX bus-master driver. Sector data then moves without the CPU
  copying every word (today ide_sd is PIO only).
- **Expansion:** with the chip almost full, new features can come as PCI cards instead of new RTL.

## Part 1: the host bridge and the PIIX3 IDE function (inside the FPGA)

Behind the same build-define rule as the clocks and `CPU586`: **`PCI`** on its own adds the bus. Without it, the
build is exactly today's (an ISA-only PC, the same RTL).

- **Configuration mechanism #1:** CF8h (address, dword) and CFCh-CFFh (data), decoded in pc_soc next to the other
  ports. Bus 0 only; type 1 cycles go to the link in part 2.
- **Devices on bus 0, with fixed configuration headers (registers in LUTs / small ROM):**

  | Dev.fn | Device | IDs | Notes |
  |---|---|---|---|
  | 00.0 | host bridge | 8086:1237 (i440FX) | Windows' known-good pairing with the PIIX3. Only the registers the OS reads (the PAM / SMRAM ones read as fixed). |
  | 01.0 | PCI-to-ISA bridge | 8086:7000 (PIIX3) | PIRQ route registers 60h-63h (PIRQA-D -> ISA IRQ), the top-of-memory register. |
  | 01.1 | IDE | 8086:7010 (PIIX3 IDE) | Compatibility mode (programming interface 80h): the legacy ports 1F0h/3F6h and 170h/376h, IRQ 14/15, so ide_sd, DOS and the BIOS do not change. BAR4 = the bus-master registers (16 bytes of I/O). IDE timing registers 40h-43h: stored and ignored. |

- **Bus-master IDE (the largest piece):** the BMIDE command / status / PRD pointer registers. The engine walks the
  physical region descriptor table in memory and moves sector data between ide_sd's sector buffer and DDR through a
  new master on avm_dma_arb (a burst master, unlike the 8237's byte and word masters). The ATA side needs READ DMA
  (C8h), WRITE DMA (CAh) and the UDMA / multiword DMA modes in IDENTIFY. The data still comes from the SD card at the
  card's speed: the gain is CPU time, not raw throughput.
- **Cache coherence (to check first):** DMA masters today go to memory behind the CPU's caches. Bus-master *writes*
  (a disk read into RAM) must not leave stale lines in the L1 / L2. Either invalidate the lines (a snoop port on the
  caches), or show that the existing ISA DMA path already does this. Whichever way, part 2's card bus mastering
  needs the same thing.
- **Size (rough):** configuration space ~200-300 LUTs; BMIDE engine ~600-900 LUTs. Tight at 96.9 % slices together
  with `CPU586` (~250 LUTs). The 90 MHz rule applies (merge only with WNS >= 0).

### The BIOS (part 1)

- **PCI BIOS 2.1:** INT 1Ah B101h-B10Eh (installation check, find device / class, configuration reads / writes),
  and the BIOS32 service directory (`_32_` header) with the 32-bit PCI entry point that Windows 9x uses.
- **POST:** enumerate bus 0 (later the link's buses); assign BARs from an I/O window and a memory window; program
  PIRQ routing; set the IDE function's bus-master bit.
- **A `$PIR` interrupt routing table:** Windows 98 and NT's HAL read it.
- **Option ROMs (part 2):** a card's expansion ROM copied into C8000h-DFFFFh and run, as the VGA BIOS is today.
- **Windows 98 on an existing install:** a new "PCI bus" and a different IDE controller appear as new hardware. Test
  on a copy of the Win98 card image first, and document the change (it may want the Win98 CD's PIIX driver).

## Part 2: the link (Arty shield header <-> the expansion board)

A full PCI bus needs ~55-65 signals at 33 MHz on one shared bus: 32 address / data and 4 byte enables, plus parity;
FRAME#, IRDY#, TRDY#, DEVSEL#, STOP#, PERR#, SERR#, RST#; per slot a clock and REQ# / GNT#; INTA-D#. The Arty has no
header with that many pins, so the PCI bus lives on the expansion board, and the Arty talks to it over a narrow
source-synchronous link.

### Pins (Arty A7-100T, from the board's master XDC)

| Group | Pins | Bank | Notes |
|---|---|---|---|
| ChipKit outer digital IO0-IO13 | 14 | 14 | IO5 / IO6 / IO8 SRCC, IO12 / IO13 MRCC (clock-capable). IO0 / IO1 are audio today; free once audio moves to I2S on Pmod JA. |
| ChipKit inner digital IO26-IO41 | 16 | 14 | IO32 / IO33 MRCC, IO35 SRCC |
| I2C SCL / SDA, IOA | 3 | 14 | pull-ups on SCL / SDA: sideband only |
| A0-A5 as digital | 6 | 35 | via the analog front-end's resistor network: slow, sideband only |
| A6-A11 as digital | 6 | 35 | |
| SPI header (MISO, MOSI, SCK, SS) | 4 | 35 | |

Bank 14 alone has 33 pins; the link's fast signals stay in bank 14. **To check on the schematic before the board
design:** any series resistors or ESD parts on the shield nets (they limit the link's clock rate), and the shield's
3.3 V / 5 V header pins' current budget.

### Link (draft)

- **Two one-way channels**, each 8 data bits at double data rate, plus a forwarded clock and a frame / valid bit: 10
  pins each, 20 in all. At 100 MHz that is 200 MB/s each way, above PCI's 133 MB/s peak.
- **Sideband (4-6 pins):**
  - the bridge's interrupt summary (PIRQA-D as levels, or one line plus a status read);
  - link reset;
  - "bridge present".
- **Packets:**
  - Arty -> bridge: configuration read / write (bus, dev, fn, reg), I/O read / write, memory read / write (1-4
    bytes, or a burst for writes);
  - bridge -> Arty: read completions, and bus-master requests from cards (read / write DDR, bursts);
  - Arty -> bridge: bus-master read data.
- **Latency:** a CPU read of a card register is a round trip: a few hundred ns plus the card's PCI target latency.
  That is normal for PCI. Posted writes (write and go on) keep frame-buffer writes (e.g. to a Voodoo) streaming.
- **On the Arty:** the link controller (~400-600 LUTs) behind the host bridge from part 1. Addresses decode like
  this: bus 0's own devices stay inside; other buses and the PCI memory / I/O windows go to the link; interrupts go
  to the PIC through the PIRQ routing.

## Part 3: the expansion board

- **Bridge FPGA:** a TQFP-144 part, hand-solderable (see P2; leaning: MachXO2-4000HC, internal flash - no
  configuration chip). It holds:
  - the PCI host: master and target, the arbiter, configuration cycles with IDSEL;
  - per-slot 33 MHz clocks;
  - reset;
  - the interrupt summary.
- **Slots:** 2-4 32-bit PCI connectors (universal keyed, 3.3 V signalling).
  - IDSEL to AD16+n through resistors.
  - INTA-D rotated per slot.
  - REQ# / GNT# pairs.
  - Clock traces of matched length.
- **5 V cards:** many late-90s cards (some 3dfx Voodoo / Voodoo2) are 5 V-keyed. The bridge signals at 3.3 V, so
  universal cards work directly. 5 V-only cards need bus switches (e.g. SN74CB3T-class) clamping the bus to 3.3 V.
  Decide per target card list.
- **Power:**
  - an ATX connector for +3.3 V, +5 V, +12 V and -12 V (PCI allows up to 25 W per slot);
  - a common ground with the Arty;
  - the Arty is never powered from the board's rails.
- **Also on the board, later:** the SD card, USB and the other Pmod functions. This frees Pmods for I2S and Wi-Fi.
  It is the "extension board" that arty_audio.xdc and TASKS #33 (Wi-Fi) already mention.

### Cards worth targeting, in order

1. **3dfx Voodoo / Voodoo2 (target-only, no bus mastering):** Glide Quake / Quake 2 / Unreal on a 90 MHz 486-class
   CPU. It exercises memory-window writes and the BIOS's BAR assignment. No option ROM, no DMA. The best first card.
2. **A PCI NIC** (e.g. an RTL8139 or a 3Com 3C905): bus mastering into DDR, interrupts.
3. **A USB 1.1 controller (UHCI / OHCI):** USB devices in Windows 98 and up.
4. **A sound card** (e.g. an ES1371 / SB PCI 128): bus mastering, PIRQ sharing.
5. **An IDE / SATA controller with its option ROM:** real disks.

## Order

1. **B1 first** (the CPU586 plan): does NT find the legacy IDE? That sets part 1's priority.
2. **Part 1:**
   1. the configuration space, the three headers and the BIOS's PCI BIOS / `$PIR` (no DMA yet);
   2. Windows 98 sees "PCI bus" + "Intel 82371SB" in PIO mode;
   3. then BMIDE and coherence;
   4. then Windows 98 / 2000 / XP with DMA.
3. **Part 2 on dev boards:** the link between the Arty and a spare FPGA board (loopback, then a "fake PCI device"
   in the bridge FPGA). Every packet type is checked in sim with a bridge model first.
4. **Part 3:**
   1. board design and bring-up with one card (a Voodoo);
   2. then bus-master cards.

## Open decisions

- **P1** the build define's name (`PCI`) and whether part 1's BMIDE is in the first step or the second.
- **P2** the bridge FPGA. **Leaning (user, 11 Dec): Lattice MachXO2-4000HC (LCMXO2-4000HC-4TG144C)** for price
  (~$8 on eBay; publish a distributor part in the BOM, not eBay) and its internal configuration flash. Users get a
  `.jed` file and never need Lattice's tools: they load it with a cheap FT232H / FT2232H JTAG adapter and
  openFPGALoader, or (planned) **the Arty programs it** over the MachXO2's I2C / SPI configuration port wired into the
  link. To check in the datasheet for the -4 speed grade:
  - the PCI I/O timing (Tval / Tsu at 33 MHz) and the 3.3 V clamp requirements;
  - the link rate the DDR I/O allows (maybe 50-66 MHz DDR instead of 100 MHz).
  Room: 4,320 LUTs, ~92 Kb of block RAM - enough for the PCI host, arbiter, link and buffers, likely not also the
  SD / USB takeover (P5).
  The user wants low cost and a hand-solderable TQFP package. Spartan-7 and ECP5 are BGA
  only, so they are out. Candidates (all TQFP / LQFP-144, 0.5 mm pitch; the bridge needs ~80-90 I/O, ~1.5-3k LUTs, a
  few BRAMs, 3.3 V I/O, 33 MHz PCI timing, and DDR I/O for the link):
  - **Spartan-6 XC6SLX9-TQG144** (~$39, too expensive for others to build): 102 I/O, 5,720 LUT6, 32 BRAM. Officially supports the PCI I/O standard.
    Tools: ISE 14.7 (legacy).
  - **iCE40HX4K-TQ144** (lowest cost, ~$6-8): 107 I/O, 3,520 LUT4 (about 7,700 with yosys / nextpnr), less PCI
    timing margin. Open tools.
  - **MachXO2-4000HC-TQFP144:** 114 I/O, 4,320 LUTs, internal configuration flash (no SPI flash, instant-on).
    Tools: Diamond.
  - **Gowin GW1N (LQFP-144):** cheapest; less documented, and the tools are less mature.
  - None of these is 5 V tolerant: 5 V-only cards still need bus switches (P3).
- **P3** slot count (2 or 4) and whether 5 V-only cards are supported (bus switches).
- **P4** the link's width / rate after the schematic check (8-bit DDR at 100 MHz each way is the starting point).
- **P5** whether the expansion board also takes over SD / USB (frees Pmods), and when.
- **P6** the target card list (it decides 5 V support and which BIOS features come first: option ROMs, bus
  mastering).
