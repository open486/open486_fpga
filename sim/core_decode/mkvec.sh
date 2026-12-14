#!/usr/bin/env bash
# decoder test vectors from generated lockstep programs: sim/core_decode/mkvec.sh DIR...
set -u
specs=()
for f in "$@"; do
    as --32 -o /tmp/dec_$$.o "$f.S" 2>/dev/null || continue
    s=$(nm /tmp/dec_$$.o | awk '$3=="pm32"{print $1}'); e=$(nm /tmp/dec_$$.o | awk '$3=="done"{print $1}')
    if [ -n "$s" ]; then specs+=("$f.bin:0x$s:0x$e:i386"); else specs+=("$f.bin:0x0:0x$e:i8086"); fi
done
rm -f /tmp/dec_$$.o
python3 "$(dirname "$0")/mkvec.py" vectors.txt "${specs[@]}"
