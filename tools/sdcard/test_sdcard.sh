#!/bin/bash
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# Tests for tools/sdcard.py on disk image files (no card, no root):
#   the MBR bytes in sdcard.py = mbr.S assembled; setup with each file system (fsck.fat / ntfsinfo);
#   images read back equal and contiguous; add / remove; the cdroms command on a card with a partition;
#   the MBR code boots partition 1 in QEMU (SeaBIOS, LBA path).
# Usage: tools/sdcard/test_sdcard.sh WORKDIR      (a disk directory, not /tmp: images are sparse, up to 4 GB)
set -u
D=$(cd "$(dirname "$0")" && pwd)
T="$D/../sdcard.py"
W=${1:?work directory}
mkdir -p "$W" && cd "$W" || exit 1
fail=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; fail=1; }

# 1. the embedded MBR code
as --32 -o mbr.o "$D/mbr.S" && ld -m elf_i386 -Ttext=0x600 --oformat binary -o mbr.bin mbr.o || exit 1
python3 - "$T" mbr.bin <<'EOF' && ok "MBR_CODE = mbr.S" || bad "MBR_CODE differs from mbr.S"
import sys, importlib.util
s = importlib.util.spec_from_file_location('sdcard', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if m.MBR_CODE == open(sys.argv[2], 'rb').read() and len(m.MBR_CODE) <= 440 else 1)
EOF

head -c 5000000 /dev/urandom > a.iso
head -c 70000 /dev/urandom > "Long name, more than eight characters - Ünïcode.iso"
head -c 300000 /dev/urandom > b.iso

part() { python3 -c "
import struct,sys; m=open('$1','rb').read(512); s,c=struct.unpack_from('<II',m,446+16*($2-1)+8); print(s,c,m[446+16*($2-1)+4])"; }
extract() { read s c t < <(part "$1" "$2"); dd if="$1" of="$3" bs=512 skip=$s count=$c conv=sparse status=none; }

# 2. setup, each file system
for fs in fat32 ntfs fat16 none; do
    rm -f c_$fs.img; truncate -s 4G c_$fs.img
    if ! python3 "$T" setup c_$fs.img --pc-size 2G --pc-fs $fs --yes a.iso "Long name, more than eight characters - Ünïcode.iso" > setup_$fs.out 2>&1; then
        bad "setup $fs: $(tail -2 setup_$fs.out)"; continue
    fi
    read s c t < <(part c_$fs.img 1)
    exp=$(case $fs in fat32) echo 12;; ntfs|none) echo 7;; fat16) echo 6;; esac)
    [ "$t" = "$exp" ] && [ "$s" = 2048 ] && ok "setup $fs: partition 1 type $t at 2048" || bad "setup $fs: partition 1 type $t start $s"
    read s2 c2 t2 < <(part c_$fs.img 2)
    # CDROMS ends where the BIOS's disk and Windows NT's whole cylinders agree: 4 GB card -> 4 x 2,056,320 sectors
    [ "$t2" = 28 ] && [ $((s2 % 8192)) = 0 ] && [ $((s2 + c2)) = 8225280 ] && ok "setup $fs: CDROMS 1Ch, 4 MiB aligned, ends at 8225280" \
        || bad "setup $fs: CDROMS type $t2 start $s2 count $c2"
    extract c_$fs.img 1 p1_$fs.img
    case $fs in
        fat32|fat16) fsck.fat -n p1_$fs.img > fsck1_$fs.out 2>&1 && ok "setup $fs: fsck.fat on C:" || bad "setup $fs: fsck.fat on C: $(tail -3 fsck1_$fs.out)"
              python3 -c "
import struct; b=open('p1_$fs.img','rb').read(512); print(struct.unpack_from('<HHI',b,0x18))" | grep -q "(63, 128, 2048)" \
                  && ok "setup $fs: boot sector 63 sectors / 128 heads / hidden 2048" || bad "setup $fs: FAT geometry fields" ;;
        ntfs) ntfsinfo -m p1_$fs.img > ntfs.out 2>&1 && grep -q "Volume Name: PC" ntfs.out && ok "setup ntfs: ntfsinfo reads C:" || bad "setup ntfs: ntfsinfo $(tail -3 ntfs.out)"
              python3 -c "
import struct; b=open('p1_ntfs.img','rb').read(512); print(struct.unpack_from('<HHI',b,0x18))" | grep -q "(63, 128, 2048)" \
                  && ok "setup ntfs: boot sector 63 sectors / 128 heads (the BIOS's for 2 GB) / hidden 2048" || bad "setup ntfs: NTFS geometry fields" ;;
        none) [ -z "$(head -c 1048576 p1_none.img | tr -d '\0' | head -c 1)" ] && ok "setup none: C: left blank" || bad "setup none: C: not blank" ;;
    esac
    [ $fs = fat16 ] && { [ $c = $((2047 * 2048)) ] && ok "setup fat16: partition 2047 MB" || bad "setup fat16: $c sectors"; }
    [ $fs = fat32 ] || continue
    extract c_fat32.img 2 p2.img
    fsck.fat -n -l p2.img > fsck2.out 2>&1 && ok "CDROMS: fsck.fat clean" || bad "CDROMS: fsck.fat $(tail -3 fsck2.out)"
    grep -q "Long name, more than eight characters - Ünïcode.iso" fsck2.out && ok "CDROMS: long name" || bad "CDROMS: long name missing"
    python3 - "$T" <<'PY' && ok "CDROMS: the first image starts at cluster 3 (right after the root directory)" || bad "CDROMS: first image not at cluster 3"
import sys, importlib.util
s = importlib.util.spec_from_file_location('sdcard', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
d = m.Disk('c_fat32.img'); f = m.Fat32(d, m.find_cdroms(d)['start'])
sys.exit(0 if [e['clus'] for e in f.entries() if e['name'] == 'a.iso'] == [3] else 1)
PY
    grep -q "less than the required minimum" fsck2.out && bad "CDROMS: too few clusters for FAT32" || ok "CDROMS: enough clusters for FAT32"
    rm -f small.img; truncate -s 3G small.img     # CDROMS of about 1 GB: smaller clusters
    python3 "$T" setup small.img --pc-size 2G --pc-fs none --yes > small.out 2>&1 && extract small.img 2 p2s.img \
        && fsck.fat -n -v p2s.img > fsck_small.out 2>&1 && ! grep -q "less than the required minimum" fsck_small.out \
        && ok "small CDROMS: still FAT32 ($(grep -o '[0-9]* bytes per cluster' fsck_small.out))" || bad "small CDROMS: $(tail -3 fsck_small.out)"
done

# 2b. disk_end: the BIOS's disk (last end up to 1008-sector cylinders, at most the card / 32 GiB) = the end, and
#     whole cylinders for NT (255 heads and the BIOS's heads), for a range of card sizes
python3 - "$T" <<'PY' && ok "disk_end: BIOS disk = CDROMS end = whole NT cylinders, 1-64 GB cards" || bad "disk_end"
import sys, importlib.util
s = importlib.util.spec_from_file_location('sdcard', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
for card in list(range(2000000, 140000000, 977777)) + [60518400, 62333952, 7744512, 15523840, 31116288]:
    e = m.disk_end(card)
    d = m.bios_disk([{'start': 2048, 'count': e - 2048}], card)
    h = m.bios_heads(d)
    assert d == e and e % (255 * 63) == 0 and e % (h * 63) == 0 and e % 1008 == 0 and e <= min(card, m.HDS_CAP), card
    assert e // (h * 63) <= 1024 or h == 255, card
    assert min(card, m.HDS_CAP) - e < 63 * 32640, card
PY

# 2c. floppy images: listed on their own, with their kind; a wrong size and a write protected one say so; add / remove
rm -f fl.img; truncate -s 4G fl.img; truncate -s 1474560 "Boot disk.img"; truncate -s 1720320 dmf.IMA; truncate -s 1000000 odd.img
python3 "$T" setup fl.img --pc-size 2G --pc-fs none --yes a.iso > fl0.out 2>&1
python3 "$T" add fl.img --force-device "Boot disk.img" dmf.IMA odd.img > fl1.out 2>&1
python3 - "$T" <<'PY'
import sys, importlib.util
s = importlib.util.spec_from_file_location('sdcard', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
d = m.Disk('fl.img', write=True); f = m.Fat32(d, m.find_cdroms(d)['start'])
for e in f.entries():
    if e['name'] == 'Boot disk.img':
        o = e['slots'][-1]; b = bytearray(d.read(o, 32)); b[11] |= 1; d.write(o, bytes(b))
d.sync()
PY
python3 "$T" show fl.img > fl2.out 2>&1
grep -q "Floppies (0):" fl0.out && grep -q "Floppies (3):" fl2.out && grep -q "Discs (1):" fl2.out && ! grep -q "note:" fl1.out \
    && grep -q "Boot disk.img  *1.44 MB  (write protected)" fl2.out && grep -q "dmf.IMA  *1.68 MB$" fl2.out \
    && grep -q "odd.img .*cannot be used" fl2.out && ok "floppies: listed, kinds, notes" || bad "floppies: $(cat fl1.out fl2.out)"
python3 "$T" remove fl.img --force-device dmf.IMA > /dev/null 2>&1; python3 "$T" show fl.img | grep -q "Floppies (2):" \
    && ok "floppies: remove" || bad "floppies: remove"

# 3. read back through the kernel (udisks, read-only loop), if available
if command -v udisksctl > /dev/null; then
    L=$(udisksctl loop-setup -r -f c_fat32.img 2>/dev/null | grep -o '/dev/loop[0-9]*')
    if [ -n "$L" ]; then
        sleep 2
        M=$(udisksctl mount -b ${L}p2 2>/dev/null | sed -n 's/.* at //p'); M=${M%.}
        if [ -n "$M" ] && cmp -s a.iso "$M/a.iso" && cmp -s "Long name, more than eight characters - Ünïcode.iso" "$M/Long name, more than eight characters - Ünïcode.iso"; then
            ok "kernel mount: images read back equal"
        else bad "kernel mount: images differ or not mounted ($M)"; fi
        [ "$(lsblk -no LABEL ${L}p2)" = CDROMS ] && ok "kernel: label CDROMS" || bad "kernel: label"
        udisksctl unmount -b ${L}p2 > /dev/null 2>&1; udisksctl loop-delete -b $L > /dev/null 2>&1
    fi
fi

# 4. add / remove / contiguity
python3 "$T" add c_fat32.img b.iso > add.out 2>&1 && grep -q "b.iso" add.out && ok "add" || bad "add $(tail -2 add.out)"
python3 "$T" add c_fat32.img b.iso > add2.out 2>&1 && bad "add: a second b.iso was accepted" || ok "add: refuses a duplicate"
python3 "$T" remove c_fat32.img a.iso > rm.out 2>&1 && grep -q removed rm.out && ok "remove" || bad "remove $(cat rm.out)"
python3 "$T" show c_fat32.img > show.out 2>&1
grep -q "a.iso" show.out && bad "remove: a.iso still listed" || ok "remove: gone from the list"
grep -q "pieces" show.out && bad "an image is fragmented" || ok "images in one piece"
head -c 5000000 /dev/urandom > c.iso         # exactly a.iso's clusters: fills its hole, before b.iso
python3 "$T" add c_fat32.img c.iso > add3.out 2>&1 && ok "add into the hole" || bad "add into the hole $(tail -2 add3.out)"
python3 "$T" show c_fat32.img > show2.out 2>&1
grep -q "pieces" show2.out && bad "an image is fragmented after add / remove" || ok "images in one piece after add / remove"
extract c_fat32.img 2 p2b.img
fsck.fat -n p2b.img > fsck3.out 2>&1 && ok "after add / remove: fsck.fat clean" || bad "after add / remove: $(tail -3 fsck3.out)"

# 5. cdroms: a card with one FAT32 partition (as an old Windows 98 card) gets CDROMS after it, the PC's kept
rm -f old.img; truncate -s 2G old.img
printf 'label: dos\nstart=63, size=1000000, type=c, bootable\n' | sfdisk -q old.img
mkfs.fat -F 32 -I --offset=63 -h 63 old.img $((1000000 / 2)) > /dev/null
before=$(dd if=old.img bs=512 skip=63 count=1000000 status=none | md5sum)
python3 "$T" cdroms old.img --yes > cd.out 2>&1 && ok "cdroms: added" || bad "cdroms: $(tail -2 cd.out)"
after=$(dd if=old.img bs=512 skip=63 count=1000000 status=none | md5sum)
[ "$before" = "$after" ] && ok "cdroms: the PC partition is untouched" || bad "cdroms: the PC partition changed"
grep -q "CDROMS" cd.out && grep -q "1001390\|hard disk of" cd.out && ok "cdroms: found by show" || bad "cdroms: not found"
python3 "$T" cdroms old.img --yes > cd2.out 2>&1 && bad "cdroms: a second one was made" || ok "cdroms: refuses a second"

# 6. the MBR code boots partition 1 (QEMU / SeaBIOS: the INT 13h extensions path)
as --32 -o vbr.o "$D/vbrtest.S" && ld -m elf_i386 -Ttext=0x7C00 --oformat binary -o vbr.bin vbr.o || exit 1
cp --sparse=always c_none.img boot.img
python3 - <<'EOF'
b = bytearray(open('vbr.bin', 'rb').read()); b += bytes(510 - len(b)) + b'\x55\xAA'
with open('boot.img', 'r+b') as f: f.seek(2048 * 512); f.write(b)
EOF
rm -f e9.out
timeout 30 qemu-system-i386 -display none -no-reboot -drive file=boot.img,format=raw,if=ide \
    -debugcon file:e9.out -device isa-debug-exit,iobase=0xf4,iosize=1 > /dev/null 2>&1
[ "$(cat e9.out 2>/dev/null)" = "VBR OK" ] && ok "MBR boots partition 1 (QEMU)" || bad "MBR boot in QEMU: '$(cat e9.out 2>/dev/null)'"

# 7. refuses a partition / a mounted or fixed disk
python3 "$T" setup /dev/null --yes > dev.out 2>&1 && bad "setup /dev/null accepted" || ok "refuses a non-disk device"

[ $fail = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $fail
