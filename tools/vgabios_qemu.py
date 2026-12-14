#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Run the vgadump test (bios/vga/test) in QEMU with a given VGA BIOS.

    vgabios_qemu.py VGABIOS OUTDIR [--disk build/rom/vga/vgadump_disk.img] [--timeout 300]

VGABIOS: a 32 KB (or larger) option ROM file, or
'sea' (SeaVGABIOS isavga, QEMU's own), 'own' (build/rom/vga/vgabios.bin).
QEMU (isapc, 486, std VGA, SeaBIOS) boots the disk; the ROM is given to QEMU as
vgabios.bin in a private -L directory (QEMU loads vgaroms/vgabios.bin for isa-vga).
Written to OUTDIR: dump.txt (the test's port 0xE9 output), shot_<nn>.ppm (screendump at each
"SHOT nn" line). The disk image is copied first; the original is never written.
"""
import argparse, os, shutil, socket, subprocess, sys, tempfile, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
NAMED = {
    'sea':  '/usr/share/seabios/vgabios-isavga.bin',
    'own':  os.path.join(ROOT, 'build/rom/vga/vgabios.bin'),
}


def monitor(sock, cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock)
    s.settimeout(1)
    try:
        s.recv(4096)
    except socket.timeout:
        pass
    s.sendall((cmd + '\n').encode())
    time.sleep(0.2)
    try:
        s.recv(4096)
    except socket.timeout:
        pass
    s.close()


def main():
    p = argparse.ArgumentParser()
    p.add_argument('vgabios')
    p.add_argument('outdir')
    p.add_argument('--disk', default=os.path.join(ROOT, 'build/rom/vga/vgadump_disk.img'))
    p.add_argument('--timeout', type=int, default=300)
    p.add_argument('--icount', action='store_true', help='-icount shift=4 (slower, deterministic)')
    a = p.parse_args()
    rom = NAMED.get(a.vgabios, a.vgabios)
    out = os.path.abspath(a.outdir)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        if f.startswith('shot_') or f in ('dump.txt',):
            os.remove(os.path.join(out, f))
    tmp = tempfile.mkdtemp(prefix='vgaq_')
    try:
        shutil.copy('/usr/share/seabios/bios.bin', os.path.join(tmp, 'bios.bin'))
        shutil.copy(rom, os.path.join(tmp, 'vgabios.bin'))
        disk = os.path.join(tmp, 'disk.img')
        shutil.copy(a.disk, disk)
        sock = os.path.join(tmp, 'mon.sock')
        dbg = os.path.join(out, 'dump.txt')
        cmd = ['qemu-system-i386', '-M', 'isapc', '-cpu', '486', '-m', '16', '-L', tmp,
               '-vga', 'std', '-display', 'none', '-nic', 'none',
               '-drive', 'file=%s,format=raw,if=ide,index=0' % disk, '-boot', 'c',
               '-debugcon', 'file:' + dbg, '-monitor', 'unix:%s,server,nowait' % sock]
        if a.icount:
            cmd += ['-icount', 'shift=4,align=off']
        q = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        t0 = time.time()
        seen = 0
        ok = False
        try:
            while time.time() - t0 < a.timeout:
                if q.poll() is not None:
                    print('qemu exited', file=sys.stderr)
                    break
                time.sleep(0.05)
                if not os.path.exists(dbg):
                    continue
                lines = open(dbg, 'rb').read().decode('latin-1').split('\n')
                for line in lines[seen:-1]:
                    line = line.strip()
                    if line.startswith('SHOT '):
                        monitor(sock, 'screendump %s' % os.path.join(out, 'shot_%s.ppm' % line.split()[1]))
                    if line == 'END':
                        ok = True
                seen = max(seen, len(lines) - 1)
                if ok:
                    break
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
        print('%s: %s, %d lines, %.0f s' % (a.vgabios, 'END' if ok else 'NO END', seen, time.time() - t0))
        sys.exit(0 if ok else 1)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    main()
