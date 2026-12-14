#!/usr/bin/env python3
"""Read and write files in the FAT16 partition of a raw disk image (MBR, first partition).

  fat16.py IMAGE ls  [DOSDIR]           list a directory (default: root)
  fat16.py IMAGE get DOSPATH HOSTFILE   copy a file out
  fat16.py IMAGE put HOSTFILE DOSPATH   copy a file in (replaces an existing file, keeping
                                        its attributes and any long-name entries; creates it
                                        in a free slot of the directory otherwise)

DOS paths use backslashes or slashes, 8.3 names, any case: WINDOWS\\SYSTEM\\BOXVMINI.DRV.
Only use this on an image that no emulator has open.
"""
import struct, sys, time


class Fat16:
    def __init__(self, path):
        self.f = open(path, 'r+b')
        mbr = self._read(0, 512)
        if mbr[510:512] != b'\x55\xAA':
            raise SystemExit('no MBR signature')
        self.base = struct.unpack_from('<I', mbr, 0x1BE + 8)[0] * 512
        bs = self._read(self.base, 512)
        (self.bps, self.spc, self.res, self.nfats, self.rootn, tot16, _, self.spf) = \
            struct.unpack_from('<HBHBHHBH', bs, 11)
        tot = tot16 or struct.unpack_from('<I', bs, 32)[0]
        self.csize = self.bps * self.spc
        self.fat_off = self.base + self.res * self.bps
        self.root_off = self.fat_off + self.nfats * self.spf * self.bps
        self.data_off = self.root_off + self.rootn * 32
        self.nclus = (tot - self.res - self.nfats * self.spf - self.rootn * 32 // self.bps) // self.spc + 2
        if self.nclus < 4085 or self.nclus >= 65525:
            raise SystemExit('not FAT16 (%d clusters)' % self.nclus)
        self.fat = bytearray(self._read(self.fat_off, self.spf * self.bps))

    # ---- raw access
    def _read(self, off, n):
        self.f.seek(off); return self.f.read(n)

    def _write(self, off, b):
        self.f.seek(off); self.f.write(b)

    def _clus_off(self, c):
        return self.data_off + (c - 2) * self.csize

    def _next(self, c):
        return struct.unpack_from('<H', self.fat, 2 * c)[0]

    def _set(self, c, v):
        struct.pack_into('<H', self.fat, 2 * c, v)

    def chain(self, c):
        out = []
        while 2 <= c < 0xFFF8:
            out.append(c); c = self._next(c)
        return out

    # ---- directories: list of (offset of the 32-byte entry, entry bytes)
    def _dir_slots(self, clus):
        if clus == 0:
            return [self.root_off + 32 * i for i in range(self.rootn)]
        return [self._clus_off(c) + 32 * i for c in self.chain(clus) for i in range(self.csize // 32)]

    @staticmethod
    def _name83(name):
        name = name.upper()
        base, _, ext = name.partition('.')
        if not base or len(base) > 8 or len(ext) > 3:
            raise SystemExit('not an 8.3 name: ' + name)
        return base.ljust(8).encode() + ext.ljust(3).encode()

    def _find(self, clus, name):
        n83 = self._name83(name)
        for off in self._dir_slots(clus):
            e = self._read(off, 32)
            if e[0] == 0:
                break
            if e[0] != 0xE5 and e[11] != 0x0F and e[:11] == n83:
                return off, e
        return None, None

    def _walk(self, dospath):
        parts = [p for p in dospath.replace('/', '\\').split('\\') if p]
        clus = 0
        for p in parts[:-1]:
            off, e = self._find(clus, p)
            if e is None or not e[11] & 0x10:
                raise SystemExit('no directory ' + p)
            clus = struct.unpack_from('<H', e, 26)[0]
        return clus, parts[-1] if parts else None

    def ls(self, dospath=''):
        clus = 0
        if dospath:
            c, last = self._walk(dospath + '\\x')
            clus = c
        for off in self._dir_slots(clus):
            e = self._read(off, 32)
            if e[0] == 0:
                break
            if e[0] == 0xE5 or e[11] == 0x0F or e[11] & 0x08:
                continue
            name = e[:8].decode(errors='replace').rstrip() + ('.' + e[8:11].decode(errors='replace').rstrip() if e[8:11].strip() else '')
            print('%-12s %s %8d' % (name, '<DIR>' if e[11] & 0x10 else '     ', struct.unpack_from('<I', e, 28)[0]))

    def get(self, dospath):
        clus, name = self._walk(dospath)
        off, e = self._find(clus, name)
        if e is None:
            raise SystemExit('not found: ' + dospath)
        size = struct.unpack_from('<I', e, 28)[0]
        data = b''.join(self._read(self._clus_off(c), self.csize) for c in self.chain(struct.unpack_from('<H', e, 26)[0]))
        return data[:size]

    def put(self, dospath, data):
        dclus, name = self._walk(dospath)
        off, e = self._find(dclus, name)
        if e is not None:
            if e[11] & 0x10:
                raise SystemExit(dospath + ' is a directory')
            for c in self.chain(struct.unpack_from('<H', e, 26)[0]):
                self._set(c, 0)
            ent = bytearray(e)
        else:
            off = None
            for o in self._dir_slots(dclus):
                b = self._read(o, 1)[0]
                if b in (0x00, 0xE5):
                    off = o; break
            if off is None:
                raise SystemExit('directory full')
            ent = bytearray(32)
            ent[:11] = self._name83(name)
            ent[11] = 0x20
        # allocate clusters (first fit)
        need = (len(data) + self.csize - 1) // self.csize
        clus, c = [], 2
        while len(clus) < need:
            if c >= self.nclus:
                raise SystemExit('disk full')
            if self._next(c) == 0:
                clus.append(c)
            c += 1
        for i, c in enumerate(clus):
            self._set(c, clus[i + 1] if i + 1 < len(clus) else 0xFFFF)
            chunk = data[i * self.csize:(i + 1) * self.csize]
            self._write(self._clus_off(c), chunk.ljust(self.csize, b'\0'))
        t = time.localtime()
        dtime = (t.tm_hour << 11) | (t.tm_min << 5) | (t.tm_sec // 2)
        ddate = ((t.tm_year - 1980) << 9) | (t.tm_mon << 5) | t.tm_mday
        struct.pack_into('<HHHI', ent, 22, dtime, ddate, clus[0] if clus else 0, len(data))
        self._write(off, bytes(ent))
        for i in range(self.nfats):
            self._write(self.fat_off + i * self.spf * self.bps, bytes(self.fat))
        self.f.flush()


if __name__ == '__main__':
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    fs = Fat16(sys.argv[1])
    cmd = sys.argv[2]
    if cmd == 'ls':
        fs.ls(sys.argv[3] if len(sys.argv) > 3 else '')
    elif cmd == 'get':
        open(sys.argv[4], 'wb').write(fs.get(sys.argv[3]))
    elif cmd == 'put':
        fs.put(sys.argv[4], open(sys.argv[3], 'rb').read())
    else:
        raise SystemExit(__doc__)
