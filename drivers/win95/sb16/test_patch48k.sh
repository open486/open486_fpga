#!/bin/bash
# Test PATCH48K.COM under dosbox-x (headless) on made-up 18,576-byte files with the original instruction:
# patch (= patch_cspman48k.py's result), again (no change), /U (back to the original), the default path,
# a wrong-size file and wrong bytes (untouched, ERRORLEVEL 2), a missing file (1), a bad option (2).
#   drivers/win95/sb16/test_patch48k.sh PATCH48K.COM WORKDIR
set -euo pipefail
COM=$(realpath "$1"); W=$(realpath -m "$2"); H=$(cd "$(dirname "$0")" && pwd)
rm -rf "$W"; mkdir -p "$W/WINDOWS/SYSTEM"; cp "$COM" "$W/PATCH48K.COM"
python3 - "$W" <<'EOF'
import os, sys
W = sys.argv[1]; r = bytearray(os.urandom(18576)); r[0x2974:0x2974 + 9] = bytes.fromhex('6626817c04c8af0000')
for n in ('ORIG.DLL', 'A.DLL', 'U.DLL', 'WINDOWS/SYSTEM/CSPMAN.DLL'): open(f'{W}/{n}', 'wb').write(r)
open(f'{W}/SIZE.DLL', 'wb').write(r + b'x')
w = bytearray(r); w[0x2975] = 0x27; open(f'{W}/WRONG.DLL', 'wb').write(w); open(f'{W}/WRONG0.DLL', 'wb').write(w)
EOF
{
echo '@echo off'
i=0
for args in "A.DLL" "A.DLL" "/U U.DLL" "U.DLL" "/u U.DLL" "SIZE.DLL" "WRONG.DLL" "NONE.DLL" "" "/X"; do
    i=$((i+1))
    echo "PATCH48K $args > O$i.TXT"
    echo "if errorlevel 3 echo $i 3 >> RC.TXT"
    echo "if errorlevel 3 goto n$i"
    echo "if errorlevel 2 echo $i 2 >> RC.TXT"
    echo "if errorlevel 2 goto n$i"
    echo "if errorlevel 1 echo $i 1 >> RC.TXT"
    echo "if errorlevel 1 goto n$i"
    echo "echo $i 0 >> RC.TXT"
    echo ":n$i"
done
} | sed 's/$/\r/' > "$W/T.BAT"
(cd "$W" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout 120 dosbox-x -silent -nogui -nomenu \
    -c "mount c $W" -c "c:" -c "T.BAT" -c "exit" > dosbox.log 2>&1)
python3 "$H/patch_cspman48k.py" "$W/ORIG.DLL" "$W/PY.DLL" > /dev/null
fail=0
ok() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
rc=$(tr -d '\r' < "$W/RC.TXT" | tr '\n' ' ')
ok "exit codes ($rc)"            '[ "$rc" = "1 0 2 0 3 0 4 0 5 0 6 2 7 2 8 1 9 0 10 2 " ]'
ok "patched = patch_cspman48k.py" 'cmp -s "$W/A.DLL" "$W/PY.DLL"'
ok "default path patched"        'cmp -s "$W/WINDOWS/SYSTEM/CSPMAN.DLL" "$W/PY.DLL"'
ok "/U restores the original"    'cmp -s "$W/U.DLL" "$W/ORIG.DLL"'
ok "wrong-size file untouched"   '[ $(stat -c %s "$W/SIZE.DLL") = 18577 ] && cmp -s <(head -c 18576 "$W/SIZE.DLL") "$W/ORIG.DLL"'
ok "wrong bytes untouched"       'cmp -s "$W/WRONG.DLL" "$W/WRONG0.DLL"'
ok "messages"                    'grep -q "patched: PCM up to 48000" "$W/O1.TXT" && grep -q "already patched" "$W/O2.TXT" && grep -q "cannot open" "$W/O8.TXT"'
[ $fail = 0 ] && echo "ALL PASS" || { echo "FAILED"; exit 1; }
