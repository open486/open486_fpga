#!/bin/bash
# q2bench.exe under Wine with a stand-in for the game: three normal runs over older logs, and three that die at once.
#   make benchtest      (each time in a new folder under /tmp)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); t=$(mktemp -d); echo "in $t"
export WINEPREFIX=$t/wine WINEDEBUG=-all DISPLAY= WINEDLLOVERRIDES='mscoree,mshtml='
for m in ok die; do
    mkdir -p "$t/$m/baseq2"; cp "$here/q2bench.exe" "$here/glide2x.dll" "$t/$m/"
    i686-w64-mingw32-gcc -O1 -o "$t/$m/quake2.exe" "$here/q2stub.c"
    echo 'int main(void) { return 0; }' | i686-w64-mingw32-gcc -x c -o "$t/$m/notepad.exe" -      # Wine's would stay open
done
printf 'old 1 fps\nold 2 fps\n' > "$t/ok/baseq2/qconsole.log"; echo stale > "$t/ok/NULLGLID.TXT"; echo older > "$t/ok/RESULT.TXT"
wineboot -i > /dev/null 2>&1
(cd "$t/ok" && wine q2bench.exe) > "$t/ok.out" & a=$!
(cd "$t/die" && STUB=die wine q2bench.exe) > "$t/die.out" & b=$!
wait $a; wait $b
r=$t/ok/RESULT.TXT; cat "$t/ok.out" "$r"
[ "$(grep -c ' fps' "$r")" -ge 6 ]; grep -q 'block 1 mode 1' "$r"; grep -q 'block 1 mode 0' "$r"
if grep -qE 'old|stale' "$r"; then echo "FAIL: older results in RESULT.TXT"; exit 1; fi
grep -q older "$t/ok/RESULT.000"; grep -q 'old 1' "$t/ok/baseq2/"[Qq][Cc]*.000; grep -q stale "$t/ok/NULLGLID.000"
[ "$(grep -c 'no result' "$t/die/RESULT.TXT")" = 3 ]
echo "benchtest OK"
