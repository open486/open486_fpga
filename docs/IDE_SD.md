# Our IDE disk on the SD card (replaced ao486 `hdd` + `driver_sd`)

Started 21 Nov 2026 as build option `OWN_IDE`, with the ao486 pair selectable for comparison on the board. Since
1 Dec 2026 (ao486 removed, docs/AO486_REMOVAL.md) `ide_sd.v` + `sd_host.v` are the only disk and always built in.

## What the old pair did (and why it was replaced)

- `hdd.v` (ATA device on 1F0h-1F7h / 3F6h, IRQ 14) talked to `driver_sd` through two Avalon links: it programmed
  the SD driver's registers (mutex, base, sector, count, control), and the driver wrote / read the sectors
  into / out of `hdd`'s two 8 KB FIFOs.
- Every ATA command was a fresh SD transfer: CMD18 (multi-block read) for that command's sectors only, CMD12, and
  only **after the whole block was in the FIFO** did DRQ go up. The CPU's PIO and the SD transfer never overlapped;
  every command paid the card's access latency and a CMD12 busy wait. READ SECTORS with a count of N did that
  N times (one sector per SD command).
- Read data had **no CRC check** (`dat.v` checked write CRC status only). There were **no timeouts** on the read
  side: a card that stopped answering hung the drive (BSY forever) instead of returning an error.
- SD clock 12.5 MHz (4-bit bus: 6.25 MB/s raw), chosen on 13 Nov for a card on jumper wires; the card now sits
  on a Pmod MicroSD.
- Board numbers (CrystalMark, our core): Seq read 13-17, Rand read 5-9, Seq write 3-4, Rand write 3-4.

## Design

Two modules in `hw/rtl/port/`:

### `sd_host.v`: the SD bus

- Clock: `sd_clk` toggles every `half+1` system clocks (`half` 63 = 390 kHz for init; run speed from a register:
  0 = 25 MHz default since 24 Nov, 1 = 12.5 MHz). After 2 retried blocks `ide_sd` stays at 12.5 MHz until the next
  reset (`stat_slow`; blitter register 7 [7:0] = { fell back, retries }). Outputs change on the falling edge; inputs are sampled at the **next**
  falling edge (IOB register), which leaves a whole SD clock for the card's output delay + the wiring.
- Command engine: 48-bit commands with CRC7; R1 / R1b / R2 / R3 / R6 / R7 with CRC7 check, a 64-clock response
  timeout, and a DAT0 busy wait with a timeout.
- Data: 4-bit blocks, CRC16 per line generated (writes) and **checked** (reads); write CRC status token; busy.
- Init (on reset and on request): CMD0, CMD8, ACMD41 (HCS) until ready, CMD2, CMD3, CMD9 (the CSD: the card's
  size, below), CMD7, ACMD6 (4-bit), CMD16 (512) for byte-addressed SDSC cards (CCS = 0: address = LBA * 512).
- Streams:
  - **read stream**: CMD18 at an LBA; blocks go to the buffer slot the IDE side names; after each block the
    clock stops (between blocks, which the spec allows) until the IDE side has room for another block.
  - **write stream**: CMD25 at an LBA; a block is sent whenever the IDE side has one ready.
  - **stop**: CMD12 + busy.
- Errors: a bad read CRC or a response error / timeout -> CMD12, reopen at the failed block, up to 3 tries, then
  the block is reported bad. Write CRC-status errors likewise. Every wait has a timeout (read data start 250 ms,
  write busy 500 ms, init 1 s), so the disk returns an error instead of hanging.

### Card size (CSD, since 10 Dec 2026)

CMD9 (R2, argument RCA, in the standby state between CMD3 and CMD7) returns the 128-bit CSD. `sd_host` checks its
CRC7 bit by bit as it arrives (7 flip-flops; R2's CRC covers bits 127-8) and keeps 29 bits: CSD 81:80 (READ_BL_LEN
less its top bit, always 1 for 9-11) and 73:47 (version 2: C_SIZE = 69:48; version 1: C_SIZE = 73:62, C_SIZE_MULT =
49:47). Outputs: `csd_ok` (answered, CRC good; cleared by a new init), `csd`, `card_ccs` (1 = SDHC / SDXC = CSD
version 2). The arithmetic is the BIOS's: version 2 (C_SIZE + 1) x 1024 sectors, version 1 (C_SIZE + 1) <<
(C_SIZE_MULT + READ_BL_LEN - 7). A card that does not answer CMD9 (or answers with a bad CRC) still initialises,
with `csd_ok` = 0.


- Same ports as `hdd.v` had (I/O, 3F6h, IRQ, the boot_config `mgmt` registers: IDENTIFY words, geometry, SD base),
  so `pc_soc` swaps it in place and `tools/mkbootcfg.py` / our BIOS need no change.
- Same register behaviour and command set as `hdd.v` (the BIOS, DOS and Windows' ESDI_506 all worked with that):
  READ / WRITE SECTORS (20/21/30, LBA48 24/34), READ / WRITE MULTIPLE (C4/C5, 29/39), IDENTIFY, SET MULTIPLE,
  SET FEATURES, VERIFY, SEEK, RECALIBRATE, INITIALIZE PARAMETERS, DIAGNOSTICS, power commands, READ NATIVE MAX, the
  signature after reset, CHS and LBA addressing, the same abort cases.
- **Buffer**: 32 sectors (16 KB, 4 block RAMs: what `hdd`'s two FIFOs used) as a ring of 512-byte slots, one port
  for the CPU (PIO), one for the SD side.
- **Read-ahead**: a read opens a CMD18 stream at its LBA; DRQ goes up for each DRQ block (1 sector, or the
  multiple count) as soon as **that** block is in the buffer, so the CPU's PIO overlaps the SD transfer. When the
  command's sectors are done the stream keeps going until the buffer is full (or the end of the disk), then
  parks with the clock stopped. A following read of the next LBA finds its data there or arriving: sequential
  reads become one continuous SD stream. A read elsewhere stops the stream (CMD12) and opens a new one.
- **Writes** (first version: write-through): a write stops any read stream and drops the read-ahead; DRQ for the
  first block right away; CMD25 starts once the first sector is in; DRQ for the next block whenever a slot is free
  (the CPU fills the buffer while earlier sectors go to the card); CMD12 at the end of the command, and only then
  the completion interrupt.
- Errors: a read block the SD side could not read -> ERR, error register 40h (UNC); write failure -> ERR, 04h.
- Software reset (3F6h bit 2) also stops the SD stream and drops the buffer.

### Disk size port (8890h / 8894h, since 10 Dec 2026)

The BIOS sets the disk's size at POST (docs/SYS_BIOS.md "Hard disk size"): a CPU copy of boot_config's `mgmt` bus.
- Write 8890h (dword): bits 2-0 = the mgmt address for the next data writes; bit 7 = 1 **locks** the port until reset
  (the BIOS locks it before INT 19h, as the settings flash: DOS / Windows programs cannot change the disk).
- Write 8894h (dword): a mgmt write (0 IDENTIFY dword, 1 cylinders, ... 5 total, as boot_config); ignored once locked.
  The IDENTIFY pointer only moves forward and wraps at 128 dwords, so boot_config's full table leaves it at word 0 and
  a full table from the BIOS replaces IDENTIFY exactly (no rewind needed).
- Read 8890h / 8894h: `{ csd_ok, card_ccs, locked, csd[28:0] }`. A bitstream without the port reads all ones (locked:
  the BIOS keeps the bitstream's size).
- boot_config's writes happen before the CPU runs, so the two writers never meet (one address / data multiplexer).
  `pc_soc` decodes 8890h-8897h inside the local ports (the read data ANDed into the all-ones default, like the
  settings flash); the CPU's I/O filter (`cpu_io.v`) passes 8888h-8897h.
- Cost: 30 flip-flops for the CSD bits and CRC (sd_host), 5 for the port (address, lock, read strobe); the 32-bit
  address / data multiplexer in front of the mgmt registers and the read-back gating (estimate ~70-90 LUTs).

### CD-ROM drive (primary slave, since 10 Dec 2026)

Step 1 of the CD-ROM design (docs/CDROM.md; spec `core3-work/runs/cdrom_spec.md`). An ATAPI device as the primary
channel's slave (device bit 1). It is **off at reset**: the slave then reads as before (status 00h, no device), and
only the BIOS turns it on (Setup can leave it off).
- ATA commands: the signature after reset / SRST / DEVICE RESET (sector count 1, sector 1, cylinder EB14h), IDENTIFY
  PACKET DEVICE (A1h, model "OPEN486 SD CD-ROM", PIO 4, removable), PACKET (A0h), DEVICE RESET (08h, also while busy),
  CHECK POWER MODE (E5h), standby / idle (E0h-E3h) and SET FEATURES (EFh) taken; IDENTIFY DEVICE and anything else is
  aborted with the signature left in place. Status 50h / 51h (CHECK CONDITION) / 58h (DRQ); interrupt reason in the
  sector count register (01 packet, 02 data in, 00 data out, 03 done); error register = sense key << 4.
- Packet commands: TEST UNIT READY, REQUEST SENSE, INQUIRY, READ CAPACITY, READ(10) / READ(12), SEEK(10), READ TOC
  (formats 0 and 1, LBA / MSF), READ SUB-CHANNEL, MODE SENSE(6/10) (pages 01, 0D, 0E, 2A, 3F), MODE SELECT(6/10)
  (data taken and dropped), START STOP UNIT (eject = no disc, load = the disc back), PREVENT / ALLOW, GET EVENT STATUS
  NOTIFICATION (media class), GET CONFIGURATION; anything else ILLEGAL REQUEST 5/20h. A disc change makes the next
  command but INQUIRY / REQUEST SENSE / GET EVENT STATUS answer UNIT ATTENTION 6/28h, once. Fixed replies come from a
  512-byte ROM made by `tools/mkcdreply.py` (it rewrites the marked block in ide_sd.v) with a few fields patched
  (sense, capacity, lead-out, medium type, events, profile).
- Byte count limit: DRQ blocks of at most the limit (0 = FFFEh), even; READ data in whole 2048-byte sectors when the
  limit allows, at most 16 KB per block (the ring), else in even pieces of the limit.
- A disc is an ISO image as **extents** `{ image block (23 bits), card block (32) }` in 512-byte units, in an extent
  RAM of 32 x `CD_DISCS` entries (`CD_DISCS` = 32 default, 64 / 128 by rebuild: the `CD_DISCS` define in pc_soc).
  READ finds the first extent by binary search (the disc's first extent and count come from its table entry); the
  read stream then runs on and, at an extent's end, stops the SD stream and opens the next extent's card block itself
  (read-ahead up to 32 blocks, never past the extent). Hard disk commands between CD reads work as before (a new
  command drops the other device's stream).
- The disc table: `CD_DISCS` x 32 dwords (since 11 Dec 2026, task #62; was 16 with a 32-byte name): 0-15 the name
  (64 bytes, zero padded), 16 `{ flags[7:0], count[11:0], first[11:0] }` (flag 0: too fragmented, cannot be loaded;
  flag 1: the file's name was longer than 64 characters and was cut), 17 the size in 2048-byte sectors, 18 the lead-out
  as `{ M, S, F }`, 19-31 spare. RAM: 4 KB at 32 discs (one RAMB36), 8 KB at 64, 16 KB at 128.
- Port **8898h / 889Ch** (dword): write 8898h = `{ lock (31), region (17-16: 0 extents, 1 table, 2 control), pointer
  (15-0, dwords) }` (also region 3 the track pool, docs/CDROM_AUDIO.md; with FLOPPY 4 the block buffer and 5 its
  control, docs/FLOPPY.md; status bit 25 = FLOPPY); 889Ch reads / writes the pointed dword (regions 0, 1 move the pointer on; an extent is two
  dwords, image block then card block, stored on the second). Control (write): bit 0 on, bit 1 load disc bits 15-8,
  bit 2 no disc, bit 3 the tables are complete (step 3: the disc menu may use them; any later extent / table write
  clears it). Read 8898h: `{ locked, on, disc present, changed, tables complete, 00, loading, the disc's index (FFh
  none), XB (log2 extents), CD_DISCS }`. Locked: the tables and the control register ignore writes until reset (the pointer
  still moves, so they read back). A bitstream without the drive reads all ones.
- `cpu_io.v`'s out-of-band filter passes 8888h-889Fh (it stopped at 8897h; the spec thought it already passed 8898h).
- Test: `sim/ide_sd/run_atapi.sh` (`tb_atapi.v`): every command above, the byte count limit (8-byte and odd limits),
  UNIT ATTENTION once, READ(10)/(12) of a 3-extent image whose middle boundary splits a 2048-byte sector, byte for
  byte, a 5-extent disc, hard disk reads interleaved with CD reads, DEVICE RESET / CHECK POWER MODE / SET FEATURES,
  a too-fragmented disc refused, the lock. `run_atapi.sh <ide_sd.v>` runs it against a mutant.

### The disc menu (Ctrl+Alt+Scroll Lock, since 10 Dec 2026)

Step 3 of the CD-ROM design. The user's view: docs/CDROM_SETUP.md section 4a. Four modules around the drive, all in
pc_soc:
- `kbd_hotkey.v`, on the keyboard's scan code set 2 byte stream between its sources (usb_keyboard and the UART_KBD
  bytes, merged) and `ps2_device`. Bytes pass unchanged; it tracks the modifiers the PC has been sent (Ctrl, Shift,
  Alt, GUI, left and right; an E0 12 of Print Screen is no Shift, a Pause sequence E1 ... 77 passes undecoded). A
  plain 7E (Scroll Lock make) with Ctrl and Alt down is not passed: the held modifiers' breaks are sent instead and
  the keyboard goes to the menu (`open`). While open every byte is swallowed and each make (`{ E0, code }`) is an
  event for the menu. When the menu closes, the key that closed it (its typematic makes and its break) is swallowed
  until it is released. E0 / F0 prefixes are held until the code byte, so a key's bytes pass or vanish together.
- `cd_menu.v` (clk): on open it reads the drive's disc table through ide_sd's **second read port** (`mn_ta` / `mn_tq`,
  port A of the table's RAM, which takes the BIOS's writes - registered - when there are any): the discs up to the
  first slot without a name, which of them are too fragmented, which names were cut. It draws 72 x 12 cells
  `{ attribute, character }` into the overlays' buffer (title, "(no disc)" and 8 lines of names from `top` - the
  name in columns 3-66, all 64 characters, "..." in 64-66 for a cut name -, ► at the disc in the drive, the selection
  inverted, grey lines, ↑ / ↓ in column 70 when there is more, the key line; ~2,600 clocks) and then shows it. Keys: Up / Down
  (keypad 8 / 2), PgUp / PgDn (8), Home / End (grey entries skipped; End / PgDn fall back upwards), a letter or digit
  (the first loadable disc whose name starts with it, case ignored), Enter, Esc / Scroll Lock. With the drive off or
  its tables not complete (`mn_ok` = on and control bit 3) the list is "(no disc)" alone and Enter changes nothing.
- Enter: **`mn_ld`** into ide_sd - eject (a removal media event if a disc was in, the read stream dropped), then load
  the slot from the table exactly as the BIOS's control register does: the next packet command but INQUIRY / REQUEST
  SENSE / GET EVENT STATUS gets UNIT ATTENTION 6/28h once, GET EVENT STATUS reports "new medium". This works with the
  port locked (the menu is the only way to change discs after boot). If the choice differs from the disc that was in,
  the menu also computes the name's CRC-16 (CCITT, FFFFh, the name's first 32 bytes - the identity is unchanged from
  the 32-character names, so a choice saved before task #62 still matches -, bit-serially) and asks `flash_nv` for a type 3
  settings record (`hw_req`: flags, name CRC, size) - see docs/SYS_BIOS.md "Settings flash".
- `osd_overlay.v`, one per video path in its pixel clock domain (the VGA's `clk_vga`, the SVGA scanout's `clk_svga`;
  the pins take one or the other as before), and `osd_font.v` (characters 00h-7Fh of the VGA BIOS's 8x16 font,
  `tools/mkosdfont.py`; one RAMB18 with a read port per pixel clock). Each overlay keeps its own copy of the character
  buffer (1K cells, a RAMB18 written on clk) and `show` through two flip-flops. It measures the active picture from
  blank_n alone (a blank of 1,024 clocks or more = a new frame; no sync polarity needed) and centres a 586 x 202 pixel
  box in the next frame (640x400 text, 720x400 9-dot text, 640x480, 800x600, 1024x768 alike; 640 is the narrowest
  picture either path makes - the VGA's 320-pixel modes are doubled to 640): a white 1-pixel border, blue inside, the
  576 x 192 cells 5 pixels in. Sync, blank and colour all come out 5 pixel clocks later than before.
- Cost (estimate before the build): about 900 LUTs, 2.5 block RAM tiles (2 character buffers, the font, the table's
  port shared).
- Tests: `sim/cd_menu/run.sh` (iverilog): `tb_kbd_hotkey` (keys pass while closed - plain, E0, Ctrl+Alt+Del, Print
  Screen, Pause; Ctrl or Alt alone + Scroll Lock pass; the hotkey's breaks for left / right / Shift / AltGr in order;
  nothing passes while open, makes become events; the closing key swallowed until released; back-pressure),
  `tb_cd_menu` (the screen cell by cell, every key, grey entries, the record's CRC and size, the disc already in, no
  disc, the drive off; long names: 55 and 64 characters in full, a cut one with "...", its record's CRC still of the
  first 32 bytes), `tb_osd_overlay` (both paths' timings at once - 640x400 at 25 MHz, 800x600 at 40 MHz, one font -
  and a third overlay on 720x400 at 28 MHz: every pixel of the shown and plain frames against a model, sync / blank
  delay). `sim/cd_menu/mutants.sh`: 26 mutants (hotkey, menu, drive, flash, overlay), all caught. `tb_atapi` section 14: the menu port with the BIOS port
  locked (table reads, a change: UNIT ATTENTION once, the media events, READ CAPACITY and data of the new disc; "no
  disc"; a too-fragmented slot refused), and control bit 3.

### Later (not in the first version)

- Write-behind (complete the command when the data is in the buffer; FLUSH CACHE E7h waits) and keeping CMD25 open
  across consecutive writes.
- 25 MHz works on the board (C3t1, 24 Nov: 2BCh low byte 00 = no retries, no fallback; CrystalMark disk 61/19/44/11 ->
  64/19/44/12, so the SD clock was not what limits that test). CMD6 high speed (50 MHz).

## Tests

1. `sim/ide_sd/`: `sd_host` against `sim/common/sd_card_model.v` (init, multi-block read with clock stops, write,
   CRC error injection + retry, timeouts with a dead card; the CSD: SDHC 1 / 32 / 128 GB, SDSC with READ_BL_LEN 9,
   10, 11, a card that does not answer CMD9, a CSD with a bad CRC - the card model's `+sd_blocks`, `+sd_sdsc`,
   `+sd_rbl`, `+sd_nocsd`, `+sd_badcsd`).
2. Differential (until 1 Dec 2026, when `hdd` + `driver_sd` were removed): the same ATA register sequences (every
   command, CHS / LBA / LBA48, 8 / 16 / 32-bit data, aborts, resets) on `hdd` + `driver_sd` and on `ide_sd` +
   `sd_host`, each with its own card model: every register read, every data word, the IRQ line and the card contents
   had to match (timing may differ).
3. `sim/pc_soc`: `make bios DISK=test` (BIOS INT 13h CHS / LBA read and write), the BIOS boot sims.
   `sim/sysbios` `make sizetests`: the port end to end (the BIOS's new size in IDENTIFY, READ NATIVE MAX, the last
   sector readable, the lock) - docs/SYS_BIOS.md "Hard disk size".
4. Board: boot Windows; a DOS / Windows file-copy-and-compare test; CrystalMark disk.

## Log

### 26 Dec 2026 (floppy, CD fixes, 100 MHz)

- **CD images of 1 GiB and more read wrong data** (since the drive exists): the lookup kept 19 bits of the sector, so sector
  80000h and up wrapped to the disc's start (no error), or a read near the wrap failed with 5/64h. The lookup, its relative
  sector and the track's size have 21 bits now (4 GiB, FAT32's limit). Audio positions stay 19 bits (a CD's length).
  `tb_atapi.v` section 16b reads a disc of 90000h sectors over the wrap; the old ide_sd fails it.
- **CD audio beside the hard disk**: a disk command that opened its card stream while the audio's turn was ending could hang
  or lose the stream. K_CARD waits for the end of the turn, K_ROPEN closes a stream it finds (2 of 10 seeds failed before).
- The floppy images' block buffer and its turn at the card (docs/FLOPPY.md).
- LUTs (docs/LUT_AUDIT.md): the settable first block (mgmt registers 6 and 7) is gone, writes to them are ignored.
- 100 MHz: the track lookup compares registers (`pw_q`, `pw_end`) in its second clock, READ's range check is registered
  (C_DEC takes two clocks), "parked" is used a clock late by the audio's and the floppy's turns (`sdp_q`; safe because the
  limit stands still then), READ TOC's pool address no longer passes the raw sector jump. Each has a check that prints
  `[ide] ERROR` in simulation.

### 11 Dec 2026 (85 MHz timing)

- The two worst paths of ck_C3m2 were in ide_sd: `mult -> blk_n -> lba + blk_n > m_sectors -> K_CHECK` (the end-of-disk
  report / abort, +0.005 ns, 20-24 levels) and `c_bcl -> cap -> chunk -> c_left` (ATAPI DRQ block size, +0.233). Now
  registered: K_PRE takes blk_n, lba_bad and lba < m_sectors, K_PRE2 rd_over, then K_CHECK decides (2 clocks per
  command / DRQ block; lba, nsec, mult cannot change while BSY is set); C_CAP registers chunk before C_CHUNK. No
  behaviour change: tb_atapi passes, and a random differential bench against the previous ide_sd (9,000 commands -
  READ / WRITE SECTORS / MULTIPLE, 28 / 48-bit, CHS, SEEK - near and past the disk's end, SET MULTIPLE, SRST) shows no
  task-file / status / error / IRQ difference (it does catch a mutant registering blk_n as 1).

### 21 Nov 2026

- `sd_host.v` unit tests (`sim/ide_sd/run_sd_host.sh`, sd_host against `sim/common/sd_card_model.v`): init; read
  streams parking at rd_limit and resuming; 8-block write stream + read-back; SD clock 25 / 12.5 / 8.3 MHz;
  slow card (N_AC 40); SDSC (byte addresses + CMD16); a bad read CRC and a write CRC-status error are each
  recovered with one retry; no card: init fails cleanly (no hang). All pass, 0 retries on clean runs.
  The card model gained options for these: `+sd_nac`, `+sd_sdsc`, `+sd_badrd`, `+sd_badwr`, `+sd_quiet`.
- Found in testing: the write side looked at "another block ready" one clock before the IDE side had counted
  the finished block, and started an extra block - `sd_host` now ignores wr_avail for two clocks after wr_done.
- `ide_sd.v`: the ring uses 6-bit head / tail pointers (counts are their differences), so the CPU's and the
  card's updates in one clock cannot lose a count.
- Differential test (`sim/ide_sd/run_diff.sh`, removed 1 Dec 2026 with the old pair): hdd + driver_sd and ide_sd +
  sd_host run the same 50-command ATA script (IDENTIFY, CHS / LBA28 / LBA48 reads and writes with 8 / 16 / 32-bit PIO,
  READ / WRITE MULTIPLE, sequential and backward reads, the last sector, past-the-end and across-the-end aborts, SEEK,
  VERIFY, INITIALIZE, SET FEATURES, unknown commands, READ NATIVE MAX, diagnostics, nIEN, the slave select, a software
  reset in the middle of a read). Every data word, register value, IRQ state and the card contents match; the only
  difference is status bit 1 (the emulated index pulse toggles per status read, so it depends on how often the script
  polled) - masked in the trace. The old pair needed `driver_sd`'s 2^23-clock (168 ms) start-up delay skipped in the
  testbench.
- `pc_soc.v`: `OWN_IDE` selected ide_sd in place of hdd + driver_sd + the two avalon_wait1 bridges (`sdm_wait` /
  `sds_wait`). Since 1 Dec 2026 ide_sd is always built in.
