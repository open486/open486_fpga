#!/usr/bin/env python3
"""Make a CD audio test disc: a .cue with one .bin per track (as Redump lays out games), our own synthesized sound.

  mktestcd.py OUTDIR [--name NAME]

Track 1: data (MODE1/2048, an ISO holding README.TXT). Tracks 2-4: audio, 44.1 kHz 16-bit stereo, 20 s each, each
easy to tell by ear:
  2  a 440 Hz tone, left speaker one second, right the next
  3  a rising C major scale, one note a second, both speakers
  4  1 kHz beeps in groups of four ("track four"), both speakers
Audio tracks after the data track get a 2-second pregap (PREGAP: not in the file), as on real mixed-mode discs.
Copy the whole OUTDIR's files into the root folder of the card's CDROMS partition, names unchanged.
"""
import argparse, math, os, struct, subprocess, sys, tempfile

RATE = 44100
SECT = 2352                     # audio bytes per sector (588 stereo samples)


def tone(f, t):
    return math.sin(2 * math.pi * f * t)


def track2(n):                  # 440 Hz, left / right each second
    for i in range(n):
        t = i / RATE
        v = int(12000 * tone(440, t))
        yield (v, 0) if int(t) % 2 == 0 else (0, v)


def track3(n):                  # C major scale, a note a second
    notes = [261.63, 293.66, 329.63, 349.23, 392.00, 440.00, 493.88, 523.25]
    for i in range(n):
        t = i / RATE
        f = notes[int(t) % 8]
        fade = min(1.0, (t % 1) * 50, (1 - t % 1) * 50)     # no clicks between notes
        v = int(12000 * fade * tone(f, t))
        yield (v, v)


def track4(n):                  # four 1 kHz beeps (0.15 s), then a pause, every 2 s
    for i in range(n):
        t = i / RATE
        p = t % 2.0
        on = p < 1.2 and (p % 0.3) < 0.15
        v = int(12000 * tone(1000, t)) if on else 0
        yield (v, v)


def write_audio(path, gen, seconds):
    n = seconds * RATE
    n -= n % 588                # whole sectors
    with open(path, 'wb') as f:
        buf = bytearray()
        for l, r in gen(n):
            buf += struct.pack('<hh', l, r)
            if len(buf) >= 1 << 20:
                f.write(buf); buf = bytearray()
        f.write(buf)
    assert os.path.getsize(path) % SECT == 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('outdir')
    p.add_argument('--name', default='CDATEST')
    a = p.parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    nm = a.name
    with tempfile.TemporaryDirectory(dir=a.outdir) as tmp:
        with open(os.path.join(tmp, 'README.TXT'), 'w', newline='\r\n') as f:
            f.write('open486 CD audio test disc (tools/sdcard/mktestcd.py)\n\n'
                    'Track 1: this data track.\n'
                    'Track 2: 440 Hz tone, left speaker, then right, each second.\n'
                    'Track 3: a rising C major scale, a note a second.\n'
                    'Track 4: 1 kHz beeps in groups of four.\n')
        iso = os.path.join(a.outdir, '%s (Track 1).bin' % nm)
        subprocess.run(['xorriso', '-as', 'mkisofs', '-quiet', '-V', 'CDATEST', '-o', iso, tmp], check=True)
    for t, gen in ((2, track2), (3, track3), (4, track4)):
        write_audio(os.path.join(a.outdir, '%s (Track %d).bin' % (nm, t)), gen, 20)
    cue = ['FILE "%s (Track 1).bin" BINARY' % nm, '  TRACK 01 MODE1/2048', '    INDEX 01 00:00:00']
    for t in (2, 3, 4):
        cue += ['FILE "%s (Track %d).bin" BINARY' % (nm, t), '  TRACK %02d AUDIO' % t]
        if t == 2:
            cue += ['    PREGAP 00:02:00']
        cue += ['    INDEX 01 00:00:00']
    with open(os.path.join(a.outdir, nm + '.cue'), 'w', newline='\r\n') as f:
        f.write('\n'.join(cue) + '\n')
    print('wrote %s: %s' % (a.outdir, ', '.join(sorted(os.listdir(a.outdir)))))


if __name__ == '__main__':
    sys.exit(main())
