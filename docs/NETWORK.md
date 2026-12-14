# Network (NE2000 on the Arty's Ethernet PHY)

Our own NE2000-compatible card, `hw/rtl/port/ne2000.v`, on the board's TI DP83848 PHY
(MII, 10/100). Windows 95 drives it with its built-in "Novell/Anthem NE2000 Compatible"
driver and its own TCP/IP stack. Working on the board (15 Nov 2026): DHCP address and
web browsing.

## Hardware

- I/O ports 0x300-0x31F, IRQ 3. DP8390 register pages 0-2, remote-DMA data port at
  0x310 (byte or word), reset port 0x31F.
- 16 KB packet buffer (NIC addresses 0x4000-0x7FFF, 4 block RAMs) and the station-address
  PROM at 0x0000 (each byte doubled, "WW" signature). MAC 02:41:52:54:59:01 (locally
  administered; parameter `MAC`).
- Transmit: padding to 60 bytes, CRC32, MII nibbles with preamble on the PHY's TX_CLK.
  Receive: SFD detection, address filter (station, broadcast, multicast, promiscuous),
  CRC check, runts dropped, the DP8390 receive ring with its 4-byte headers, overflow.
- `arty_pc_top`: 25 MHz reference clock to the PHY (clk_sys / 2 through an ODDR), PHY
  reset ~20 ms after the MMCM locks; MDIO unused (the PHY auto-negotiates).
- The CPU's I/O unit (`cpu_io.v`) passes ports 0x300-0x31F to the bus (ao486 did since patch 0013).
- Not implemented: loopback modes, tally counters, multicast hash filtering (all
  multicast is accepted when RCR.AM is set).

## Tests

- `sim/ne2000/tb_ne2000.v`: MII looped back; reset, PROM, unicast / broadcast / foreign /
  promiscuous frames, 40 frames around the ring with every byte checked.
- `sim/ne2000/ne_cpu.S` (`make -C sim/pc_soc run ROM=cpu_smoke ROM_SRC=../ne2000/ne_cpu.S`):
  the same through the CPU with REP OUTSW / INSW; tb_pc_soc loops the MII back.

## Windows 95 setup

1. Control Panel > Add New Hardware > No (do not detect) > Network adapters >
   Novell/Anthem > NE2000 Compatible; resources I/O 300-31F, IRQ 3. Files: `C:\WIN95`.
2. Control Panel > Network: add Protocol > Microsoft > TCP/IP (it is not added with the
   adapter); TCP/IP properties: obtain an IP address automatically.
3. Restart. `winipcfg` shows the address.

## Windows 2000 / XP setup

XP hides its NE2000 entries from Add Hardware (they are PnP-only) and nothing detects the card, so use our INF:
`drivers/winxp/O486NE.INF` ("open486 NE2000 (ISA, 300h IRQ 3)"). It holds no driver: it installs XP's own
ne2000.sys through XP's NETNOVEL.INF with exactly I/O 300-31F and IRQ 3; the file comes from XP's driver cache.
Steps (the install CD drivers/winxp/bin/open486xp.iso, Add Hardware, Have Disk) in `drivers/winxp/README.md`. No restart;
the address comes by DHCP as usual.

Windows 2000 may need no INF: in QEMU its Setup found the card by itself ("NE2000 Compatible"), and its Add/Remove Hardware
wizard lists Novell/Anthem NE2000 Compatible (or searches for non-PnP hardware). The INF works there too.

Tested in QEMU 12 Dec 2026 (`ne2k_isa` at 300h / IRQ 3, no ACPI, no APIC so that XP uses the Standard PC HAL like
the board; screenshots in `core3-work/runs/xpdrv/`): XP SP3 and 2000 SP4 install it from the INF, DHCP gives
10.0.2.15, `ping 10.0.2.2` answers, still after a restart.
