# Drivers

| Folder | For | Contents |
|---|---|---|
| [win95/](win95/README.md) | Windows 95 | display driver + mini-VDD (our own), PATCH48K (Sound Blaster at 48 kHz); prebuilt files and the CD `bin/open486w95.iso` |
| [winxp/](winxp/README.md) | Windows 2000 / XP | display driver (our own), NE2000 and SB16 INFs, an installer for all three; prebuilt files and the CD `bin/open486xp.iso` |

Each folder's README is a step-by-step guide: putting the CD on the PC (tools/sdcard.py), installing, checking,
undoing. Each folder's `make bin` rebuilds its `bin/` and CD. The Sound Blaster, NE2000 and other cards otherwise use Windows' own drivers.
