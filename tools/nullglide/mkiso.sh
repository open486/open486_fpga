#!/bin/bash
# The benchmark CD for the PC (docs/NULLGLIDE.md): the Quake II demo's files, our glide2x.dll, Q2BENCH and INSTALL.BAT.
#   tools/nullglide/mkiso.sh q2-314-demo-x86.exe [OUT.iso]      (needs 7z and xorriso; run make first)
# No settings file: the demo version opens hardly any loose files. Started without other + commands it runs its own alias d1,
# which plays q2demo1.dm2 in a loop.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); demo=$1; out=${2:-$here/build/q2null.iso}
[ -f "$here/glide2x.dll" ] && [ -f "$here/q2bench.exe" ] || { echo "run make in $here first" >&2; exit 1; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
7z x -y -o"$t/x" "$demo" 'Install/Data/*' > /dev/null
s=$t/cd; mkdir -p "$s/Q2/baseq2" "$(dirname "$out")"; d=$t/x/Install/Data
cp "$d"/*.dll "$d/quake2.exe" "$here/glide2x.dll" "$s/Q2/"
cp "$d/DOCS/license.txt" "$d/DOCS/readme.txt" "$s/Q2/"
cp -r "$d/baseq2/." "$s/Q2/baseq2/"
crlf() { sed 's/\r$//; s/$/\r/' "$1" > "$2"; }
cp "$here/q2bench.exe" "$s/Q2/Q2BENCH.EXE"; cp "$here/q2bench.exe" "$s/Q2BENCH.EXE"; crlf "$here/cd/INSTALL.BAT" "$s/INSTALL.BAT"
xorriso -as mkisofs -quiet -V Q2NULL -J -r -o "$out" "$s"
echo "wrote $out ($(stat -c %s "$out") bytes)"
