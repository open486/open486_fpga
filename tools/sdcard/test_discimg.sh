#!/bin/bash
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# Tests for tools/discimg.py (.cue / .chd -> the data track's .iso) and `sdcard.py add` with them, on made-up discs:
#   MODE1/2352, MODE1/2048 and MODE2/2352 form 1 data tracks, audio tracks after them (one .bin, or one per track with
#   INDEX 00 pregaps, PREGAP lines), the .iso read back from a card image byte for byte; the discs that must be
#   refused (audio only, form 2, CDG, a second session, two data tracks, a missing / ragged .bin, a bare .bin, 100
#   tracks, a track without INDEX 01); a byte order mark and REM SESSION 01 taken;
#   .chd made by chdman from those cue sheets (skipped if chdman is not installed).
# Usage: tools/sdcard/test_discimg.sh WORKDIR      (a disk directory, not /tmp)
set -u
D=$(cd "$(dirname "$0")" && pwd)
T="$D/../sdcard.py"
I="$D/../discimg.py"
W=${1:?work directory}
mkdir -p "$W" && cd "$W" || exit 1
rm -rf di && mkdir di && cd di || exit 1
fail=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; fail=1; }

# the discs: data.iso (300 sectors of random data) in every sector format, audio tracks of random samples
python3 - <<'EOF' || exit 1
import os, random
random.seed(486)
data = bytes(random.getrandbits(8) for _ in range(300 * 2048))
open('data.iso', 'wb').write(data)
def raw1(k, d):                             # MODE1/2352: sync, MSF header, data, EDC / ECC (random stands in)
    lba = k + 150
    hdr = bytes([0] + [0xFF] * 10 + [0]) + bytes([lba // 4500 // 10 * 16 + lba // 4500 % 10,
          lba // 75 % 60 // 10 * 16 + lba // 75 % 60 % 10, lba % 75 // 10 * 16 + lba % 75 % 10, 1])
    return hdr + d + os.urandom(288)
def raw2(k, d, form2=False):                # MODE2/2352 form 1: sync, header (mode 2), sub-header x2, data, tail
    sub = bytes([0, 0, 0x20 if form2 else 0x08, 0]) * 2
    return raw1(k, b'')[:15] + b'\x02' + sub + d + os.urandom(280)
sec = [data[k * 2048:(k + 1) * 2048] for k in range(300)]
m1 = b''.join(raw1(k, s) for k, s in enumerate(sec))
m2 = b''.join(raw2(k, s) for k, s in enumerate(sec))
aud = [os.urandom(2352 * n) for n in (500, 320, 260)]
# 1. one .bin: data, then 2 audio tracks with INDEX 00 pregaps inside the file
open('one.bin', 'wb').write(m1 + aud[0] + aud[1])
open('one.cue', 'w').write('''FILE "one.bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 00 00:04:00
    INDEX 01 00:06:00
  TRACK 03 AUDIO
    FLAGS PRE
    INDEX 00 %s
    INDEX 01 %s
''' % ('%02d:%02d:%02d' % ((800 - 150) // 4500, (800 - 150) // 75 % 60, (800 - 150) % 75),
       '%02d:%02d:%02d' % (800 // 4500, 800 // 75 % 60, 800 % 75)))
# 2. Redump style: one .bin per track, audio tracks starting with their pregap
open('rd (Track 1).bin', 'wb').write(m1)
for i, a in enumerate(aud):
    open('rd (Track %d).bin' % (i + 2), 'wb').write(a)
cue = 'REM a comment\nCATALOG 0000000000000\nFILE "rd (Track 1).bin" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n'
for i in range(3):
    cue += 'FILE "rd (Track %d).bin" BINARY\n  TRACK %02d AUDIO\n    TITLE "song"\n    INDEX 00 00:00:00\n    INDEX 01 00:02:00\n' % (i + 2, i + 2)
open('rd.cue', 'w').write(cue)
# 3. MODE1/2048 + PREGAP line on track 2 (a pregap not in the file)
open('ck.bin', 'wb').write(data)
open('ck_a.bin', 'wb').write(aud[2])
open('ck.cue', 'w').write('FILE "ck.bin" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\nFILE "ck_a.bin" BINARY\n TRACK 02 AUDIO\n  PREGAP 00:02:00\n  INDEX 01 00:00:00\n')
# 4. MODE2/2352 form 1, data only; one with a form 2 sector
open('xa.bin', 'wb').write(m2)
open('xa.cue', 'w').write('FILE "xa.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n')
bad2 = bytearray(m2); bad2[100 * 2352 + 18] = 0x20
open('xa2.bin', 'wb').write(bytes(bad2))
open('xa2.cue', 'w').write('FILE "xa2.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n')
# refused ones
open('audio.cue', 'w').write('FILE "rd (Track 2).bin" BINARY\n TRACK 01 AUDIO\n  INDEX 01 00:00:00\n')
open('cdg.cue', 'w').write('FILE "rd (Track 2).bin" BINARY\n TRACK 01 CDG\n  INDEX 01 00:00:00\n')
open('sess.cue', 'w').write('REM SESSION 01\nFILE "ck.bin" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\nREM SESSION 02\nFILE "xa.bin" BINARY\n TRACK 02 MODE2/2352\n  INDEX 01 00:00:00\n')
open('two.cue', 'w').write('FILE "ck.bin" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\nFILE "xa.bin" BINARY\n TRACK 02 MODE2/2352\n  INDEX 01 00:00:00\n')
open('miss.cue', 'w').write('FILE "nothere.bin" BINARY\n TRACK 01 MODE1/2352\n  INDEX 01 00:00:00\n')
open('rag.bin', 'wb').write(m1[:-100])
open('rag.cue', 'w').write('FILE "rag.bin" BINARY\n TRACK 01 MODE1/2352\n  INDEX 01 00:00:00\n')
open('order.cue', 'w').write('FILE "ck.bin" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\n TRACK 03 MODE1/2048\n  INDEX 01 00:00:10\n')
# accepted: a byte order mark, REM SESSION 01 (one session)
open('s1.cue', 'w').write('REM SESSION 01\nFILE "ck.bin" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\n')
open('bom.cue', 'wb').write(b'\xef\xbb\xbfREM a comment\r\nFILE "ck.bin" BINARY\r\n TRACK 01 MODE1/2048\r\n  INDEX 01 00:00:00\r\n')
# refused: 100 tracks; a track with no INDEX at all before the next one
open('t100.cue', 'w').write('FILE "rd (Track 2).bin" BINARY\n' + ''.join(' TRACK %02d AUDIO\n  INDEX 01 %02d:00:00\n' % (n, n - 1) for n in range(1, 101)))
open('noidx.cue', 'w').write('FILE "one.bin" BINARY\n TRACK 01 MODE1/2352\n  INDEX 01 00:00:00\n TRACK 02 AUDIO\n TRACK 03 AUDIO\n  INDEX 01 00:10:00\n')
EOF

# discimg.py on each good cue sheet: the .iso = data.iso, the notes
for c in one rd ck xa bom s1; do
    if python3 "$I" $c.cue $c.out.iso > $c.txt 2>&1 && cmp -s $c.out.iso data.iso; then
        ok "discimg $c.cue: the data track = data.iso ($(grep -o 'raw sectors cooked' $c.txt || echo 2048-byte sectors))"
    else
        bad "discimg $c.cue: $(tail -2 $c.txt)"
    fi
done
grep -q "2 audio tracks (0:06) left out" one.txt && ok "one.cue: '2 audio tracks (0:06) left out'" || bad "one.cue notes: $(cat one.txt)"
grep -q "3 audio tracks (0:08) left out" rd.txt && ok "rd.cue: '3 audio tracks (0:08) left out'" || bad "rd.cue notes: $(cat rd.txt)"
grep -q "left out" xa.txt && bad "xa.cue: audio note on a data-only disc" || ok "xa.cue: no audio note"

# the track positions (what the .ocd will need): starts as a drive's TOC has them
python3 - "$I" <<'EOF' && ok "track starts: one 0/450/800, rd 0/450/950/1270, ck 0/450 (PREGAP not in the file)" || bad "track starts wrong"
import sys, importlib.util
s = importlib.util.spec_from_file_location('discimg', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
st = lambda c: [(t.start, t.count) for t in m.parse_cue(c)]
want = {'one.cue': [(0, 300), (450, 200), (800, 320)],          # track 2 ends where track 3's INDEX 00 is (650)
        'rd.cue': [(0, 300), (450, 350), (950, 170), (1270, 110)],
        'ck.cue': [(0, 300), (450, 260)]}
bad = {c: st(c) for c in want if st(c) != want[c]}
print(bad or '', file=sys.stderr)
sys.exit(1 if bad else 0)
EOF

# refused, each with its message
chk() {   # chk FILE 'message part'
    if python3 "$I" "$1" > r.txt 2>&1; then bad "refuse $1: accepted"
    elif grep -q "$2" r.txt; then ok "refuse $1: $(tail -1 r.txt | sed 's/^discimg: //' | cut -c1-90)"
    else bad "refuse $1: $(tail -1 r.txt)"; fi
}
chk audio.cue "track 1 is audio"
chk xa2.cue "form 2"
chk cdg.cue "CDG is not supported"
chk sess.cue "second session"
chk two.cue "2 data tracks"
chk miss.cue "no such file"
chk rag.cue "not whole 2352-byte sectors"
chk order.cue "out of order"
chk t100.cue "more than 99 tracks"
chk noidx.cue "track 2 has no INDEX 01"
chk "rd (Track 1).bin" "give the .cue sheet"

# sdcard.py add: the .iso on a card image, read back equal and in one piece
rm -f card.img; truncate -s 3G card.img
python3 "$T" setup card.img --pc-size 2G --pc-fs none --yes > setup.out 2>&1 || bad "setup: $(tail -2 setup.out)"
if python3 "$T" add card.img one.cue rd.cue > add.out 2>&1; then
    python3 - "$T" <<'EOF' && ok "sdcard.py add one.cue rd.cue: one.iso, rd.iso on the card = data.iso, contiguous" || bad "sdcard.py add: read back differs"
import sys, importlib.util
s = importlib.util.spec_from_file_location('sdcard', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
d = m.Disk('card.img'); f = m.Fat32(d, m.find_cdroms(d)['start'])
want = open('data.iso', 'rb').read()
good = 0
for e in f.entries():
    if e['name'] in ('one.iso', 'rd.iso'):
        ch = f.chain(e['clus'])
        cont = ch == list(range(ch[0], ch[0] + len(ch)))
        good += cont and e['size'] == len(want) and d.read(f.coff(e['clus']), len(want)) == want
sys.exit(0 if good == 2 else 1)
EOF
    grep -q "audio tracks .* left out" add.out && ok "sdcard.py add: prints the audio note" || bad "sdcard.py add: no audio note"
else
    bad "sdcard.py add: $(tail -2 add.out)"
fi
python3 "$T" add card.img audio.cue > add2.out 2>&1 && bad "sdcard.py add audio.cue: accepted" \
    || { grep -q "track 1 is audio" add2.out && ok "sdcard.py add audio.cue: refused" || bad "sdcard.py add audio.cue: $(tail -1 add2.out)"; }

# .chd (chdman)
if command -v chdman > /dev/null; then
    for c in one rd xa; do
        rm -f $c.chd
        chdman createcd -i $c.cue -o $c.chd > /dev/null 2>&1 || { bad "chdman createcd $c.cue"; continue; }
        if TMPDIR=$PWD python3 "$I" $c.chd $c.chd.iso > $c.chd.txt 2>&1 && cmp -s $c.chd.iso data.iso; then
            ok "discimg $c.chd: the data track = data.iso"
        else
            bad "discimg $c.chd: $(tail -2 $c.chd.txt)"
        fi
    done
    ls -d discimg.* > /dev/null 2>&1 && bad "chd: unpack folder left behind" || ok "chd: unpack folder removed"
    TMPDIR=$PWD python3 "$T" add card.img one.chd > addc.out 2>&1 && grep -q "one.iso is already on the card" addc.out \
        && bad "add one.chd: name clash not caught" || true
    TMPDIR=$PWD python3 "$T" remove card.img one.iso > /dev/null 2>&1
    TMPDIR=$PWD python3 "$T" add card.img one.chd > addc.out 2>&1 && ok "sdcard.py add one.chd" || bad "sdcard.py add one.chd: $(tail -2 addc.out)"
else
    echo "SKIP  .chd: chdman is not installed (sudo apt install mame-tools)"
fi

[ $fail = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $fail
