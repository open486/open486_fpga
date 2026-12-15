# Audio (Sound Blaster 16)

Our own SB16-compatible card, `hw/rtl/port/sb16.v`: DSP 4.05 and mixer at 0x220, IRQ 5,
DMA 1 (8-bit) and DMA 5 (16-bit; both through `hw/rtl/port/dma8237.v`), MPU-401 (UART mode, no synth) at
0x330, and an OPL3 FM synthesizer (`hw/rtl/port/opl3.v`) at 0x388 / 0x220. Windows 95's built-in "Creative Labs Sound Blaster 16 or AWE-32" driver works with
it (resources: I/O 220, IRQ 5, DMA 1 and DMA 5, MPU 330). Working on the board 15 Nov 2026.

## Output

Two outputs, chosen at build time (Verilog defines in `DEFINES`):

| define | output | pins (constraint file) |
|--------|--------|------------------------|
| none or `AUDIO_SD` (release default) | sigma-delta bit streams + RC filters | shield IO0 / IO1 (`arty_audio_sd.xdc`) |
| `AUDIO_I2S` + `EXTBOARD` | I2S DAC, Digilent Pmod I2S2 | JA1-4, plugged in directly (`arty_audio_i2s_ja.xdc`) |
| `AUDIO_I2S` (today's Pmods) | I2S DAC, Digilent Pmod I2S2 | JD7-10 through a 6-pin cable (`arty_audio_i2s_jd.xdc`) |

    BUILD=release DEFINES='SYS90 CORE3 FPU3N UART_KBD AUDIO_I2S EXTBOARD' vivado -mode batch -source hw/scripts/build_pc.tcl

`EXTBOARD` selects the VGA + USB + SD extension board's pins (docs/PORTING.md, `arty_extboard.xdc`); which constraint
files each define set reads is in `hw/scripts/pc_xdc.tcl`.

`AUDIO_I2S` and `AUDIO_SD` together are refused. To make I2S the release default, add `AUDIO_I2S` to
`set preset {...}` in `hw/scripts/build_pc.tcl`. The card (registers, timing, IRQ / DMA) is the same in both; sb16.v
makes both the bit streams and 16-bit samples (`pcm_l / pcm_r`) of the same mix, and the build drops whichever is
not wired to pins.

### I2S DAC (AUDIO_I2S, 12 Dec 2026)

Board: **Digilent Pmod I2S2** (confirmed by the user, 12 Dec 2026) (Cirrus CS4344 DAC on the top row, CS5343 ADC on the bottom row; only the DAC
is used). Its top row: 1 MCLK, 2 LRCK, 3 SCLK, 4 SDIN, 5 GND, 6 VCC (3.3 V).

| Pmod I2S2 | signal | with `EXTBOARD`: JA (`arty_audio_i2s_ja.xdc`) | today's Pmods: JD (`arty_audio_i2s_jd.xdc`) |
|-----------|--------|-----------------------------------------------|---------------------------------------------|
| 1 | MCLK 12.2685 MHz | JA1 (G13) | JD7 (E2)  |
| 2 | LRCK 47.924 kHz, low = left | JA2 (B11) | JD8 (D2)  |
| 3 | SCLK 3.067 MHz (64 x Fs) | JA3 (A11) | JD9 (H2)  |
| 4 | SDIN | JA4 (D12) | JD10 (G2) |
| 5 / 6 | GND / VCC | JA5 / JA6 | JD11 / JD12 |
| 7-12 (ADC) | not used | JA7-10 not driven | not connected |

- **With the extension board** (`EXTBOARD`): plug the Pmod I2S2 straight into **JA** (its 12-pin plug, top row on
  JA1-6). The extension board takes JB, JC and JD (JD7-10 carry SD data, so the JD option is gone there).
- **With today's Pmods** (no `EXTBOARD`): JA is the SD card's (Pmod MicroSD), so the DAC uses JD's spare bottom row:
  connect the Pmod I2S2's top row to JD7-12 with a 6-pin Pmod cable (pin 1 to JD7 ... pin 6 to JD12).
- **Jumper**: the Pmod I2S2's MST / SLV jumper sets the ADC only (the CS4344 DAC is always a slave, clocked by
  the FPGA's MCLK / LRCK / SCLK): leave it on **SLV**.
- The line-out jack (green) of the Pmod I2S2 goes to amplified speakers or a line input; no RC filter or ground
  trick needed.
- **A PCM5102A DAC board on JA** (the user's own, 12 Dec 2026, in place of the Pmod I2S2): the same JA1-4 order (MCLK to
  its SCK, LRCK, BCK, DIN). Its XSMT (soft mute, low = muted) has a 10K pull-down and goes to **JA10**: build with
  `I2S_XSMT` as well (`arty_audio_i2s_xsmt.xdc`), which drives JA10 high once the I2S clock is locked. Without it the
  DAC stays muted (seen on the board with ck_EXTi: the test tone reached the mix, LD0 blue, nothing at the jack).
  Never with a Pmod I2S2: its JA10 is the ADC's SDOUT. `sim/xdc_pins/check_pins.sh` checks both (mutants
  `xsmt_pin`, `xsmt_always`).
- **Clocks** (independent of the system clock, SYS75 .. SYS100): MCLK = mmcm_v CLKOUT3, 1104.17 MHz / 90 =
  12.2685 MHz, forwarded through an ODDR; LRCK = MCLK / 256 = 47.924 kHz (the CS4344's single-speed 256x mode);
  SCLK = MCLK / 4. Format: I2S (MSB one SCLK after the LRCK edge), 24 bits in 32-bit slots. The 0.16 % from 48 kHz
  changes nothing audible: the output samples the mix in real time, so no pitch depends on Fs. Defines
  `I2S_MCLK_DIV` / `I2S_MCLK_FS` change the ratio (60 / 384 = 384x at the same Fs; 45 / 256 = 95.85 kHz).
- **Sample path** (`hw/rtl/port/i2s_tx.v`): the card's 16-bit mix (DSP + FM + the SW3 test tone, clipped, as fed to
  the sigma-delta) crosses from the system clock by a toggle request / acknowledge (2-flop synchronizers; the
  samples are held stable >= 2 MCLK edges before they are copied); each I2S word is the mean of 64 samples taken
  once per SCLK bit over the frame before it (a box filter: the DSP's rates and the OPL3's 49,716 Hz alias less
  against Fs), sent with 6 fraction bits. Silence stays exactly 0.
- **Cost** (build ck_I2Sa, SYS90, vs ck_T85c with the sigma-delta, post-route): i2s_tx 84 LUTs / 153 FFs / 49 slices;
  the card without its sigma-delta 24 LUTs / 123 FFs smaller: net about +60 LUTs, +30 FFs, plus 1 BUFG and 1 ODDR
  (post-synthesis: +38 LUTs, +101 FFs). The clk_i2s domain has 75 ns of slack; the crossing paths 8-9 ns of their 10.
- **Timing at SYS90**: ck_I2Sa (default placer) missed by 0.117 ns on core 3 / FPU paths (clk_cpu, nothing of the audio;
  the baseline ck_T85c met by only +0.005). ck_I2Sb, the same sources with `PLACE_DIRECTIVE=ExtraNetDelay_high`:
  **WNS +0.001, WHS +0.050**, 52,251 LUTs, 15,037 slices (94.9 %). Validated on the board.

### Sigma-delta (default)

Each channel is a 1st-order sigma-delta bit stream at the system clock on the shield header:
**IO0 (V15) = left, IO1 (U16) = right** (`hw/constraints/arty_audio_sd.xdc`). Per channel:

    IO0 ---[1 kOhm]---+---[10 uF +]--- amplifier / line input (tip)
                      |
                    [10 nF]
                      |
    GND (next to IO0/IO1) ----------- amplifier ground (sleeve)

- 1 kOhm + 10 nF: low-pass at ~16 kHz. A second identical RC stage cuts the remaining
  high-frequency noise further.
- Feed amplified speakers or a line input. Headphones directly from 1 kOhm are very quiet.
- **Ground the amplifier at a GND pin right next to IO0 / IO1** (one short wire). With a
  ground further away, digital activity (USB mouse traffic, CPU / DDR3 load) came through
  as a high-pitched whine; the close ground removed it.
- The output's reference is the FPGA I/O bank supply. For lower noise, re-clock the bit
  stream through a buffer gate on its own clean 3.3 V regulator, or use the I2S DAC (`AUDIO_I2S`, above).


## 48 kHz PCM in Windows 95 (3 Dec 2026)

Windows' SB16 driver (SB16SND.DRV) asks CSPMAN.DLL (ordinal 30) whether a wave format is supported, and it
accepts PCM from 5000 to 45000 Hz (a real SB16's range). A 48 kHz MP3 in Winamp was then opened through the
wave mapper, and MSACM32's PCM converter resampled it and converted it to 8-bit, one function call per
sample: ~6% of the CPU (board profile, C4i), and lower quality. With the SB16 selected directly, Winamp
reported "Unsupported PCM format (48000 Hz ...)", MMSYSTEM error 32.

sb16.v takes any 16-bit rate through DSP 41h / 42h, so `drivers/win95/sb16/patch_cspman48k.py` raises the limit to
48000 (4 bytes in CSPMAN.DLL, Windows 95 OSR2 version, 18,576 bytes; the script checks it first). With it,
Winamp plays a 48 kHz MP3 on the SB16 directly; on C4i, mono without the visualization, with a short
skip about every 2.5 s. With LiteDRAM in place of the MIG (D3, docs/DDR3.md; ~1.7 % faster than C4i in TOPBENCH): the first skip
over a minute in, then about every 6 s. With the memory pipe on top (E1, docs/MEMPIPE.md): no skips; a few with
the oscilloscope visualization on or while the mouse moves.

## Fixed: no sound at all under Windows XP (12 Dec 2026)

XP's SB16 driver (the in-box one, through drivers/winxp/O486SB16.INF) installed without errors, but nothing played:
a sound never finished (the Stop button stayed), LD0 stayed green, the channel 5 count stayed 1FFF. The lossless DMA
trace of XP's boot (debug_monitor TRACE_DMA_ALL, build ck_EXTg) showed its start: rate 22050, channel 5 mode 59 (single,
auto-init, read), 8K words at 8000h, then `B6 30 FF FF` - 16-bit stereo auto-init with the longest block, 65536 frames =
131072 bytes. sb16.v counted the block in 17 bits (tlen / tcnt), so it wrapped to 0, and the card requests DMA only
while the count is not 0. Now 18 bits. Windows 95 uses shorter blocks. (The earlier lossy trace hid the second FF:
the trace skips a repeat of the last record.) tb_sb16.v replays XP's start: 0 bytes moved before, data after.
Board, ck_EXTm 12 Dec 2026: XP's sounds play (LD0 blue) and stop at the end.

## Fixed: no 16-bit sound (Windows themes such as Jungle and Utopia) (22 Nov 2026)

8-bit sounds (Windows' standard ones, DMA 1) played; every 16-bit one (DMA 5, `dma16.v`) was silent. `dma16` keeps
the 8237 mode byte's bits 7:2 as `mode[5:0]`, but read the transfer type from `mode[3:2]` (it is `mode[1:0]`),
auto-init from `mode[4]` (`mode[2]`) and decrement from `mode[5]` (`mode[3]`): a playback transfer wrote to memory
instead of reading it. sim/sb16/sb_cpu.S passed anyway - it checked the IRQ and the terminal count, not the data
(`+dma16trace` then printed every word moved). `dma16.v` was replaced by `dma8237.v` on 1 Dec 2026
(docs/AO486_REMOVAL.md).

## Fixed: Prince of Persia froze at each level start (18 Nov 2026)

With Sound Blaster sound effects, every level start after the first froze with the door sound
looping (G and our core alike; music on SB or PC speaker did not matter). Its driver (DIGI.DRV =
SNDDRVRS/DSB_PRO.DRV, Broderbund 1989-93) stops a playing sound by waiting for the DSP
write-status bit (0x22C bit 7) to show busy, then ready, before sending D0. Ours always read ready,
so that wait only ended when the sound finished, and the level start re-triggered the sound.
QEMU's SB16 (which played it once, 0.46 s) flips the bit on every read; ours now does the same
(sb16.v). Board-tested: levels 2+ start normally.

## Diagnostics

- **SW3 up**: a 1 kHz test tone on both channels (the card's output bypassed; either output).
- **RGB LD0**: green = a transfer is running, blue = the output is not near silence.

## Tests

- `sim/sb16/tb_sb16.v`: DSP commands, copyright string, ASP probe, mixer, MPU-401, 8/16-bit
  single and auto-init playback (samples checked), FIFO reset between transfers,
  sigma-delta linearity.
  The FM chip through the card's ports: a note via 0x388 / 0x389 on both sides, NEW via
  0x222 / 0x223, a left-only channel via 0x228 / 0x229.
  Run: `iverilog -g2005 -o tb.vvp sim/sb16/tb_sb16.v hw/rtl/port/sb16.v hw/rtl/port/opl3.v && vvp -n tb.vvp`
- `sim/i2s/run.sh`: `tb_i2s_tx.v`, a receiver model on MCLK / LRCK / SCLK / SDIN (as the CS4344 reads them) checks
  the framing (MCLK / LRCK, 64 SCLK per frame, LRCK only with SCLK falling, the delay bit, MSB first, zero padding),
  left / right, the exact values of a known sequence after the crossing (jittered system clock unrelated to MCLK) and
  the averages between steps; at 75 / 90 / 95 / 100 MHz, 16 / 20 / 24 bits, 256x / 384x / 512x. Then 7 mutants
  (swapped channels, inverted LRCK, no delay bit, LSB first, point sampling, SCLK edge, a dropped copy) - all fail.
- `sim/sb16/sb_cpu.S` (through the CPU and the DMA controllers): 8-bit and 16-bit playback
  and recording over DMA 1 and DMA 5; the AdLib detection at 0x388 and 0x228.
- `sim/opl3`: opl3.v against Nuked-OPL3 (see the FM section).

## FM synthesis (OPL3)

`hw/rtl/port/opl3.v`: our own YMF262 (OPL3)-compatible FM synthesizer, inside sb16.v.

- **Ports**: 0x388 / 0x389 and 0x220 / 0x221, 0x228 / 0x229 (index / data, register
  array 0); 0x38A / 0x38B and 0x222 / 0x223 (array 1). Reading any of them gives the
  status register (timer flags; bits 2:1 = 0 as on an OPL3, so OPL3 detection works).
- **Features**: 18 two-operator channels (9 in OPL2 mode, all 18 respond either way, as
  on the chip), 4 waveforms (8 with NEW = 0x105 bit 0), F-number / block / MULT phase
  generator, ADSR envelopes with KSR, KSL, TL and EG type, tremolo and vibrato with the
  depth bits of 0xBD, feedback, FM / AM connections, rhythm mode (bass drum, snare, tom,
  cymbal, hi-hat with the noise generator), 4-operator connections (0x104), stereo
  output bits (0xC0 bits 4 / 5; written without NEW, a channel plays on both sides),
  the timers (unchanged from the detection-only version: Wolf3D's detection still
  passes). The OPL2 waveform-select enable (0x01 bit 5) is ignored, as on the YMF262
  (all waveforms always selectable); parameter `OPL2_WSE = 1` makes it act as on an OPL2
  while NEW = 0.
- **Not implemented**: CSM mode, the 4-channel outputs (0xC0 bits 6 / 7; the SB16 only
  wires up two).
- **Timing**: sb16.v ticks one sample at 49,716 Hz (fractional divider from the 50 MHz
  clock, as the chip's 14.318 MHz / 288). The engine computes the 36 operators one after
  another, 14 clocks each (~510 of the ~1005 clocks per sample): the register file
  (512 bytes, as written), the operator state and the log-sine / exponent tables are in
  block RAM. The tables come from their formulas, `tools/opl3_tables.py` (writes them into
  opl3.v).
- **Mixing**: the FM samples (held between ticks) x master x FM volume (mixer 0x34 /
  0x35, SB Pro 0x26) / 1024, added to the DSP's samples, clipped to 16 bits, then the
  sigma-delta outputs. The FM level at the mixer reset (0xC0 = 24/32 master and FM) is
  about half of the chip's output; one full-level operator is about +-2300.
- **Resources** (Vivado out-of-context, xc7a100t): ~800 LUTs, ~510 FFs, 2 block RAM
  tiles, 1 DSP48 (the phase multiplier); +8 ns slack at 50 MHz. The mixer adds two
  small multipliers in sb16.v.

### Test against Nuked-OPL3

`sim/opl3`: Nuked-OPL3 (https://github.com/nukeykt/Nuked-OPL3, a cycle-accurate C model
of the YMF262, LGPL; not part of this repository) is the oracle. `gen_tests.py` writes
register-write scripts, `ref_opl3.c` plays them through Nuked-OPL3, `tb_opl3.v` (Verilator)
through opl3.v (writes between samples), `compare.py` compares the samples.

    git clone https://github.com/nukeykt/Nuked-OPL3 /some/where/nuked
    make -C sim/opl3 NUKED=/some/where/nuked      # ~4 minutes
    make -C sim/opl3 lint                         # verilator --lint-only -Wall

Scripts: every waveform in OPL2 and OPL3 mode (carrier alone, FM, AM), envelopes (12
ADSR / KSR / KSL / EG-type / block sets, retrigger while releasing, NTS), feedback 0-7,
tremolo / vibrato at both depths, rhythm mode (60 random drum patterns, key bits of rhythm
channels), all 9 and all 18 channels with random voices and 200 note changes, the four
4-operator algorithms on all six pairs with switching 0x104 while notes sound, stereo bits
including C0 written before / after NEW, and three random fuzzers (3000-6000 writes to
any register with random gaps). Result: **all ~1.05 million samples identical** (left and
right) to Nuked-OPL3 - no tolerance needed. This includes the chip's quirks that Nuked
models: the right sample comes one sample later than the left one, and the left mix takes
operators 15-35 (the right one 33-35) from the previous sample; NTS (0x08) acts on a
channel's key scaling only from its next frequency write; 0xE0 / 0xC0 are interpreted with
the NEW bit of the time of the write.

### OPL3 mode after Windows (ADLIB_RESET)

Windows 95's FM MIDI driver sets NEW (0x105 = 1); "Restart in MS-DOS mode" does not reset the
card, so AdLib-era games (Wolf3D, Prince of Persia: they never write 0x105, and their 0xC0
writes leave the OPL3 left / right bits at 0) played silently. sb16.v instantiates opl3 with
`ADLIB_RESET(1)`: starting timer 1 through bank 0 (reg 4 bit 0 - the AdLib detection those
programs run first) clears NEW. Windows' driver detects the chip only before it sets NEW.
Seen on the board with G2 (17 Nov 2026); fixed in G3 (Wolf3D's music plays after Windows MIDI). The opl3 default (0) keeps the exact YMF262
behaviour for the comparison against Nuked-OPL3.

Also: ao486's I/O unit kept 0x38A / 0x38B (bank 1 at the AdLib address) off the bus - writes
were dropped (fixed by patch 0030; our `cpu_io.v` passes them). Bank 1 through 0x222 / 0x223 always worked.

## Not implemented

MIDI synthesis behind the MPU-401, FM CSM mode, ADPCM playback, real recording (it
delivers silence). DMA writes are not snooped
by the CPU caches (docs/KNOWN_ISSUES.md).

## Windows 2000 / XP

Windows 2000 / XP drive the card with their WDM driver (ctlsb16.sys). Nothing detects it in XP, so use our INF:
`drivers/winxp/O486SB16.INF` ("open486 Sound Blaster 16 (220h IRQ 5 DMA 1/5)"). It holds no driver: it runs XP's
own WDMA_CTL.INF / KS.INF / WDMAUDIO.INF install sections with exactly our resources (220-22F, 330-331, 388-38B,
IRQ 5, DMA 1 and 5); the files come from XP's driver cache. Steps in `drivers/winxp/README.md`. In QEMU, Windows 2000's
Setup found the card by itself ("Sound Blaster 16 or AWE32 or compatible (WDM)"); the INF works there too. XP's own
entry for that driver (Add Hardware > Sound, video and game controllers > Creative Technology Ltd.) is selectable
too and also works (its default configuration is ours); the INF only pins the card's single configuration.

Tested in QEMU 12 Dec 2026 (`sb16` at 220h / IRQ 5 / DMA 1 / 5, output to a WAV file; XP SP3 and 2000 SP4):
installs without a restart, tada.wav and the XP logon sound play.

**XP must run the Standard PC HAL** (Device Manager > Computer), as it does on the board (no APIC, no MP table, no
ACPI). Under QEMU's default CPU, XP installs the "MPS Uniprocessor PC" HAL, and that HAL can't route ISA IRQ 5
(SeaBIOS's MP table leaves out the IRQs it keeps for PCI: 5, 9, 10, 11): the card gets Code 12, "Interrupt Request
05 not available", with XP's own SB16 entry as well. Test XP in QEMU with `-cpu pentium,-apic`.
