# PCI: a slot board on the Arty's shield header

Plan (11 Dec 2026, revised 22 Dec 2026), not built. Four PCI slots for period cards (modem, 3D and 2D video, network,
sound) on an expansion board with its own FPGA:

1. **The expansion board:** a small FPGA as the PCI host bridge (bus master and target, arbiter, configuration space),
   four 5 V-keyed 32-bit slots, ATX power. A one-slot prototype comes first.
2. **A link** from the Arty's shield header to that FPGA.
3. **The Arty side:** only the link controller. I/O and memory cycles nothing inside claims go over the link.
4. **Later, optional:** the IDE as an Intel PIIX3 function with bus-master DMA.

## What the 22 Dec revision changed

- **Link:** the shield's digital pins have 200 ohm series resistors (Arty A7 reference manual, 11.1). The first
  plan's 8 bits at 100 MHz DDR each way is out; now 16 bits out and 8 back at about 50 MHz, single data rate.
- **Slots:** 5 V-keyed with bus switches, not 3.3 V universal: many cards of the period are 5 V only.
- **PCI logic in the bridge FPGA, not in the Arty.** Build ck_DD3a uses 97.9 % of the slices and 131 of 135 block RAMs.
- **PIIX3 IDE off the critical path.** It was there in case NT did not find our legacy IDE; the README now lists Windows
  2000 / XP as running on the `CPU586` build. It remains a possible speed-up (DMA disk transfers).

## The Arty side

Behind a build define, **`PCI`** on its own. Without it, the build is exactly today's (an ISA-only PC, the same RTL).

- **I/O:** ports no internal device claims go to the link, CF8h-CFFh (configuration mechanism #1) included.
- **Memory:** mem_map gets a PCI window in what is "anything else" today (above 128 MB, clear of E0000000h, our linear
  frame buffer). For a PCI video card as the primary display, also A0000-BFFFF and 3B0h-3DFh, with the internal VGA off.
- **No board attached:** the "bridge present" pin is low; the cycles end at once and reads return all ones, as today.
- **Interrupts:** the bridge routes INTA-D to ISA IRQs and sends their levels over the link; pc_soc ORs them into the PIC's
  inputs. In use inside: IRQ 3 (NE2000), 5 (SB16), 14 (IDE).
- **Size (rough):** 400-600 LUTs. At 97.9 % slices, room must be found first. Merge only with WNS >= 0 at 90 MHz.
- **Bus mastering (second step):** a new burst master on avm_dma_arb for the cards' accesses to DDR3. **The L1 data cache
  does not see DMA writes** (docs/KNOWN_ISSUES.md, docs/CORE3_BUILD.md), so it needs a snoop / invalidate port first.
  The L2 is behind the arbiter and sees them. Modems and Voodoo cards are targets only and do not need this.

### The BIOS

- **PCI BIOS 2.1:** INT 1Ah B101h-B10Eh (installation check, find device / class, configuration reads / writes),
  and the BIOS32 service directory (`_32_` header) with the 32-bit PCI entry point that Windows 9x uses.
- **POST:** enumerate bus 0; assign BARs from an I/O window and a memory window; program PIRQ routing. A PCI modem should
  get a free COM address (e.g. 3E8h) so that DOS programs find it.
- **A `$PIR` interrupt routing table:** Windows 98 and NT's HAL read it.
- **Option ROMs:** a card's expansion ROM copied into C8000h-DFFFFh and run, as the VGA BIOS is today.
- **Windows 98 on an existing install:** a new "PCI bus" appears as new hardware. Test on a copy of the Win98 card
  image first, and document the change.

## The link (Arty shield header <-> the expansion board)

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

Bank 14 has 33 of these pins; without SCL / SDA (pull-ups), 31 are usable for the link. IO0 / IO1 must be free (audio on
I2S).

**200 ohm in series with every shield digital pin.** With an assumed 20 pF per net the RC is about 4 ns: fine for 20 ns
bits, not for 5 ns ones. This is an estimate: measure it (step 1 of the order).

**Voltage limits** (same manual): 3.4 V recommended maximum when powered, and **0.55 V absolute maximum when the Arty is
off**. The bridge must not drive the link until it sees the Arty's 3.3 V.

### Link (draft)

| Direction | Pins | Rate at 50 MHz SDR, before overhead |
|---|---|---|
| Arty -> bridge | 16 data, clock, 2 control = 19 | 100 MB/s |
| bridge -> Arty | 8 data, clock, 2 control = 11 | 50 MB/s |

- 30 pins, each direction source-synchronous with its own clock (the incoming one on a clock-capable pin).
- **Sideband (about 4 pins, bank 35):** link reset, "bridge present", and the bridge's JTAG or I2C / SPI programming port
  if pins allow.
- **Packets:**
  - Arty -> bridge: I/O and memory reads / writes (1-4 bytes, or a burst for writes), CF8h-CFFh included; later, data for
    bus-master reads;
  - bridge -> Arty: read completions, IRQ levels; later, bus-master requests from cards.
- **Latency:** a card register read is a round trip, a few hundred ns or more. Posted memory writes keep streaming (Voodoo).

## The expansion board

- **Bridge FPGA: Lattice MachXO2-4000HC, TQFP-144** (LCMXO2-4000HC-4TG144C): hand-solderable, internal configuration
  flash. It holds the PCI master and target, the arbiter, the configuration registers (host bridge 00.0 and an ISA
  bridge function with the PIRQ route registers), interrupt routing, slot clocks, reset and the link.

  | Check (data sheet FPGA-DS-02056-4.3, -4 grade) | Need | Have |
  |---|---|---|
  | I/O pins | ~96: PCI 62, link 30, sideband 4 | 115 |
  | Clock to output | <= 11 ns | 8.01 ns; 6.16 ns with the PLL (LVCMOS25; add the 3.3 V adder and the bus switch) |
  | Input setup | <= 7 ns | 2.19 ns with the input delay |
  | LUTs | ~800 for a PCI master / target (Lattice's core, preliminary figure), plus the link and buffers | 4,320 |

  PCI pins: AD 32, C/BE 4, PAR, FRAME#, IRDY#, TRDY#, DEVSEL#, STOP#, PERR#, SERR# (44); REQ# / GNT# 8; INTA-D# 4; RST# 1;
  clocks 4 + 1 feedback. LOCK# is only pulled up.
- **Four 32-bit, 33 MHz slots, 5 V-keyed.** 5 V-only and universal cards fit; 3.3 V-only cards do not.
  - Bus switches (3 x 24-bit, SN74CB3T16211 class) between the slots and the FPGA, which is not 5 V tolerant. The
    MachXO2's PCI clamps are on bank 2 only (29 pins in this package), too few for the bus.
  - V(I/O) = 5 V. Pull-ups on the control signals. IDSEL from AD16+n through resistors. INTA-D rotated per slot. Clock
    traces of matched length.
  - Bus load: 2 per slot + 1 = 9, of the usual limit of about 10. No other PCI devices on the board.
- **Power:** an ATX connector for +3.3 V, +5 V, +12 V and -12 V; a common ground with the Arty, which is never powered from
  the board. The Arty's 3.3 V enables the bridge's link outputs.

### Cards worth targeting, in order

1. **A controller-based modem** (e.g. USR 5610): a 16550 COM port, I/O and an interrupt, no bus mastering. Not a winmodem
   (they use the CPU for the signal processing).
2. **3dfx Voodoo / Voodoo2:** memory writes only, no option ROM; the board's VGA output feeds its pass-through. Runs
   on 486-class CPUs by users' reports (Am5x86 at 133-180 MHz, Windows 95), and the released Glide 2 source has a pre-Pentium
   path (`_cpu_detect_asm` returns 4). The CPU limits the frame rate. Not checked: 3dfx's shipped binaries, individual
   games. Voodoo 1 first: Glide 2 for Voodoo2 has builds that set MTRRs (Pentium Pro registers) without a CPU check.
3. **A 2D video card** (S3 Trio64 / ViRGE): needs option ROMs, VGA cycles forwarded and the internal VGA off.
4. **Network (RTL8139, 3C905), sound (ES1371), USB (UHCI / OHCI):** bus mastering, so the L1 snoop first.

## Later: the IDE as a PIIX3 function

8086:7010 in compatibility mode (1F0h / 3F6h, IRQ 14), so ide_sd, DOS and the BIOS do not change, plus the bus-master
registers, a PRD-walking engine on avm_dma_arb (~600-900 LUTs) and READ / WRITE DMA in ide_sd. It saves CPU time, not SD
card time. It needs the L1 snoop too. The full first draft is in git (3f02c1a).

## Order

1. **The link** on a MachXO2 breakout board on the shield: error count against clock rate and phase (docs/LINK_TEST.md: the
   Arty-only loopback passed at 50 MHz on 22 Dec; not run with a MachXO2 yet).
2. **Simulation:** the bridge with a model PCI device; every packet type, master abort, retry, target disconnect.
3. **The BIOS's PCI support** and the Arty-side cycle forwarding, against a fake PCI device in the breakout's FPGA.
4. **A one-slot prototype board:** bus switches, power sequencing, PCI timing. Modem, then Voodoo.
5. **The four-slot board.**
6. **Bus mastering:** the L1 snoop, the DDR3 master, then network / sound / USB cards.

## Decisions

- **P1** the build define: `PCI` (proposed). The IDE function is a later step.
- **P2** the bridge FPGA: MachXO2-4000HC-4TG144C, checked above. Users load a `.jed` with an FT232H-class adapter and
  openFPGALoader. Open: whether the Arty can program it.
- **P3** decided 22 Dec: four slots, 5 V-keyed with bus switches, one-slot prototype first.
- **P4** the link: 16 out / 8 back at ~50 MHz SDR, to be confirmed by step 1.
- **P5** open: whether the board also takes over SD / USB. About 19 bridge pins would be left.
- **P6** the target cards: the order above.
- **P7** open: where the Arty finds the 400-600 LUTs.
