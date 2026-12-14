#!/bin/bash
# Build the Windows 2000 / XP install CD (ISO9660 + Joliet) for the PC's CD-ROM drive
# (tools/sdcard.py add <card> open486xp.iso; docs/CDROM_SETUP.md):
#   DRV\          everything INSTALL.CMD copies to C:\ARTY: the display driver (ARTYSVGA.SYS, ARTYDISP.DLL,
#                 ARTYSVGA.INF), O486NE.INF, O486SB16.INF, the installer ARTYINST.EXE, GDITEST.EXE, BSOD.EXE
#   INSTALL.CMD   installs all three drivers (ARTYINST), then offers the restart; AUTORUN.INF offers it on insertion
#   TEST.CMD      board test of the display driver (all modes, GDITEST, cursor)
#   O486NE.INF, O486SB16.INF   also on the top level, for installing by hand (Add Hardware > Have Disk)
#   README.TXT    this folder's README.md
#
#   drivers/winxp/mkiso.sh [OUT.iso] [DRV_DIR]     (defaults: ./open486xp.iso, drivers/winxp/bin)
#
# DRV_DIR holds the built display driver (make bin, or make B=... DEFS=-DNOLOG for a board build).
# Uses xorriso, genisoimage or mkisofs, whichever is installed (in that order).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
out=${1:-open486xp.iso}
drv=${2:-$here/bin}

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

mkdir "$stage/DRV"
for f in ARTYSVGA.SYS ARTYDISP.DLL ARTYSVGA.INF ARTYINST.EXE GDITEST.EXE BSOD.EXE; do
    [ -f "$drv/$f" ] || { echo "mkiso.sh: $drv/$f missing (make bin)" >&2; exit 1; }
    cp "$drv/$f" "$stage/DRV/$f"
done
# Windows wants CR LF; keep the 8.3 upper-case names (the disc is also readable from DOS).
for f in O486NE.INF O486SB16.INF; do
    sed 's/\r$//; s/$/\r/' "$here/$f" > "$stage/$f"
    cp "$stage/$f" "$stage/DRV/$f"
done
for f in INSTALL.CMD TEST.CMD AUTORUN.INF; do
    sed 's/\r$//; s/$/\r/' "$here/cd/$f" > "$stage/$f"
done
sed 's/\r$//; s/$/\r/' "$here/README.md" > "$stage/README.TXT"

opts=(-V O486XP -J -r -o "$out" "$stage")
if command -v xorriso >/dev/null; then
    xorriso -as mkisofs -quiet "${opts[@]}"
elif command -v genisoimage >/dev/null; then
    genisoimage -quiet "${opts[@]}"
elif command -v mkisofs >/dev/null; then
    mkisofs -quiet "${opts[@]}"
else
    echo "mkiso.sh: none of xorriso, genisoimage, mkisofs is installed" >&2
    exit 1
fi
echo "wrote $out ($(stat -c %s "$out") bytes)"
