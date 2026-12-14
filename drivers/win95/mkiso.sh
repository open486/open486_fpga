#!/bin/bash
# Build the Windows 95 driver CD (ISO9660 + Joliet; readable from DOS too) for the PC's CD-ROM drive
# (tools/sdcard.py add <card> open486w95.iso; docs/CDROM_SETUP.md):
#   DISPLAY\      ARTYSVGA.INF, ARTYSVGA.DRV, ARTYVDD.VXD, ARTYDD32.DLL: the folder for Display > Have Disk
#   PATCH48K.COM  the Sound Blaster 48 kHz patch (run from MS-DOS mode)
#   README.TXT    this folder's README.md
#
#   drivers/win95/mkiso.sh [OUT.iso] [BIN_DIR]     (defaults: ./open486w95.iso, drivers/win95/bin)
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
out=${1:-open486w95.iso}
bin=${2:-$here/bin}

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

mkdir "$stage/DISPLAY"
for f in ARTYSVGA.INF ARTYSVGA.DRV ARTYVDD.VXD ARTYDD32.DLL; do
    [ -f "$bin/$f" ] || { echo "mkiso.sh: $bin/$f missing (make bin)" >&2; exit 1; }
    cp "$bin/$f" "$stage/DISPLAY/$f"
done
cp "$bin/PATCH48K.COM" "$stage/PATCH48K.COM"
cp "$bin/DDTEST.EXE" "$stage/DDTEST.EXE"
sed 's/\r$//; s/$/\r/' "$here/README.md" > "$stage/README.TXT"

opts=(-V O486W95 -J -r -o "$out" "$stage")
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
