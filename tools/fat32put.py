#!/usr/bin/env python3
"""Put files into the FAT32 partition of a raw disk image (no mounting, no root).

  fat32put.py IMAGE HOSTFILE:DOS\\PATH\\NAME.EXT [...]

The image's first MBR partition must be FAT32 (type 0Bh / 0Ch). Each DOS path's directories must exist; the name
is an 8.3 name (it gets no long name). An existing file of that name is overwritten (its clusters freed first).
Both FAT copies are updated; FSInfo's free count is set to "unknown" so Windows recounts it.
For test images only (QEMU copies of Windows 95 disks).
"""
import struct, sys


class Fat32:
    def __init__(self, path):
        self.f = open(path, 'r+b')
        mbr = self.rd(0, 512)
        ptype, lba = mbr[446 + 4], struct.unpack_from('<I', mbr, 446 + 8)[0]
        if ptype not in (0x0B, 0x0C):
            raise SystemExit('first partition is type %02Xh, not FAT32' % ptype)
        self.base = lba * 512
        b = self.rd(self.base, 512)
        self.bps, self.spc, self.rsvd, self.nfat = struct.unpack_from('<HBHB', b, 11)
        self.fatsz, = struct.unpack_from('<I', b, 36)
        self.root, = struct.unpack_from('<I', b, 44)
        self.fsinfo, = struct.unpack_from('<H', b, 48)
        self.csize = self.bps * self.spc
        self.fat0 = self.base + self.rsvd * self.bps
        self.data = self.fat0 + self.nfat * self.fatsz * self.bps
        self.nclus = (struct.unpack_from('<I', b, 32)[0] - (self.data - self.base) // self.bps) // self.spc + 2
        self.fat = bytearray(self.rd(self.fat0, self.fatsz * self.bps))

    def rd(self, off, n):
        self.f.seek(off); return self.f.read(n)

    def wr(self, off, d):
        self.f.seek(off); self.f.write(d)

    def ent(self, c):
        return struct.unpack_from('<I', self.fat, c * 4)[0] & 0x0FFFFFFF

    def setent(self, c, v):
        old = struct.unpack_from('<I', self.fat, c * 4)[0]
        struct.pack_into('<I', self.fat, c * 4, (old & 0xF0000000) | v)

    def chain(self, c):
        out = []
        while 2 <= c < 0x0FFFFFF8:
            out.append(c); c = self.ent(c)
        return out

    def coff(self, c):
        return self.data + (c - 2) * self.csize

    def alloc(self, n):
        got, c = [], 2
        while len(got) < n:
            if c >= self.nclus:
                raise SystemExit('disk full')
            if self.ent(c) == 0:
                got.append(c)
            c += 1
        for a, b in zip(got, got[1:] + [0x0FFFFFFF]):
            self.setent(a, b)
        return got

    def dirents(self, clus):
        for c in self.chain(clus):
            d = self.rd(self.coff(c), self.csize)
            for i in range(0, self.csize, 32):
                yield self.coff(c) + i, d[i:i + 32]

    def find(self, clus, name83):
        for off, e in self.dirents(clus):
            if e[0] == 0:
                return None
            if e[0] != 0xE5 and e[11] != 0x0F and e[:11] == name83:
                return off, e
        return None

    def flush(self):
        for i in range(self.nfat):
            self.wr(self.fat0 + i * self.fatsz * self.bps, self.fat)
        fi = self.base + self.fsinfo * self.bps
        self.wr(fi + 488, struct.pack('<II', 0xFFFFFFFF, 0xFFFFFFFF))
        self.f.flush()


def name83(n):
    n = n.upper()
    base, _, ext = n.partition('.')
    if not base or len(base) > 8 or len(ext) > 3 or any(ch in base + ext for ch in ' "*+,/:;<=>?[\\]|'):
        raise SystemExit('%r is not an 8.3 name' % n)
    return (base.ljust(8) + ext.ljust(3)).encode('ascii')


def put(fs, host, dospath):
    parts = [p for p in dospath.replace('/', '\\').split('\\') if p]
    clus = fs.root
    for d in parts[:-1]:
        hit = fs.find(clus, name83(d))
        if not hit or not hit[1][11] & 0x10:
            raise SystemExit('%s: no directory %s' % (dospath, d))
        e = hit[1]
        clus = struct.unpack_from('<H', e, 20)[0] << 16 | struct.unpack_from('<H', e, 26)[0]
    nm = name83(parts[-1])
    data = open(host, 'rb').read()
    hit = fs.find(clus, nm)
    if hit:
        off, e = hit
        old = struct.unpack_from('<H', e, 20)[0] << 16 | struct.unpack_from('<H', e, 26)[0]
        for c in fs.chain(old):
            fs.setent(c, 0)
    else:
        off = None
        for o, e in fs.dirents(clus):
            if e[0] in (0, 0xE5):
                off = o; break
        if off is None:
            raise SystemExit('%s: directory full' % dospath)
    n = (len(data) + fs.csize - 1) // fs.csize
    cl = fs.alloc(n) if n else []
    for i, c in enumerate(cl):
        fs.wr(fs.coff(c), data[i * fs.csize:(i + 1) * fs.csize].ljust(fs.csize, b'\0'))
    first = cl[0] if cl else 0
    # 2026-12-14 12:00:00 (DOS date/time)
    t, dt = (12 << 11), ((2026 - 1980) << 9) | (12 << 5) | 14
    ent = struct.pack('<11sBBBHHHHHHHI', nm, 0x20, 0, 0, t, dt, dt, first >> 16, t, dt, first & 0xFFFF, len(data))
    fs.wr(off, ent)
    print('%s -> %s (%d bytes, %d clusters)' % (host, dospath, len(data), n))


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    fs = Fat32(sys.argv[1])
    for a in sys.argv[2:]:
        host, _, dos = a.partition(':')
        put(fs, host, dos)
    fs.flush()


if __name__ == '__main__':
    main()
