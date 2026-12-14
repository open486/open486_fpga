#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Boot a disk image in QEMU with a chosen VGA BIOS and take screenshots (VGA BIOS acceptance
tests, docs/VGA_BIOS_IMPL.md 3).

    vgabios_boot.py VGABIOS OUTDIR (--hd IMAGE | --fd IMAGE) [--seconds N] [--shots T1,T2,...]
                    [--keys T:key,...] [--icount] [--dir HOSTDIR]

VGABIOS: a ROM file or 'sea' / 'own' (as tools/vgabios_qemu.py). The image is
copied to a temporary directory first - the original is never written. QEMU: isapc, 486,
128 MB, std VGA (ASVGA at 0x1CE, framebuffer at 0xE0000000), SeaBIOS, no network; the
Windows 95 image geometry 1015/16/63 is used for --hd when the image is that size.
--icount: -icount shift=4 (Windows 95 needs it, see docs/PORTING.md).
Written to OUTDIR: shot_<t>.png, montage.png (all shots, 320x240 each, 4 per row),
debugcon.txt (port 0xE9), console.txt (port 0x8888: our BIOSes' console), vbe.txt (ASVGA writes).
"""
import argparse, os, shutil, socket, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import vgabios_qemu  # noqa: E402  (NAMED)
import vgadump_cmp   # noqa: E402  (read_ppm / write_png)


def monitor(sock, cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock)
    s.settimeout(1)
    try:
        s.recv(4096)
    except socket.timeout:
        pass
    s.sendall((cmd + '\n').encode())
    time.sleep(0.4)
    s.close()


def montage(shots, path, tw=320, th=240, per=4):
    rows = (len(shots) + per - 1) // per
    W = per * (tw + 2)
    buf = bytearray(b'\x40\x00\x00' * W * rows * (th + 2))
    for k, (w, h, px) in enumerate(shots):
        ox, oy = (k % per) * (tw + 2), (k // per) * (th + 2)
        for y in range(th):
            sy = y * h // th
            for x in range(tw):
                sx = x * w // tw
                o = ((oy + y) * W + ox + x) * 3
                buf[o:o + 3] = px[(sy * w + sx) * 3:(sy * w + sx) * 3 + 3]
    vgadump_cmp.write_png(path, W, rows * (th + 2), bytes(buf))


def main():
    p = argparse.ArgumentParser()
    p.add_argument('vgabios')
    p.add_argument('outdir')
    p.add_argument('--hd')
    p.add_argument('--fd')
    p.add_argument('--seconds', type=int, default=60)
    p.add_argument('--shots', default='')
    p.add_argument('--keys', default='', help='T:key,... (QEMU sendkey names)')
    p.add_argument('--icount', action='store_true')
    p.add_argument('--sysbios', default='sea',
                   help="system BIOS: 'sea' (SeaBIOS), 'own' (build/rom/sys/sysbios.bin) or a file")
    p.add_argument('--sb16', action='store_true', help='add a Sound Blaster 16 (no audio output)')
    p.add_argument('--dir', help='host directory as a second (FAT, vvfat, writes discarded) hard disk')
    a = p.parse_args()
    rom = vgabios_qemu.NAMED.get(a.vgabios, a.vgabios)
    out = os.path.abspath(a.outdir)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        os.remove(os.path.join(out, f))
    tmp = tempfile.mkdtemp(prefix='vgab_', dir='/tmp')
    try:
        sysb = {'sea': '/usr/share/seabios/bios.bin',
                'own': os.path.join(vgabios_qemu.ROOT, 'build/rom/sys/sysbios.bin')}.get(a.sysbios, a.sysbios)
        shutil.copy(sysb, os.path.join(tmp, 'bios.bin'))
        shutil.copy(rom, os.path.join(tmp, 'vgabios.bin'))
        cmd = ['qemu-system-i386', '-M', 'isapc', '-cpu', '486', '-m', '128', '-L', tmp,
               '-vga', 'std', '-display', 'none', '-nic', 'none',
               '-debugcon', 'file:' + os.path.join(out, 'debugcon.txt'),
               '-chardev', 'file,id=con8888,path=' + os.path.join(out, 'console.txt'),
               '-device', 'isa-debugcon,iobase=0x8888,chardev=con8888',
               '-trace', 'vga_vbe_write,file=' + os.path.join(out, 'vbe.txt'),
               '-monitor', 'unix:%s,server,nowait' % os.path.join(tmp, 'mon.sock')]
        if a.hd:
            hd = os.path.join(tmp, 'hd.img')
            shutil.copy(a.hd, hd)
            geo = ',cyls=1015,heads=16,secs=63' if os.path.getsize(hd) == 1015 * 16 * 63 * 512 else ''
            cmd += ['-drive', 'file=%s,format=raw,if=none,id=hd0' % hd,
                    '-device', 'ide-hd,drive=hd0,bus=ide.0,unit=0' + geo, '-boot', 'c']
        if a.sb16:
            cmd += ['-audiodev', 'none,id=snd0', '-device', 'sb16,audiodev=snd0']
        if a.dir:
            cmd += ['-drive', 'file=fat:%s,format=vvfat,if=none,id=hd1,snapshot=on' % os.path.abspath(a.dir),
                    '-device', 'ide-hd,drive=hd1,bus=ide.0,unit=1']
        if a.fd:
            fd = os.path.join(tmp, 'fd.img')
            shutil.copy(a.fd, fd)
            cmd += ['-drive', 'file=%s,format=raw,if=floppy,index=0' % fd, '-boot', 'a']
        if a.icount:
            cmd += ['-icount', 'shift=4,align=off']
        q = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        sock = os.path.join(tmp, 'mon.sock')
        events = [(int(x), 'shot') for x in a.shots.split(',') if x]
        events += [(int(k.split(':')[0]), k.split(':', 1)[1]) for k in a.keys.split(',') if k]
        events.sort()
        shots = []
        t0 = time.time()
        try:
            for t, ev in events:
                while time.time() - t0 < t:
                    if q.poll() is not None:
                        raise SystemExit('qemu exited')
                    time.sleep(0.2)
                if ev == 'shot':
                    ppm = os.path.join(tmp, 'shot.ppm')
                    monitor(sock, 'screendump ' + ppm)
                    time.sleep(0.3)
                    if os.path.exists(ppm):
                        img = vgadump_cmp.read_ppm(ppm)
                        vgadump_cmp.write_png(os.path.join(out, 'shot_%03d.png' % t), *img)
                        shots.append(img)
                        os.remove(ppm)
                else:
                    monitor(sock, 'sendkey ' + ev)
            while time.time() - t0 < a.seconds:
                if q.poll() is not None:
                    break
                time.sleep(0.5)
        finally:
            try:
                monitor(sock, 'quit')
            except OSError:
                pass
            try:
                q.wait(10)
            except subprocess.TimeoutExpired:
                q.kill()
                q.wait()
        if shots:
            montage(shots, os.path.join(out, 'montage.png'))
        print('done: %s' % ' '.join(sorted(f for f in os.listdir(out) if f.endswith('.png'))))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    main()
