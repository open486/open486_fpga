#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Disc images for the board's CD-ROM drive (docs/CDROM_AUDIO.md section 4): an image file in, the data the card
gets out.

  .iso         as it is
  .cue         a cue sheet and its .bin files (one for the disc, or one per track as Redump makes them)
  .chd         MAME's compressed disc format, unpacked with MAME's chdman (`chdman extractcd`; Debian / Ubuntu:
               sudo apt install mame-tools) into a cue / bin in $TMPDIR (default /var/tmp), then as a .cue

The card's drive reads data discs (2048-byte sectors) for now: the first track must be data, and it becomes the
.iso. Audio tracks are left out (and counted) until the drive plays them.

  python3 tools/discimg.py IMAGE            what the image holds and what the card would get
  python3 tools/discimg.py IMAGE OUT.iso    write that .iso (to try it in QEMU or a PC emulator)

sdcard.py uses open_disc(): it returns a Disc whose .size bytes .chunks() streams.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

SECTOR = 2048
RAW = 2352
CHUNK = 4 << 20


class DiscError(Exception):
    pass


def msf(s):
    m = re.fullmatch(r'(\d+):(\d+):(\d+)', s)
    if not m:
        raise DiscError('bad time %r (mm:ss:ff)' % s)
    mm, ss, ff = map(int, m.groups())
    if ss >= 60 or ff >= 75:
        raise DiscError('bad time %r' % s)
    return (mm * 60 + ss) * 75 + ff


def fmt_msf(lba):
    return '%02d:%02d:%02d' % (lba // 4500, lba // 75 % 60, lba % 75)


MODES = {                   # cue mode: (bytes per sector in the file, offset of the 2048 data bytes or None: audio)
    'MODE1/2048': (2048, 0),
    'MODE1/2352': (RAW, 16),
    'MODE2/2352': (RAW, 24),    # CD-XA form 1 (form 2 sectors are refused)
    'AUDIO': (RAW, None),
}


class Track:
    def __init__(self, number, mode, path):
        self.number, self.mode, self.path = number, mode, path
        self.ssize, self.doff = MODES[mode]
        self.index = {}             # index number -> sector in its file
        self.pregap = 0             # PREGAP: sectors not in the file
        self.postgap = 0
        self.pre = False            # FLAGS PRE
        self.dcp = False            # FLAGS DCP (digital copy permitted)
        self.start = self.count = None      # disc LBA of INDEX 01, sectors from there to the track's end in its file
        self.fsector = None         # its file sector of INDEX 01

    @property
    def audio(self):
        return self.doff is None


def parse_cue(path):
    """The tracks of a cue sheet, with disc positions; DiscError if it is not something the drive can take."""
    base = os.path.dirname(os.path.abspath(path))
    with open(path, 'rb') as f:
        text = f.read().decode('utf-8-sig', 'replace')     # (a byte order mark is taken)
    tracks, cur_file, files = [], None, []
    for ln, line in enumerate(text.splitlines(), 1):
        w = line.strip()
        if not w:
            continue
        m = re.match(r'(\S+)\s*(.*)$', w)
        kw, rest = m.group(1).upper(), m.group(2)
        try:
            if kw == 'FILE':
                fm = re.fullmatch(r'"([^"]*)"\s+(\S+)', rest) or re.fullmatch(r'(\S+)\s+(\S+)', rest)
                if not fm:
                    raise DiscError('FILE needs a name and a type')
                if fm.group(2).upper() != 'BINARY':
                    raise DiscError('FILE type %s: only BINARY files are taken' % fm.group(2))
                p = os.path.join(base, fm.group(1))
                if not os.path.isfile(p):
                    alt = [n for n in os.listdir(base) if n.lower() == fm.group(1).lower()]
                    if not alt:
                        raise DiscError('%s: no such file next to the cue sheet' % fm.group(1))
                    p = os.path.join(base, alt[0])
                cur_file = p
                files.append(p)
            elif kw == 'TRACK':
                tm = re.fullmatch(r'(\d+)\s+(\S+)', rest)
                if not tm:
                    raise DiscError('TRACK needs a number and a mode')
                mode = tm.group(2).upper()
                if mode not in MODES:
                    raise DiscError('track mode %s is not supported (MODE1/2048, MODE1/2352, MODE2/2352, AUDIO)'
                                    % mode)
                if cur_file is None:
                    raise DiscError('TRACK before any FILE')
                n = int(tm.group(1))
                if n != len(tracks) + 1:
                    raise DiscError('track %d out of order (tracks must be 1, 2, 3, ...)' % n)
                if n > 99:
                    raise DiscError('more than 99 tracks')
                tracks.append(Track(n, mode, cur_file))
            elif kw == 'INDEX':
                im = re.fullmatch(r'(\d+)\s+(\S+)', rest)
                if not im or not tracks:
                    raise DiscError('INDEX outside a track')
                tracks[-1].index[int(im.group(1))] = msf(im.group(2))
            elif kw == 'PREGAP':
                tracks[-1].pregap = msf(rest)
            elif kw == 'POSTGAP':
                tracks[-1].postgap = msf(rest)
            elif kw == 'FLAGS':
                tracks[-1].pre = 'PRE' in rest.upper().split()
                tracks[-1].dcp = 'DCP' in rest.upper().split()
            elif kw == 'REM':
                sm = re.match(r'SESSION\s+(\d+)', rest, re.I)
                if sm and int(sm.group(1)) >= 2:
                    raise DiscError('a second session (multi-session disc) is not supported')
            elif kw in ('CATALOG', 'CDTEXTFILE', 'TITLE', 'PERFORMER', 'SONGWRITER', 'ISRC'):
                pass
            else:
                raise DiscError('unknown line')
        except DiscError as e:
            raise DiscError('%s line %d: %s' % (os.path.basename(path), ln, e))
        except IndexError:
            raise DiscError('%s line %d: %s outside a track' % (os.path.basename(path), ln, kw))
    if not tracks:
        raise DiscError('%s: no tracks' % os.path.basename(path))
    if tracks[0].number != 1:
        raise DiscError('the first track is %d, not 1' % tracks[0].number)
    # disc positions: files one after another; PREGAP / POSTGAP add sectors that are in no file
    for t in tracks:
        if 1 not in t.index:
            raise DiscError('track %d has no INDEX 01' % t.number)
    lba, prev_file, file_lba = 0, None, 0
    for i, t in enumerate(tracks):
        fsize = os.path.getsize(t.path)
        if fsize % t.ssize:
            raise DiscError('%s: %d bytes is not whole %d-byte sectors' % (os.path.basename(t.path), fsize, t.ssize))
        if t.path != prev_file:
            if prev_file is not None:
                lba = file_lba + os.path.getsize(prev_file) // tracks[i - 1].ssize
            file_lba, prev_file = lba, t.path
        lba_extra = sum(x.pregap + x.postgap for x in tracks[:i]) + t.pregap
        t.fsector = t.index[1]
        t.start = file_lba + t.fsector + lba_extra
        # the track ends where the next track's first index starts in the same file, or at the file's end
        nxt = tracks[i + 1] if i + 1 < len(tracks) else None
        if nxt is not None and nxt.path == t.path:
            end = min(nxt.index.values())
        else:
            end = fsize // t.ssize
        if nxt is not None and nxt.path == t.path and t.ssize != nxt.ssize:
            raise DiscError('tracks %d and %d share a file but not a sector size' % (t.number, nxt.number))
        t.count = end - t.fsector
        if t.count <= 0:
            raise DiscError('track %d is empty' % t.number)
    return tracks


def form2_sectors(t, limit=None):
    """MODE2/2352: the file sectors of track t that are form 2 (sub-header byte 2 bit 5)."""
    bad = []
    with open(t.path, 'rb') as f:
        for k in range(t.count if limit is None else min(limit, t.count)):
            f.seek((t.fsector + k) * RAW + 16 + 2)
            if f.read(1)[0] & 0x20:
                bad.append(k)
                if len(bad) > 3:
                    break
    return bad


class Disc:
    """What goes on the card: .name (the card's file name), .size bytes from .chunks(), .notes (lines to print)."""

    def __init__(self, name, size, chunks, notes, cleanup=None):
        self.name, self.size, self._chunks, self.notes, self._cleanup = name, size, chunks, notes, cleanup

    def chunks(self):
        return self._chunks()

    def close(self):
        if self._cleanup:
            self._cleanup()
            self._cleanup = None


def file_chunks(path):
    def gen():
        with open(path, 'rb') as f:
            while True:
                b = f.read(CHUNK)
                if not b:
                    return
                yield b
    return gen


def data_chunks(t):
    """Track t's 2048-byte user data, sector by sector (MODE1/2048: the file as is)."""
    def gen():
        with open(t.path, 'rb') as f:
            f.seek(t.fsector * t.ssize)
            left = t.count
            per = CHUNK // t.ssize
            while left:
                n = min(per, left)
                b = f.read(n * t.ssize)
                if len(b) != n * t.ssize:
                    raise DiscError('%s ended early' % t.path)
                if t.ssize == SECTOR:
                    yield b
                else:
                    yield b''.join(b[k * RAW + t.doff: k * RAW + t.doff + SECTOR] for k in range(n))
                left -= n
    return gen


def from_cue(path, name, cleanup=None):
    tracks = parse_cue(path)
    t = tracks[0]
    if t.audio:
        raise DiscError('track 1 is audio: an audio CD (or audio first, data later): the drive cannot play '
                        'audio yet')
    datas = [x for x in tracks if not x.audio]
    if len(datas) > 1:
        raise DiscError('%d data tracks: only discs with one data track (track 1) are supported' % len(datas))
    if t.mode == 'MODE2/2352':
        bad = form2_sectors(t)
        if bad:
            raise DiscError('track 1 has MODE2 form 2 sectors (video / XA audio): not a plain data track')
    notes = ['%s: data track 1, %d sectors (%d MB)%s' % (os.path.basename(path), t.count, t.count * SECTOR >> 20,
                                                         '' if t.ssize == SECTOR else ', raw sectors cooked to 2048')]
    audio = [x for x in tracks if x.audio]
    if audio:
        secs = sum(x.count for x in audio) // 75
        notes.append('%d audio track%s (%d:%02d) left out: the drive does not play CD audio yet'
                     % (len(audio), '' if len(audio) == 1 else 's', secs // 60, secs % 60))
    return Disc(name, t.count * SECTOR, data_chunks(t), notes, cleanup)


def tmp_dir():
    d = os.environ.get('TMPDIR') or '/var/tmp'
    return d if os.path.isdir(d) else tempfile.gettempdir()


def chd_size(path, chdman):
    r = subprocess.run([chdman, 'info', '-i', path], capture_output=True, text=True)
    if r.returncode:
        raise DiscError('chdman info: %s' % (r.stderr.strip() or r.stdout.strip()))
    m = re.search(r'Logical size:\s*([\d,]+)', r.stdout)
    if not m:
        raise DiscError('chdman info: no logical size')
    if 'CD-ROM' not in r.stdout and 'CHCD' not in r.stdout and 'CHT2' not in r.stdout:
        raise DiscError('%s is not a CD image (a hard disk or DVD CHD?)' % os.path.basename(path))
    return int(m.group(1).replace(',', ''))


def from_chd(path, name):
    chdman = shutil.which('chdman')
    if not chdman:
        raise DiscError('.chd needs MAME\'s chdman: sudo apt install mame-tools (Debian / Ubuntu), '
                        'or convert it to .cue / .bin elsewhere')
    need = chd_size(path, chdman)
    d = tmp_dir()
    free = shutil.disk_usage(d).free
    if free < need + (64 << 20):
        raise DiscError('unpacking needs %d MB in %s, %d MB free (set TMPDIR to a folder on a bigger disk)'
                        % (need >> 20, d, free >> 20))
    w = tempfile.mkdtemp(prefix='discimg.', dir=d)
    cue = os.path.join(w, 'disc.cue')
    print('  %s: unpacking (%d MB) into %s' % (os.path.basename(path), need >> 20, w), flush=True)
    r = subprocess.run([chdman, 'extractcd', '-i', path, '-o', cue, '-ob', os.path.join(w, 'disc.bin')],
                       capture_output=True, text=True)
    if r.returncode:
        shutil.rmtree(w, ignore_errors=True)
        raise DiscError('chdman extractcd: %s' % (r.stderr.strip()[-300:] or 'failed'))
    try:
        return from_cue(cue, name, lambda: shutil.rmtree(w, ignore_errors=True))
    except Exception:
        shutil.rmtree(w, ignore_errors=True)
        raise


def open_disc(path):
    """The Disc for an image file (.iso / .cue / .chd, or a floppy's .img / .ima); DiscError with a message for anything else."""
    if not os.path.isfile(path):
        raise DiscError('%s: no such file' % path)
    base, ext = os.path.splitext(os.path.basename(path))
    ext = ext.lower()
    if ext == '.cue':
        return from_cue(path, base + '.iso')
    if ext == '.chd':
        return from_chd(path, base + '.iso')
    if ext == '.bin':
        raise DiscError('%s: give the .cue sheet that goes with it' % os.path.basename(path))
    # (.img / .ima: a floppy disk for drive A:, copied as it is)
    notes = [] if ext in ('.iso', '.img', '.ima') else ['note: %s: the BIOS lists only .iso discs and .img / .ima floppies'
                                                        % os.path.basename(path)]
    return Disc(os.path.basename(path), os.path.getsize(path), file_chunks(path), notes)


def main():
    if len(sys.argv) not in (2, 3):
        print(__doc__.strip())
        sys.exit(2)
    try:
        d = open_disc(sys.argv[1])
    except DiscError as e:
        sys.exit('discimg: %s' % e)
    try:
        for n in d.notes:
            print(n)
        print('the card gets %s, %d bytes' % (d.name, d.size))
        if len(sys.argv) == 3:
            with open(sys.argv[2], 'wb') as f:
                for b in d.chunks():
                    f.write(b)
            print('wrote %s' % sys.argv[2])
    finally:
        d.close()


if __name__ == '__main__':
    main()
