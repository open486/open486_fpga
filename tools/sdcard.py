#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Set up an SD card for the board: the PC's hard disk, then a CDROMS partition with the disc images.

  sudo tools/sdcard.py list                       the removable disks this computer sees
  sudo tools/sdcard.py show  DEVICE               the card's partitions, its discs and its floppy images
  sudo tools/sdcard.py setup DEVICE [ISO ...]     ERASE the card and lay it out (asks the questions below)
  sudo tools/sdcard.py cdroms DEVICE              add CDROMS in the free space after the PC's partitions
                                                  (keeps them: for a card that already has an install)
  sudo tools/sdcard.py add   DEVICE ISO ...       copy disc images into CDROMS (.iso; .cue / .chd become an .iso
                                                  of their data track: tools/discimg.py), and floppy
                                                  images for drive A: (.img / .ima; docs/FLOPPY.md)
  sudo tools/sdcard.py remove DEVICE NAME ...     delete disc or floppy images from CDROMS

setup's questions (or give them as options):
  --pc-size SIZE      the PC's hard disk, e.g. 16G or 8000M (the rest of the card is CDROMS)
  --pc-fs FS          fat32  DOS 7.1 / Windows 95 OSR2 / 98 / ME, and 2000 / XP
                      ntfs   Windows 2000 / XP (Setup: "Leave the current file system intact")
                      fat16  DOS 6.22 / Windows 95 (a 2 GB partition; the rest of the disk stays free)
                      none   an empty partition for the OS installer to format
  --yes               don't ask to confirm (the device name otherwise has to be typed)
  --visible           CDROMS as type 0Ch, not hidden (1Ch); Windows 9x / DOS then give it a drive letter

DEVICE is the whole card (/dev/sdb, /dev/mmcblk0), not a partition; or a disk image file.
Layout: [ MBR ][ PC disk: partition 1 from 1 MiB, active ][ CDROMS: FAT32, 32 KB clusters, label CDROMS ]
The board's BIOS ends the PC's hard disk where CDROMS starts. Images are copied in one piece (contiguous).
Linux only (needs mkfs.fat; mkntfs for NTFS). Writing to a card needs root.
"""
import argparse, datetime, fcntl, os, re, struct, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import discimg                                  # noqa: E402  (.iso / .cue / .chd: tools/discimg.py)

SECTOR = 512
MiB = 1 << 20
PC_START = 2048                     # partition 1 at 1 MiB (SD erase-block aligned)
CD_ALIGN = 4 * MiB // SECTOR        # CDROMS on a 4 MiB boundary
CD_CLUSTER_SECTORS = 64             # 32 KB clusters (the BIOS walks every image's chain at power-up)
CDROMS_TYPE_HIDDEN, CDROMS_TYPE = 0x1C, 0x0C
FAT32_TYPES = (0x0B, 0x0C, 0x1B, 0x1C)
FAT16_MAX = 2047 * MiB // SECTOR
HDS_CAP = 67108864                  # the BIOS's largest disk: 32 GiB
BLKGETSIZE64, BLKRRPART = 0x80081272, 0x125F

# mbr.S assembled (as --32; ld -m elf_i386 -Ttext=0x600 --oformat binary); test_sdcard.sh checks it
MBR_CODE = bytes.fromhex(
    'fa31c08ed0bc007c8ed88ec0fbfcbe007cbf0006b90001f3a550681e06cb8816'
    '0907bdbe07b90400807e0080740a83c510e2f5bebc06eb73bf0300b441bbaa55'
    '8a160907cd13722881fb55aa7522f6c101741d668b460866a30107c706fb0601'
    '00bef906b4428a160907cd137326eb148a76018b4e02bb007cb801028a160907'
    'cd13731031c08a160907cd134f75acbed006eb17813efe7d55aabee006750c89'
    'ee8a1609076a0068007ccbac84c07409b40ebb0700cd10ebf2f4ebfd4e6f2061'
    '637469766520706172746974696f6e004469736b2072656164206572726f7200'
    '4d697373696e67206f7065726174696e672073797374656d0010000100007c00'
    '00000000000000000080')

FS_CHOICES = [
    ('fat32', 'FAT32  - DOS 7.1, Windows 95 OSR2 / 98 / ME; also 2000 / XP'),
    ('ntfs',  'NTFS   - Windows 2000 / XP (in Setup choose "Leave the current file system intact")'),
    ('fat16', 'FAT16  - DOS 6.22, Windows 95 (first edition): a 2 GB partition, the rest left free'),
    ('none',  'none   - an empty partition; the OS installer formats it'),
]


def die(msg):
    sys.exit('sdcard.py: ' + msg)


# ---------------------------------------------------------------- the device

class Disk:
    def __init__(self, path, write=False):
        self.path = path
        self.block = os.path.exists(path) and not os.path.isfile(path)
        try:
            self.fd = os.open(path, os.O_RDWR if write else os.O_RDONLY)
        except PermissionError:
            die('%s: permission denied (run with sudo)' % path)
        except OSError as e:
            die('%s: %s' % (path, e.strerror))
        if self.block:
            self.size = struct.unpack('Q', fcntl.ioctl(self.fd, BLKGETSIZE64, b'\0' * 8))[0]
        else:
            self.size = os.fstat(self.fd).st_size
        self.sectors = self.size // SECTOR

    def read(self, off, n):
        return os.pread(self.fd, n, off)

    def write(self, off, b):
        while b:
            k = os.pwrite(self.fd, b, off)
            off += k
            b = b[k:]

    def sync(self):
        os.fsync(self.fd)

    def reread(self):
        if self.block:
            try:
                fcntl.ioctl(self.fd, BLKRRPART)
            except OSError:
                print('(the kernel did not re-read the partition table; unplug and replug the card to see it)')

    def close(self):
        os.close(self.fd)


def check_device(path, force):
    """A whole removable disk, not mounted; or an image file."""
    if not os.path.exists(path):
        die('%s: no such device or file' % path)
    if os.path.isfile(path):
        return
    name = os.path.basename(os.path.realpath(path))
    sysd = '/sys/block/' + name
    if not os.path.isdir(sysd):
        die('%s is not a whole disk (give /dev/sdX or /dev/mmcblkN, not a partition)' % path)
    rem = open(sysd + '/removable').read().strip() == '1'
    tran = subprocess.run(['lsblk', '-dno', 'TRAN', '/dev/' + name], capture_output=True, text=True).stdout.strip()
    if not (rem or tran in ('usb', 'mmc') or name.startswith('mmcblk')) and not force:
        die('%s does not look like a removable card (transport "%s"); --force-device if you are sure' % (path, tran))
    for line in open('/proc/mounts'):
        dev = line.split()[0]
        if dev.startswith('/dev/' + name):
            die('%s is mounted (%s on %s): unmount it first: sudo umount /dev/%s?*'
                % (path, dev, line.split()[1], name))


# ---------------------------------------------------------------- MBR

def bios_heads(total):
    """The BIOS's LBA-assisted translation: the fewest heads giving <= 1024 cylinders of 63 sectors."""
    for h in (16, 32, 64, 128, 255):
        if total // (h * 63) <= 1024:
            return h
    return 255


def disk_end(card):
    """Where the last partition (CDROMS) ends, so that the PC's disk is exactly that long for everyone.
    The BIOS makes the disk the last partition's end, up to a whole cylinder of the drive's 16 x 63 sectors, never past
    the card or 32 GiB (docs/SYS_BIOS.md "Hard disk size"); Windows NT counts only whole cylinders of the BIOS's
    geometry (or 255 heads) and rejects a partition table with an entry past that ("Partition1 [Unknown]"). So the end
    is a multiple of 63 x lcm(16, 255, the BIOS's heads): 125 MB steps above 8 GB, 1 GB steps below."""
    top = min(card, HDS_CAP) // 1008 * 1008
    for unit in (63 * 4080, 63 * 32640):        # lcm(16, 255) with 255 BIOS heads; lcm(16, 32, 64, 128, 255) below
        end = top // unit * unit
        if unit == 63 * 32640 or end > 1024 * 255 * 63:
            return end


def bios_disk(parts, card):
    """The size the BIOS gives the PC's disk for this partition table (Auto)."""
    if not parts:
        return min(card, HDS_CAP) // 1008 * 1008
    end = max(p['start'] + p['count'] for p in parts)
    return min(-(-end // 1008) * 1008, min(card, HDS_CAP) // 1008 * 1008)


def chs(lba, heads):
    c, r = divmod(lba, heads * 63)
    h, s = divmod(r, 63)
    if c > 1023:
        return b'\xFE\xFF\xFF'
    return bytes([h, ((c >> 2) & 0xC0) | (s + 1), c & 0xFF])


def entry(boot, ptype, start, count, heads):
    return bytes([0x80 if boot else 0]) + chs(start, heads) + bytes([ptype]) + chs(start + count - 1, heads) + \
        struct.pack('<II', start, count)


def read_parts(disk):
    mbr = disk.read(0, SECTOR)
    if mbr[510:512] != b'\x55\xAA':
        return None
    parts = []
    for i in range(4):
        e = mbr[446 + 16 * i: 462 + 16 * i]
        start, count = struct.unpack_from('<II', e, 8)
        if e[4] and count:
            parts.append({'n': i + 1, 'boot': e[0] == 0x80, 'type': e[4], 'start': start, 'count': count})
    return parts


def write_mbr(disk, entries, keep_code=True):
    old = disk.read(0, SECTOR)
    code = old[:440] if keep_code and old[510:512] == b'\x55\xAA' and any(old[:440]) else \
        MBR_CODE + bytes(440 - len(MBR_CODE))
    sig = old[440:444] if any(old[440:444]) else os.urandom(4)
    table = b''.join(entries) + bytes(16 * (4 - len(entries)))
    disk.write(0, code + sig + b'\0\0' + table + b'\x55\xAA')


# ---------------------------------------------------------------- formatting

def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        die('%s failed:\n%s%s' % (cmd[0], r.stdout, r.stderr))


def mkfs_fat(disk, start, count, bits, label, heads, cluster=None):
    cmd = ['mkfs.fat', '-F', str(bits), '-I', '--offset=%d' % start, '-h', str(start), '-g', '%d/63' % heads,
           '-n', label]
    if cluster:
        cmd += ['-s', str(cluster)]
    run(cmd + [disk.path, str(count * SECTOR // 1024)])


def mkfs_ntfs(disk, start, count, heads, label):
    """mkntfs has no offset option: format a sparse file of the partition's size, copy its data in."""
    with tempfile.TemporaryDirectory(dir='/var/tmp') as td:
        img = os.path.join(td, 'ntfs.img')
        with open(img, 'wb') as f:
            f.truncate(count * SECTOR)
        run(['mkntfs', '-Q', '-F', '-p', str(start), '-H', str(heads), '-S', '63', '-s', '512', '-L', label, img])
        fd = os.open(img, os.O_RDONLY)
        pos, end = 0, count * SECTOR
        try:
            while pos < end:
                try:
                    pos = os.lseek(fd, pos, os.SEEK_DATA)
                except OSError:
                    break
                hole = os.lseek(fd, pos, os.SEEK_HOLE)
                while pos < hole:
                    b = os.pread(fd, min(8 * MiB, hole - pos), pos)
                    disk.write(start * SECTOR + pos, b)
                    pos += len(b)
        finally:
            os.close(fd)


def zero(disk, start, count):
    z = bytes(min(count, 2048) * SECTOR)
    while count > 0:
        n = min(count, 2048)
        disk.write(start * SECTOR, z[:n * SECTOR])
        start += n
        count -= n


# ---------------------------------------------------------------- FAT32 (the CDROMS partition)

def lfn_checksum(short):
    s = 0
    for c in short:
        s = (((s & 1) << 7) + (s >> 1) + c) & 0xFF
    return s


class Fat32:
    def __init__(self, disk, start):
        self.disk, self.base = disk, start * SECTOR
        bs = disk.read(self.base, SECTOR)
        bps, self.spc, res, nfats = struct.unpack_from('<HBHB', bs, 11)
        tot, self.spf = struct.unpack_from('<II', bs, 32)
        self.root, = struct.unpack_from('<I', bs, 44)
        if bps != 512 or bs[510:512] != b'\x55\xAA' or self.spf == 0:
            die('the CDROMS partition is not FAT32')
        self.nfats = nfats
        self.csize = self.spc * SECTOR
        self.fat_off = self.base + res * SECTOR
        self.data_off = self.fat_off + nfats * self.spf * SECTOR
        self.nclus = (tot - res - nfats * self.spf) // self.spc
        self.fat = list(struct.unpack('<%dI' % (self.nclus + 2), disk.read(self.fat_off, (self.nclus + 2) * 4)))
        self.dirty = set()

    def coff(self, c):
        return self.data_off + (c - 2) * self.csize

    def chain(self, c):
        out = []
        while 2 <= c < 0x0FFFFFF8 and len(out) <= self.nclus:
            out.append(c)
            c = self.fat[c] & 0x0FFFFFFF
        return out

    def setfat(self, c, v):
        self.fat[c] = (self.fat[c] & 0xF0000000) | v
        self.dirty.add(c * 4 // SECTOR)

    def flush(self):
        raw = struct.pack('<%dI' % len(self.fat), *self.fat)
        for s in sorted(self.dirty):
            b = raw[s * SECTOR:(s + 1) * SECTOR]
            b += bytes(SECTOR - len(b))
            for i in range(self.nfats):
                self.disk.write(self.fat_off + i * self.spf * SECTOR + s * SECTOR, b)
        self.dirty.clear()
        fsi = self.base + SECTOR                # FSInfo: the free count; next free unknown
        b = bytearray(self.disk.read(fsi, SECTOR))
        if b[0:4] == b'RRaA':
            b[488:496] = struct.pack('<II', self.free_clusters(), 0xFFFFFFFF)
            self.disk.write(fsi, bytes(b))

    def free_run(self, n):
        """The first run of n free clusters (contiguous images)."""
        run_start, run = 0, 0
        for c in range(2, self.nclus + 2):
            if self.fat[c] & 0x0FFFFFFF == 0:
                if run == 0:
                    run_start = c
                run += 1
                if run == n:
                    return run_start
            else:
                run = 0
        return None

    def free_clusters(self):
        return sum(1 for c in range(2, self.nclus + 2) if self.fat[c] & 0x0FFFFFFF == 0)

    # root directory: [(slot offsets, long name, short entry bytes, entry offset)]
    def entries(self):
        out, lfn, slots = [], {}, []
        for c in self.chain(self.root):
            data = self.disk.read(self.coff(c), self.csize)
            for i in range(0, self.csize, 32):
                e, off = data[i:i + 32], self.coff(c) + i
                if e[0] == 0:
                    return out
                if e[0] == 0xE5:
                    lfn, slots = {}, []
                    continue
                if e[11] == 0x0F:
                    seq = e[0] & 0x1F
                    lfn[seq] = (e[1:11] + e[14:26] + e[28:32]).decode('utf-16-le', 'replace')
                    slots.append(off)
                    continue
                name = ''.join(lfn[k] for k in sorted(lfn)).split('\0')[0] if lfn else None
                if not name:
                    base, ext = e[0:8].decode('latin-1').rstrip(), e[8:11].decode('latin-1').rstrip()
                    name = base + ('.' + ext if ext else '')
                out.append({'name': name, 'attr': e[11], 'short': e[0:11], 'off': off, 'slots': slots + [off],
                            'clus': (struct.unpack_from('<H', e, 20)[0] << 16) | struct.unpack_from('<H', e, 26)[0],
                            'size': struct.unpack_from('<I', e, 28)[0]})
                lfn, slots = {}, []
        return out

    def free_slots(self, k):
        """k consecutive free 32-byte slots in the root directory (grows it by a cluster if needed)."""
        clus = self.chain(self.root)
        run = []
        for c in clus:
            data = self.disk.read(self.coff(c), self.csize)
            for i in range(0, self.csize, 32):
                if data[i] in (0, 0xE5):
                    run.append(self.coff(c) + i)
                    if len(run) == k:
                        return run
                else:
                    run = []
        c = self.free_run(1)
        if c is None:
            die('CDROMS is full (no room to grow its directory)')
        self.setfat(clus[-1], c)
        self.setfat(c, 0x0FFFFFFF)
        self.disk.write(self.coff(c), bytes(self.csize))
        return (run + [self.coff(c) + 32 * i for i in range(k)])[:k]

    def short_name(self, name, taken):
        stem, _, ext = name.rpartition('.') if '.' in name else (name, '', '')
        clean = lambda s: re.sub(r'[^A-Z0-9!#$%&\'()\-@^_`{}~]', '', s.upper())
        stem, ext = clean(stem) or 'DISC', clean(ext)[:3]
        for i in range(1, 1000000):
            tail = '~%d' % i
            sn = (stem[:8 - len(tail)] + tail).ljust(8).encode() + ext.ljust(3).encode()
            if sn not in taken:
                return sn
        die('no free short name')

    def add(self, src, name):
        """Copy a discimg.Disc (or a file) in as NAME, in one piece."""
        if isinstance(src, str):
            src = discimg.Disc(name, os.path.getsize(src), discimg.file_chunks(src), [])
        size = src.size
        if size >= 1 << 32:
            die('%s: 4 GB or more does not fit in FAT32' % name)
        ents = self.entries()
        if any(e['name'].lower() == name.lower() for e in ents):
            die('%s is already on the card (remove it first)' % name)
        n = max(1, -(-size // self.csize))
        first = self.free_run(n)
        if first is None:
            die('%s: no room for it in one piece (%d MB; %d MB free in all)'
                % (name, size >> 20, self.free_clusters() * self.csize >> 20))
        pos, done = self.coff(first), 0
        for b in src.chunks():
            if done + len(b) > size:
                die('%s: the source is longer than it said' % name)
            self.disk.write(pos, b)
            pos += len(b)
            done += len(b)
            print('\r  %s: %d of %d MB' % (name, done >> 20, size >> 20), end='', flush=True)
        print()
        if done != size:
            die('%s: the source ended early (%d of %d bytes)' % (name, done, size))
        for c in range(first, first + n):
            self.setfat(c, c + 1 if c < first + n - 1 else 0x0FFFFFFF)
        short = self.short_name(name, {e['short'] for e in ents})
        units = name.encode('utf-16-le')
        units = [units[i:i + 2] for i in range(0, len(units), 2)]
        nl = -(-len(units) // 13)               # 13 characters per entry; a 0000h end mark if there's room,
        if len(units) % 13:                     # then FFFFh padding
            units.append(b'\0\0')
        units += [b'\xFF\xFF'] * (nl * 13 - len(units))
        slots = self.free_slots(nl + 1)
        ck = lfn_checksum(short)
        for i in range(nl):                     # LFN entries, last part first
            seq = nl - i
            u = units[(seq - 1) * 13: seq * 13]
            e = bytes([seq | (0x40 if i == 0 else 0)]) + b''.join(u[0:5]) + b'\x0F\0' + bytes([ck]) + \
                b''.join(u[5:11]) + b'\0\0' + b''.join(u[11:13])
            self.disk.write(slots[i], e)
        now = datetime.datetime.now()
        t = (now.hour << 11) | (now.minute << 5) | (now.second // 2)
        d = ((now.year - 1980) << 9) | (now.month << 5) | now.day
        e = short + bytes([0x20, 0, 0]) + struct.pack('<HHHHHHHI', t, d, d, first >> 16, t, d, first & 0xFFFF, size)
        self.disk.write(slots[nl], e)
        self.flush()

    def remove(self, name):
        for e in self.entries():
            if e['name'].lower() == name.lower() and not e['attr'] & 0x18:
                for off in e['slots']:
                    self.disk.write(off, b'\xE5')
                for c in self.chain(e['clus']):
                    self.setfat(c, 0)
                self.flush()
                return True
        return False

    def images(self, exts):
        """The root directory's files with one of these extensions: (name, size, pieces, attributes), by name."""
        out = []
        for e in self.entries():
            if e['attr'] & 0x18 or not e['name'].lower().endswith(exts):
                continue
            ch = self.chain(e['clus'])
            pieces = 1 + sum(1 for a, b in zip(ch, ch[1:]) if b != a + 1) if ch else 0
            out.append((e['name'], e['size'], pieces, e['attr']))
        return sorted(out, key=lambda x: x[0].lower())

    def discs(self):
        return [x[:3] for x in self.images(('.iso',))]

    def floppies(self):
        return self.images(('.img', '.ima'))


def find_cdroms(disk):
    for p in read_parts(disk) or []:
        if p['type'] in FAT32_TYPES:
            bs = disk.read(p['start'] * SECTOR, SECTOR)
            if bs[71:82] == b'CDROMS     ':
                return p
            try:
                f = Fat32(disk, p['start'])
                if any(e['attr'] & 0x08 and e['short'] == b'CDROMS     ' for e in f.entries()):
                    return p
            except SystemExit:
                pass
    return None


def format_cdroms(disk, start, count, heads):
    spc = CD_CLUSTER_SECTORS                    # 32 KB clusters; smaller on a small partition, which FAT32
    while spc > 1 and count // spc < 65600:     # needs to have 65525 clusters or more (else it reads as FAT16)
        spc //= 2
    mkfs_fat(disk, start, count, 32, 'CDROMS', heads, spc)


def copy_isos(disk, isos):
    p = find_cdroms(disk)
    if not p:
        die('no CDROMS partition on %s (setup or cdroms first)' % disk.path)
    f = Fat32(disk, p['start'])
    for iso in isos:
        try:
            d = discimg.open_disc(iso)
        except discimg.DiscError as e:
            die(str(e))
        try:
            for n in d.notes:
                print('  ' + n)
            f.add(d, d.name)
        finally:
            d.close()


# ---------------------------------------------------------------- commands

TYPES = {0x01: 'FAT12', 0x04: 'FAT16 <32M', 0x05: 'extended', 0x06: 'FAT16', 0x07: 'NTFS / HPFS', 0x0B: 'FAT32',
         0x0C: 'FAT32 LBA', 0x0E: 'FAT16 LBA', 0x0F: 'extended LBA', 0x1B: 'FAT32 hidden', 0x1C: 'FAT32 LBA hidden',
         0x83: 'Linux', 0xEE: 'GPT'}


# The floppy disks the BIOS knows, by the image's size in KB (bios/sys/floppy.S fd_sizes), and its limits
FD_KINDS = {160: '160 KB', 180: '180 KB', 320: '320 KB', 360: '360 KB', 720: '720 KB', 1200: '1.2 MB', 1440: '1.44 MB',
            1680: '1.68 MB', 1722: '1.72 MB', 2880: '2.88 MB'}
FD_MAX, FD_PIECES = 32, 8


def fd_kind(size):
    return FD_KINDS.get(size // 1024) if size % 1024 == 0 else None


def mb(sectors):
    return '%d MB' % (sectors * SECTOR // 1000000)


def human(size):
    """A file size for the disc list: MB, or KB below 1 MB (a small ISO is not '0 MB')."""
    return '%d MB' % (size >> 20) if size >= 1 << 20 else '%d KB' % max(1, -(-size // 1024))


def show(disk):
    print('%s: %s (%d sectors)' % (disk.path, mb(disk.sectors), disk.sectors))
    parts = read_parts(disk)
    if parts is None:
        print('  no MBR partition table')
        return
    cd = find_cdroms(disk)
    for p in parts:
        role = ' CDROMS' if cd and p['n'] == cd['n'] else ''
        print('  %d%s  %-17s start %10d  %9s%s' % (p['n'], '*' if p['boot'] else ' ',
              TYPES.get(p['type'], 'type %02Xh' % p['type']), p['start'], mb(p['count']), role))
    if any(p['type'] == 0xEE for p in parts):
        print('  GPT: the board needs an MBR card')
    if cd:
        d = bios_disk(parts, disk.sectors)
        print('  The PC sees a hard disk of %s, CDROMS included (hidden: no drive letter).' % mb(d))
        if cd['start'] + cd['count'] > d or d % (bios_heads(d) * 63) or d % (255 * 63):
            print('  Warning: CDROMS does not end where Windows 2000 / XP expect (made by hand or by an older sdcard.py):')
            print('  their Setup shows C: as [Unknown]. sdcard.py setup lays the card out again.')
        f = Fat32(disk, cd['start'])
        d = f.discs()
        print('  Discs (%d):' % len(d))
        for name, size, pieces in d:
            print('    %-64s %8s%s' % (name, human(size), '' if pieces <= 1 else '  (%d pieces)' % pieces))
        d = f.floppies()
        print('  Floppies (%d):' % len(d))
        for name, size, pieces, attr in d:
            notes = ['%d pieces' % pieces] if pieces > 1 else []
            if attr & 0x01:
                notes.append('write protected')
            if not fd_kind(size):
                notes.append('cannot be used: not the size of a floppy disk')
            elif pieces > FD_PIECES:
                notes.append('cannot be used: more than %d pieces, copy it again' % FD_PIECES)
            print('    %-64s %8s%s' % (name, fd_kind(size) or human(size), '  (%s)' % '; '.join(notes) if notes else ''))
        if len(d) > FD_MAX:
            print('    The PC lists only %d of them.' % FD_MAX)
        print('  Free: %d MB' % (f.free_clusters() * f.csize >> 20))
    else:
        print('  No CDROMS partition. The PC sees a hard disk of %s.' % mb(bios_disk(parts, disk.sectors)))


def parse_size(s):
    m = re.fullmatch(r'\s*(\d+(?:\.\d+)?)\s*([KMGT]?)i?B?\s*', s, re.I)
    if not m:
        die('size "%s": use e.g. 16G or 8000M' % s)
    return int(float(m.group(1)) * {'': 1, 'K': 1 << 10, 'M': MiB, 'G': 1 << 30, 'T': 1 << 40}[m.group(2).upper()])


def ask(prompt, default=None):
    try:
        a = input(prompt).strip()
    except EOFError:
        die('no answer (give the option on the command line)')
    return a or default


def confirm(disk, what, yes):
    if yes:
        return
    print('\n%s\nType the device name (%s) to go ahead, anything else stops: ' % (what, disk.path), end='')
    if ask('') != disk.path:
        die('stopped; nothing written')


def setup(args):
    check_device(args.device, args.force_device)
    disk = Disk(args.device, write=True)
    show(disk)
    print()
    if disk.sectors < 2 * CD_ALIGN + PC_START:
        die('the card is too small')
    total_mb = disk.sectors * SECTOR // MiB
    pc = args.pc_size
    if pc is None:
        dflt = '%dG' % max(1, min(16, total_mb // 2048))
        pc = ask('Size of the PC\'s hard disk (the rest, about %d MB here, holds the discs) [%s]: '
                 % (total_mb, dflt), dflt)
    pc_bytes = parse_size(pc)
    cd_start = (pc_bytes // SECTOR) // CD_ALIGN * CD_ALIGN
    if cd_start <= PC_START + CD_ALIGN:
        die('the PC disk is too small')
    if cd_start + CD_ALIGN > disk.sectors:
        die('the PC disk leaves no room for CDROMS (card: %d MB)' % total_mb)
    fs = args.pc_fs
    if fs is None:
        print('File system for the PC\'s hard disk:')
        for i, (_, text) in enumerate(FS_CHOICES):
            print('  %d  %s' % (i + 1, text))
        a = ask('Choose 1-%d [1]: ' % len(FS_CHOICES), '1')
        if a not in [str(i + 1) for i in range(len(FS_CHOICES))] + [k for k, _ in FS_CHOICES]:
            die('no such choice')
        fs = FS_CHOICES[int(a) - 1][0] if a.isdigit() else a
    end = disk_end(disk.sectors)
    if cd_start + CD_ALIGN > end:
        die('the PC disk leaves no room for CDROMS (the disk the PC can see: %d MB)' % (end * SECTOR // MiB))
    heads = bios_heads(end)
    pc_count = cd_start - PC_START
    if fs == 'fat16':
        pc_count = min(pc_count, FAT16_MAX)
    cd_count = end - cd_start
    ptype = {'fat32': 0x0C, 'ntfs': 0x07, 'fat16': 0x06 if PC_START + pc_count <= 1024 * heads * 63 else 0x0E,
             'none': 0x07}[fs]
    cd_type = CDROMS_TYPE if args.visible else CDROMS_TYPE_HIDDEN
    plan = ('The new layout of %s:\n'
            '  1*  PC hard disk   %s (%s)%s\n'
            '  2   CDROMS         %s (FAT32, %s)%s\n'
            '%s'
            'EVERYTHING ON THE CARD IS ERASED.' %
            (disk.path, mb(pc_count), fs.upper() if fs != 'none' else 'not formatted',
             '; the rest up to CDROMS is free for FDISK' if pc_count < cd_start - PC_START else '',
             mb(cd_count), 'hidden' if cd_type == CDROMS_TYPE_HIDDEN else 'visible',
             '; then %d image(s) copied in' % len(args.isos) if args.isos else '',
             '      (%s at the end of the card stays unused: the BIOS\'s disk ends on whole cylinders, at most 32 GiB)\n'
             % mb(disk.sectors - end) if disk.sectors - end >= 2 * MiB // SECTOR else ''))
    for iso in args.isos:
        if not os.path.isfile(iso):
            die('%s: no such file' % iso)
    confirm(disk, plan, args.yes)

    print('Writing the partition table')
    zero(disk, 1, PC_START - 1)                 # sectors 1 .. 1 MiB: no old boot sectors left behind
    zero(disk, PC_START, 64)
    zero(disk, cd_start, 64)
    write_mbr(disk, [entry(True, ptype, PC_START, pc_count, heads),
                     entry(False, cd_type, cd_start, cd_count, heads)], keep_code=False)
    disk.sync()
    if fs in ('fat32', 'fat16'):
        print('Formatting the PC disk (%s)' % fs.upper())
        mkfs_fat(disk, PC_START, pc_count, 32 if fs == 'fat32' else 16, 'NO NAME', heads,
                 64 if fs == 'fat16' and pc_count > 1024 * MiB // SECTOR else None)
    elif fs == 'ntfs':
        print('Formatting the PC disk (NTFS)')
        mkfs_ntfs(disk, PC_START, pc_count, heads, 'PC')
    print('Formatting CDROMS')
    format_cdroms(disk, cd_start, cd_count, heads)
    disk.sync()
    if args.isos:
        print('Copying the discs')
        copy_isos(disk, args.isos)
    disk.sync()
    disk.reread()
    print()
    show(disk)
    print('\nDone. In Setup, keep "Hard disk size: Auto"; choose a disc with + / - on the CD-ROM row.')
    print('Needs the BIOS that counts CDROMS inside the disk (POST: "(with CDROMS)").')
    if fs == 'ntfs':
        print('Windows 2000 / XP Setup: pick partition C: and "Leave the current file system intact".')
    print('In an OS installer, leave the second partition (CDROMS, shown as unknown / hidden) alone:')
    print('don\'t delete or format it.')


def cdroms(args):
    check_device(args.device, args.force_device)
    disk = Disk(args.device, write=True)
    show(disk)
    parts = read_parts(disk)
    if parts is None:
        die('no MBR partition table: use setup')
    if find_cdroms(disk):
        die('there is a CDROMS partition already')
    if len(parts) >= 4:
        die('all four partition entries are in use')
    end = max(p['start'] + p['count'] for p in parts) if parts else PC_START
    cd_start = -(-end // CD_ALIGN) * CD_ALIGN
    if cd_start + CD_ALIGN > disk.sectors:
        die('no free space after the last partition (it ends at %s); shrink it first' % mb(end))
    dend = disk_end(disk.sectors)
    if cd_start + CD_ALIGN > dend:
        die('no room for CDROMS after the last partition (it ends at %s)' % mb(end))
    heads = bios_heads(dend)
    cd_count = dend - cd_start
    cd_type = CDROMS_TYPE if args.visible else CDROMS_TYPE_HIDDEN
    confirm(disk, 'A new CDROMS partition: %s from %s to the end of the card. The others are kept.'
            % (mb(cd_count), mb(cd_start)), args.yes)
    zero(disk, cd_start, 64)
    old = disk.read(0, SECTOR)
    used = [i for i in range(4) if old[446 + 16 * i + 4] and struct.unpack_from('<I', old, 446 + 16 * i + 12)[0]]
    slot = [i for i in range(4) if i not in used][0]
    new = bytearray(old)
    new[446 + 16 * slot: 462 + 16 * slot] = entry(False, cd_type, cd_start, cd_count, heads)
    disk.write(0, bytes(new))
    disk.sync()
    format_cdroms(disk, cd_start, cd_count, heads)
    disk.sync()
    disk.reread()
    print()
    show(disk)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0], epilog=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('list')
    p = sub.add_parser('show'); p.add_argument('device')
    p = sub.add_parser('setup'); p.add_argument('device'); p.add_argument('isos', nargs='*')
    p.add_argument('--pc-size'); p.add_argument('--pc-fs', choices=[k for k, _ in FS_CHOICES])
    p.add_argument('--yes', action='store_true'); p.add_argument('--visible', action='store_true')
    p.add_argument('--force-device', action='store_true')
    p = sub.add_parser('cdroms'); p.add_argument('device')
    p.add_argument('--yes', action='store_true'); p.add_argument('--visible', action='store_true')
    p.add_argument('--force-device', action='store_true')
    p = sub.add_parser('add'); p.add_argument('device'); p.add_argument('isos', nargs='+')
    p.add_argument('--force-device', action='store_true')
    p = sub.add_parser('remove'); p.add_argument('device'); p.add_argument('names', nargs='+')
    p.add_argument('--force-device', action='store_true')
    args = ap.parse_args()

    if args.cmd == 'list':
        out = subprocess.run(['lsblk', '-dno', 'NAME,SIZE,TRAN,RM,MODEL'], capture_output=True, text=True).stdout
        print('Removable disks (use the whole disk, e.g. /dev/sdb):')
        for line in out.splitlines():
            f = line.split(None, 4)
            if len(f) >= 4 and (f[3] == '1' or f[2] in ('usb', 'mmc') or f[0].startswith('mmcblk')):
                print('  /dev/' + line)
    elif args.cmd == 'show':
        show(Disk(args.device))
    elif args.cmd == 'setup':
        setup(args)
    elif args.cmd == 'cdroms':
        cdroms(args)
    elif args.cmd == 'add':
        check_device(args.device, args.force_device)
        disk = Disk(args.device, write=True)
        copy_isos(disk, args.isos)
        disk.sync()
        show(disk)
    elif args.cmd == 'remove':
        check_device(args.device, args.force_device)
        disk = Disk(args.device, write=True)
        p = find_cdroms(disk)
        if not p:
            die('no CDROMS partition')
        f = Fat32(disk, p['start'])
        for n in args.names:
            print('  %s: %s' % (n, 'removed' if f.remove(n) else 'not on the card'))
        disk.sync()


if __name__ == '__main__':
    main()
