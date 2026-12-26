# PCI link test: how fast is the shield header?

Step 1 of docs/PCI_EXPANSION.md. The Arty's shield pins have 200 ohm in series; the PCI plan assumes 16 + 8 bits at
about 50 MHz work through them. This test measures it with a standalone bitstream (loaded over JTAG; the PC in the flash
stays) and a MachXO2 on wires. Status: the loopback passes on hardware at 50 MHz
(2026-12-22, one Arty: eye 21/32 = 13.1 of 20 ns, 2 x 3.0e9 words of 10 lanes, 0 errors). The full test with a MachXO2 has
only run in simulation.

**62.5 MHz depends on the clock wire.** With an ordinary jumper IO3 -> IO13 beside the data wires, the MMCM on the returned
clock lost lock whenever all lanes switched together (10 of 10 tries, within about 16 ms). With only that wire replaced by a
short one: 0 of 10, and the test passes (eye 18/32 = 9.0 of 16 ns, 2 x 6.3e8 words, 0 errors). The eye is only just above
the 50% mark, so the link stays planned at 50 MHz. For the board: short clock traces, ground on both sides, away from the
data. Fallback if the returned clock is still a problem: the Arty samples with its own phase-shifted clock (the bridge
runs on the Arty's clock, so the frequency is the same).

What it does (`tools/link_test.py`):

1. **Wiring:** each lane alone high, then alone low. Names swapped, open and shorted wires.
2. **Phase sweep:** 32 clock phases over one bit, PRBS-15 on every lane, each direction separately. `#` = no errors. The
   run of `#` is the eye.
3. **Soak:** parks in the middle of the eye and counts errors, with independent lanes, then with all lanes switching
   together (the worst case for ground bounce).

PASS = both eyes at least half a bit (`--min-eye`, our choice of margin) and no errors in the soak.

## First: loopback, no MachXO2

11 jumpers on the Arty's own shield header, no other parts. IO26-IO41 are the inner row, IO0-IO13 the outer one.
**Power off; take off any shield and the audio wires on IO0 / IO1** (IO1 carries a test pattern).

| From (inner row) | To (outer row) |
|---|---|
| IO26 | IO4 |
| IO27 | IO5 |
| IO28 | IO6 |
| IO29 | IO7 |
| IO30 | IO8 |
| IO31 | IO9 |
| IO32 | IO10 |
| IO33 | IO11 |
| IO34 | IO12 |
| IO35 | A (IO42) |
| **IO3** (outer row, the clock) | **IO13** |

    vivado -mode batch -source hw/scripts/program.tcl -tclargs build/link_test/50/lt_arty.bit
    tools/link_test.py --loopback --port /dev/ttyUSB1

The same wiring check, sweep and soak, over 10 lanes in one direction. Every signal goes through two 200 ohm resistors instead
of one, so this is harsher on edges than the real link: a pass at 50 MHz is strong evidence for it, a failure is
inconclusive (try 40 and 25 MHz). It does not test the MachXO2's own I/O timing or ground bounce between two boards.

## Parts for the full test

- **Lattice's MachXO2 breakout board, LCMXO2-7000HE-B-EVN** (about $200; or a bare LCMXO2-4000HC-4TG144C, about $20, on a
  TQFP-144 0.5 mm adapter with a 3.3 V supply, 100 nF capacitors and a JTAG programmer: use the pin column below). The 7000HE and 4000HC have the same TQFP-144 pinout, and the
  board's chip is the speed grade we plan to use (-4). Its header holes (J4, J5) need pins soldered in.
- 35 short wires. **Keep them under about 10 cm and wire several grounds** along both headers (J4 / J5 have GND between most
  pairs): long wires or one ground measure the wiring, not the resistors.
- A 1 kohm resistor for `arty_on`.

## Wiring

**Power off both boards first.** Do not join the 3.3 V supplies: each board runs from its own USB. IO0 stays free.

| Signal | Arty shield | MachXO2 pin | Breakout header |
|---|---|---|---|
| dn[0] | IO26 | 69 | J5-4 |
| dn[1] | IO27 | 68 | J5-6 |
| dn[2] | IO28 | 67 | J5-7 |
| dn[3] | IO29 | 62 | J5-8 |
| dn[4] | IO30 | 65 | J5-9 |
| dn[5] | IO31 | 61 | J5-10 |
| dn[6] | IO32 | 60 | J5-13 |
| dn[7] | IO33 | 58 | J5-14 |
| dn[8] | IO34 | 59 | J5-15 |
| dn[9] | IO35 | 57 | J5-16 |
| dn[10] | IO36 | 56 | J5-19 |
| dn[11] | IO37 | 54 | J5-20 |
| dn[12] | IO38 | 52 | J5-22 |
| dn[13] | IO39 | 48 | J5-26 |
| dn[14] | IO40 | 47 | J5-28 |
| dn[15] | IO41 | 43 | J5-32 |
| dn[16] | IO1 | 42 | J5-34 |
| dn[17] | IO2 | 41 | J5-37 |
| dn_clk | IO3 | 49 | J5-27 |
| up[0] | IO4 | 1 | J4-5 |
| up[1] | IO5 | 2 | J4-6 |
| up[2] | IO6 | 3 | J4-7 |
| up[3] | IO7 | 4 | J4-8 |
| up[4] | IO8 | 9 | J4-11 |
| up[5] | IO9 | 10 | J4-12 |
| up[6] | IO10 | 11 | J4-15 |
| up[7] | IO11 | 12 | J4-16 |
| up[8] | IO12 | 13 | J4-17 |
| up[9] | IOA | 14 | J4-18 |
| up_clk | IO13 | 21 | J4-23 |
| sb_clk | SPI SCK | 23 | J4-27 |
| sb_en | SS | 24 | J4-28 |
| sb_mosi | SPI MOSI | 25 | J4-29 |
| sb_miso | SPI MISO | 26 | J4-30 |
| arty_on | 3V3 (power header), through 1 kohm | 32 | J4-37 |
| GND | several GND pins | - | the GND pins of J4 and J5 |

`arty_on` tells the MachXO2 that the Arty has power. While it is low no MachXO2 output drives: an unpowered Arty allows only
0.55 V on its shield pins. The input has a pull-down, so an unconnected wire means off. **Before connecting the lanes, check
with a meter that VCCIO2 (J5 pin 2) and VCCIO3/4/5 (J4 pin 2) are 3.3 V.**

## Build and run

    vivado -mode batch -source hw/link_test/build.tcl -tclargs 50       # -> build/link_test/50/lt_arty.bit
                                                                        # (25, 40, 50, 62.5, 75 or 100 MHz)
    pnmainc hw/link_test/diamond.tcl                                    # the MachXO2's .jed (Lattice Diamond, free licence)

1. Load the `.jed` into the breakout board with Diamond's Programmer. One build serves every link clock.
2. Power the Arty, then: `vivado -mode batch -source hw/scripts/program.tcl -tclargs build/link_test/50/lt_arty.bit`
3. `tools/link_test.py --port /dev/ttyUSB1` (needs pyserial; about 3 minutes, `--soak` sets the seconds per pattern).

Start at 25 MHz to check the setup, then 50, then upwards until it fails. LEDs: LD4 / LD5 = the down / up clock is locked.
Power cycle the Arty to get the PC back.

## Reading the result

- **50 MHz passes with a wide eye:** the plan stands. If 62.5 or 75 MHz pass too, the link can be faster or narrower.
- **50 MHz fails:** shorten the wires and add grounds first. If it still fails, the options are a slower link, or 0 ohm in
  place of the Arty's resistors (every builder would have to do that).
- The sweep is a statement about these two boards at room temperature. Keep margin for others.

The test's clock is swept; the real link will use a fixed phase, so its margin is the distance to the nearer edge.

## Files

`hw/link_test/`: `lt_pattern.v` (PRBS source and checker), `lt_bridge.v` (MachXO2), `lt_arty_core.v`, `lt_arty_top.v` (Arty), pins in
`lt_arty.xdc` and `lt_bridge.lpf`, `build.tcl`, `diamond.tcl`, and a Makefile for the open tools (LCMXO2-1200HC only).
`sim/link_test/run.sh`: the real host script against both chips' RTL over a model link: a good one, slow edges, no eye, a
swapped pair, an open lane, no bridge; the same for the loopback.
