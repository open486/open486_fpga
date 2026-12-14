# CD audio and BIN / CUE discs (spec, draft 2, 14 Dec 2026)

**Status: for review. P1 is built (section 2); P3 and P4 are not.** Task: games with CD music (Red Book audio
tracks) play it on the board, and discs can be `.iso`, `.cue` + `.bin` (copied onto the card with any file manager)
or `.chd`. Builds on the CD-ROM drive as it is (docs/IDE_SD.md "CD-ROM drive", docs/SYS_BIOS.md "CD-ROM drive"; the
earlier sketch: docs/CDROM.md "CD audio").

Decided 14 Dec 2026: the audio FIFO is 16 KB; the CD volume resets to C0h; the BIOS reads `.cue` / `.bin` right off
the card (no format of our own; draft 1's `.ocd` is dropped).

## 1. What the user sees

- A disc on the card is an `.iso`, or a `.cue` with its `.bin` files (one for the disc, or one per track as Redump
  makes them), all in CDROMS's root folder, put there by a file manager or by `sdcard.py add` (section 4). The disc
  menu (Ctrl+Alt+Scroll Lock), Setup and F11 list each `.iso` and each `.cue` by name; `.bin` files are not listed.
- A game's CD music plays through the board's sound output (the Sound Blaster's mix, with its CD volume), while the
  game keeps loading data from the same disc and the hard disk.
- Windows 95 / 98's CD Player plays an audio disc: track list, play / pause / stop / skip, the time display.
- DOS: `OAKCDROM.SYS` + `MSCDEX` as now; games use MSCDEX's audio calls, which become the drive's audio commands.
- The CD volume is the Sound Blaster mixer's CD volume (Windows' volume control "CD Audio", SB16 mixer 36h / 37h,
  SB Pro 28h). It starts at C0h, so music plays without a mixer program.

Not covered: multi-session discs (Enhanced CD), CD+G, MODE2/2336, reading audio as data (READ CD, BEh: CD rippers;
ILLEGAL REQUEST as now), the drive's own per-channel volume (MODE SELECT page 0Eh taken and ignored, as now), DVD
images, cue sheets in subfolders.

## 2. Phases

| | what | board build? |
|---|---|---|
| **P1** (built, `cdaudio` branch) | `sdcard.py add` takes `.cue` and `.chd`; tools/discimg.py | no |
| **P1b** | `sdcard.py add` copies a disc with audio as `.cue` + `.bin` (a `.chd`'s unpacked); data-only discs stay `.iso` | no |
| **P3** | the drive: track pool, READ TOC with all tracks, raw 2352-byte data sectors; the BIOS reads `.cue` sheets | yes |
| **P4** | audio: PLAY / PAUSE / RESUME / STOP / READ SUB-CHANNEL, the audio stream next to data, the mixer's CD input | yes |

P3 and P4 are one board build, after their simulations pass (section 8). P1b waits for them: until the board plays
audio, `sdcard.py` keeps writing the data track as `.iso` and saying what it left out.

## 3. A disc as the drive sees it

The BIOS lays a disc's files end to end in one **image space** of 512-byte image blocks: an `.iso` is one file at
image block 0; a `.cue` disc's `.bin` files follow one another in the order the cue sheet names them, each starting
on a whole image block. The existing extents map image blocks to card blocks, so each file can be fragmented as
today, and no new mapping is needed.

A **track** is `{ start LBA, sector count, mode, image byte of its first sector, control }`:

| mode | sector in the file | READ gets |
|---|---|---|
| 0 cooked | 2048 bytes (`.iso`, MODE1/2048) | the sector |
| 1 raw MODE1 | 2352 bytes, data at byte 16 | bytes 16-2063 |
| 2 raw MODE2 form 1 | 2352 bytes, data at byte 24 | bytes 24-2071 |
| 3 audio | 2352 bytes = 588 stereo samples, 16-bit little-endian, left first | an error (5/64h); PLAY plays it |

Control is 4 for data, 0 for audio, +1 with FLAGS PRE (pre-emphasis, reported, not applied), +2 with FLAGS DCP.
An `.iso` is one track, mode 0. LBAs between one track's end and the next track's start (a PREGAP not in the file,
a POSTGAP) play as silence and read as an error.

## 4. `sdcard.py` (P1, P1b)

- `.iso`: copied as now. `.cue`: the cue sheet and its `.bin` files, each in one piece. `.chd`: unpacked with MAME's
  `chdman extractcd` into `$TMPDIR` (default /var/tmp), then as a `.cue` named after the `.chd` (`NAME.cue` +
  `NAME.bin`, the FILE line rewritten).
- A data-only disc (one data track, no audio) becomes `NAME.iso` whatever it came as: smaller (2048 bytes a sector),
  and it works without P3.
- Every `.cue` is checked as the BIOS will read it (section 6: the same rules, the same refusals) before anything is
  written; the `.bin` names it writes are the cue sheet's, so a file manager copy and an `sdcard.py` copy look alike.
- Until P3 / P4 are on the board, a disc with audio is written as its data track's `.iso`, with "N audio tracks left
  out" (P1, as now).

## 5. The drive (P3, P4: `ide_sd.v`)

### 5.1 Tracks

- **Track pool**: 16 x `CD_DISCS` entries (512 at 32 discs), 128 bits each (two RAMB36 at 32 discs, four at 64,
  eight at 128). The BIOS writes it through the CD port as **region 3**: four dwords per track (pointer = 4 x entry
  + 0..3; the entry is written with dword 3):
  - dword 0: `{ control (31-28), mode (27-26), 0 (25-19), start LBA (18-0) }`
  - dword 1: `{ 0 (31-19), sector count (18-0) }`
  - dword 2: `{ 0 (31-28), image byte of the first sector / 16 (27-0) }` (every track starts on a multiple of 16
    bytes: files start on 512-byte image blocks, sectors are 2048 or 2352 = 16 x 147 bytes)
  - dword 3: `{ 0 (31-24), start as MSF + 150 frames: M (23-16), S (15-8), F (7-0) }` (for READ TOC in MSF)
- The disc table gets three dwords: **19** `{ 0 (31-26), first track number (25-19), track count (18-12), first
  pool entry (11-0) }`; **20** the image size in 512-byte blocks (the extents' end: was size x 4); **21** the lead-out
  LBA (READ TOC; dword 18 stays its MSF). Dword 17 (size) = the end of the last data track (READ CAPACITY = size - 1).
  An `.iso` gets one pool entry too (mode 0, control 4, start 0, count = size, image byte 0, MSF 00:02:00), so every
  disc works the same way. Track count 0 (a table from an older BIOS): the drive takes the disc as one data track of
  `size` sectors, image size = size x 4, as before.
- A disc whose tracks do not fit in what is left of the pool is marked too fragmented, as for extents.
- Commands read the pool directly (no copy per disc): a lookup walks the disc's entries, at most 99, one per clock.
- An `.iso` has one track (the BIOS writes it), so all discs work the same way.
- READ TOC format 0 (LBA and MSF): all tracks + AAh lead-out; format 1 (session): as now; format 2 (full TOC, used by
  some players): A0h / A1h / A2h + the tracks.
- READ(10) / (12) / SEEK: the LBA's track (a linear search, at most 99 entries, at command start) must be a data
  track. Mode 0 as now. Modes 1 and 2: sector k of the track is at image byte `base + 2352 k + 16 / 24`; the read
  stream reads card blocks as now, and the data out of the ring starts at that byte and takes 2048 (crossing 4 or 5
  card blocks; the ring's read-ahead counts in card blocks as now). A sector in an audio track or a gap: ILLEGAL
  REQUEST 5/64h/00h "illegal mode for this track" (a real drive's answer); a read crossing into one ends there with
  that error.
- READ CAPACITY: the last LBA of the last data track (what DOS / Windows file systems expect; the lead-out is in the
  TOC).

### 5.2 Audio commands (P4)

| command | |
|---|---|
| PLAY AUDIO(10) 45h, PLAY AUDIO(12) A5h | start LBA, length (0: nothing, GOOD) |
| PLAY AUDIO MSF 47h | start / end MSF (end exclusive); start FF:FF:FF = the current position |
| PAUSE / RESUME 4Bh | bit 0 of byte 8: 1 resume, 0 pause; with nothing playing / paused: 5/2Ch "command sequence error" |
| STOP PLAY / SCAN 4Eh | stops; the status is then 15h "no current audio status" (as drives report after a stop) |
| READ SUB-CHANNEL 42h | format 01h (current position): audio status (11h playing, 12h paused, 13h completed, 14h stopped by error, 15h none; 13h / 14h reported once, then 15h, as the standard asks), ADR / control, track, index 1, absolute and relative address (LBA or MSF by the MSF bit); formats 02h / 03h (UPC / ISRC): "not valid" |
| SEEK(10) 2Bh, a disc change, eject, DEVICE RESET | stop the audio. A READ does not: games load while music plays |

- A play range must start in an audio track; it may run over several audio tracks and gaps (silence); a data track
  inside the range ends the play there (13h). Start in a data track: 5/64h. Start past the lead-out: 5/21h.
- Position: the LBA of the sector whose samples are being output (counted at the output, not at the SD read), and its
  track. Sub-channel Q is made up from the track list (images have no sub-channel data).
- MODE SENSE page 0Eh: the audio control page with "immediate" set, both ports on, volume FFh (writes ignored).
- Every other command works during a play.

### 5.3 The audio stream

- **Audio FIFO: 16 KB** of block RAM (4 RAMB36; 93 ms of audio). The SD side writes 512-byte card blocks into it;
  the output takes one stereo sample per 1/44,100 s (a fractional divider of the system clock, as the OPL's 49,716 Hz
  tick) and holds it.
- The audio reader keeps an image byte address (`base + 2352 x (LBA - start)`), reads whole card blocks through the
  extents and drops the bytes before the start in the first one. Playing on into the next track jumps to its image
  byte; a gap is counted out as silence.
- **SD scheduling** (the card does one stream at a time): audio comes first. When playing and the FIFO has room for 8
  blocks (4 KB), and the SD is:
  - idle: an audio read (CMD18 at the audio's card block, 8 blocks or fewer at an extent's end, CMD12);
  - in a data read stream (CD or hard disk): ended after the block in progress (CMD12); the audio read; the data
    stream reopened where it stopped (the ring keeps what it has; the CPU sees a later DRQ, nothing else);
  - in a write stream (hard disk writes, CMD25): ended after the block in progress (CMD12 + busy); the audio read; a
    new CMD25 at the next sector. The command completes as before, after its last sector.
  Cost: ~1 ms of card time per 8 blocks, every 23 ms of audio (~4 %); the audio itself is 176 KB/s, ~1.5 % of the
  card's 12 MB/s.
- If the FIFO runs dry (an SD write busy can last up to 250 ms on a bad card), the output gives silence until it has 8
  blocks again, the position does not move meanwhile, and an underrun counter counts it, for the tests and the board
  (read 889Ch with the pointer in region 2: `{ 0, underruns (16 bits) }`).
- 8898h status bit 26 = the drive has `CD_AUDIO` (tracks, raw sectors, audio): the BIOS lists `.cue` discs only then.
- Built (14 Dec 2026): READ TOC format 2 is not in yet (the first give-up item); formats 0 / 1 are.

### 5.4 Into the sound output (`sb16.v`)

- The CD samples (16-bit stereo, held between ticks) are a third input of the mix, as voice and FM are:
  `cd x master x CD volume` (mixer 36h / 37h, 5 bits each, the same two-stage multiply and the clamp), switched by
  the output switches (3Ch bits 2 / 1: CD left / right; reset 1Fh = on).
- The CD volume resets to **C0h** (as master / voice / MIDI). Creative's SB16 resets it to 0; a DOS game that never
  sets the mixer would then play no music.
- 4 DSP48 slices more.

## 6. The BIOS (P3)

`cd.S`, at POST, as now plus:
- The root directory scan lists `*.CUE` with `*.ISO` (the same names, sort and limits). `*.BIN` entries are kept
  aside (name, first cluster, size) for the cue sheets to find.
- Each `.cue` (up to 16 KB: longer ones are refused) is read and parsed: FILE "name" BINARY, TRACK nn MODE1/2048 |
  MODE1/2352 | MODE2/2352 | AUDIO, INDEX 00 / 01, PREGAP, POSTGAP, FLAGS (PRE, DCP); REM, CATALOG, TITLE, PERFORMER,
  SONGWRITER, ISRC, CDTEXTFILE ignored. The same positions as tools/discimg.py (its test cases become the BIOS's).
- A FILE name is matched against the root directory's `*.BIN` entries (up to 320 kept), long names first, then the
  8.3 names, case ignored (ASCII and Latin-1; a long name's characters above FFh compare as '?'). A missing file, a
  size that is not whole sectors, a refused line, more than 99 tracks, a second session: the disc is listed grey and
  cannot be loaded; its reason and line go into the disc table (dword 22: bits 31-16 reason, 1 bad cue sheet, 2 no CD
  audio; bits 15-0 the line, 0 for a sheet over 16 KB).
- The FAT walk follows every file of every disc (the same chunked walk); a disc's files get image blocks one after
  another; its extents (each disc's sorted by image block: the drive's binary search) and tracks go into the drive;
  the disc table's size dword = the last data track's end (the lead-out if it has no data track), the lead-out = the
  last track's end. An `.iso` is one data track; one of 0x80000 sectors or more (over 1 GB) gets no track entry and
  stays a plain data disc, as before.
- The POST line counts discs as now ("12 discs"); refused ones add ", 1 bad cue", then one line per refused sheet:
  "  Name: bad cue sheet, line 12". Without CD audio in the hardware (drive status bit 26 clear) every `.cue` disc is
  grey and the line ends ", 3 .cue: no CD audio".
- Setup / F11 / the disc menu: unchanged (names, grey for refused discs). **Not built yet:** the reason in the disc
  menu (only POST shows it).
- Memory at POST (segment 4000h-8FFFh, free then): 4000:0 the cue text (16 KB), 4000:4000 the `.bin` list, 4000:E000
  parsed tracks, 5000 the files to walk (2047), 6000 tracks (2048), 7000 / 8000 the extents (8192).
- Tests (sim/sysbios, `make cdtests`): the `cue` card (bios/sys/test/mkcddisk.py, its model from discimg.parse_cue):
  a Redump-style 3-file disc, a single-file mixed disc (Latin-1 name), an audio-only disc found by its 8.3 name, a
  bad line, a missing file, a second session; with CD_AUDIO and without.

## 7. Cost and timing

| | LUTs | block RAM | DSP |
|---|---|---|---|
| P3: track pool port, TOC from it, track lookup | 300-450 | 2 | 0 |
| P3: raw sectors (the start inside the ring, 2048 of 2352) | 200-350 | 0 | 0 |
| P4: commands, position counters, audio reader + scheduler, FIFO, output tick | 600-900 | 4 | 0 |
| P4: mixer CD input | 60-100 | 0 | 4 |
| **total** | **~1,150-1,800** | **6** (of 9.5 free) | 4 (of 209 free) |

The 486 build (ck_EXTx) uses 52,324 LUTs, 96.8 % of the slices, WNS +0.003 ns at 90 MHz. The USB host's +644 LUTs
went in at that fill level; this is about twice that, so it may need room made first (docs/TASKS.md area items) and
may cost timing margin: the first build tells. Built behind a define, `CD_AUDIO` (on by default once it passes), so a
build without it stays as today; the raw-sector data path and the track pool are in `CD_AUDIO` too (without it the
BIOS lists `.cue` discs grey: "needs CD_AUDIO").

## 8. Tests (the sim gate before any board build)

- `sdcard.py` / `discimg.py` (P1, built): every sector format, pregaps, per-track `.bin` files, 9 refusals, the card
  image read back; `.chd` from chdman. P1b adds: `.cue` + `.bin` written to the card read back equal, the FILE line of
  a `.chd`'s cue sheet.
- The BIOS's cue parser: the same cue sheets as `test_discimg.sh` on a card image in the BIOS simulation, the track
  tables it writes compared with discimg.py's (`parse_cue`); the refusals grey with their reasons. (A BIOS test with
  good reason: the parser is new code with many cases.)
- `tb_atapi` new sections (P3): a 4-track `.cue` disc in 4 files, fragmented (raw MODE1 data, audio, a PREGAP gap):
  READ TOC formats 0 / 1 / 2 in LBA and MSF against discimg.py's table; READ of every data sector, byte for byte, raw
  MODE1 and MODE2 and cooked, across extent ends inside a sector; READ into audio and across into it (5/64h); READ
  CAPACITY; the existing sections unchanged.
- `tb_cdaudio` (P4): the SD model with a random delay per command (and a long write busy now and then): play across
  two audio tracks and a gap, every sample at the output compared with the image (none lost or repeated); pause /
  resume / stop / play MSF / play past the lead-out / start in a data track; READ SUB-CHANNEL positions and the status
  sequence (13h once, then 15h); CD reads and hard disk reads and writes all through a play: their data byte for byte,
  the underrun counter 0 with the SD model at the real card's speed; an underrun forced with a 300 ms write busy:
  silence, position held, counter 1; disc change and DEVICE RESET stop the play.
- `sb16` mixer test: the CD input at volumes 0 / C0h / F8h, the output switches, the clamp with all three loud, the
  reset value.
- Mutants for each new piece (scheduler preemption, position counter, track lookup, raw offset, FIFO pointers, the
  mixer gain), each caught.
- Board: Windows 98 CD Player on an audio disc (tracks, times, pause, skip); a DOS game with CD music under MSCDEX
  while it loads (and in Windows); a Redump `.cue` with per-track `.bin`s copied by a file manager; copying a large
  file to C: while music plays (no dropout).

## 9. Open points

1. CD audio needs the board's room (section 7). If the first build misses timing or does not fit: READ TOC format 2
   goes first. (Agreed 14 Dec 2026. The current-disc track list was dropped already: commands read the pool.)
