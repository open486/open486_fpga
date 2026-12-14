#!/usr/bin/env python3
"""Boot a Windows 95 disk image in QEMU without a window, for display-driver tests.

  w95run.py IMAGE OUTDIR [--seconds N] [--shots T1,T2,...]

QEMU runs the ISA-only 486 (like the board's PC) with its standard VGA (ASVGA at
0x1CE, framebuffer at 0xE0000000). Written to OUTDIR:
  debugcon.txt   bytes the guest wrote to port 0xE9 (driver log)
  vbe.txt        ASVGA register accesses (QEMU trace)
  shot_<t>.png   screenshots at the given times (seconds)
"""
import argparse, os, socket, subprocess, time


def monitor(sock, cmd):
    s = socket.socket(socket.AF_UNIX); s.connect(sock); s.settimeout(1)
    try:
        s.recv(4096)
    except socket.timeout:
        pass
    s.sendall((cmd + '\n').encode()); time.sleep(0.5)
    s.close()


def main():
    p = argparse.ArgumentParser()
    p.add_argument('image')
    p.add_argument('outdir')
    p.add_argument('--seconds', type=int, default=150)
    p.add_argument('--shots', default='60,100,150')
    p.add_argument('--keys', default='', help='T:key,... e.g. 110:ret  (QEMU sendkey names)')
    a = p.parse_args()
    out = os.path.abspath(a.outdir)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        os.remove(os.path.join(out, f))
    sock = os.path.join(out, 'mon.sock')
    q = subprocess.Popen([
        'qemu-system-i386', '-M', 'isapc', '-cpu', '486', '-m', '128', '-icount', 'shift=4,align=off',
        '-drive', 'file=%s,format=raw,if=none,id=hd0' % os.path.abspath(a.image),
        '-device', 'ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=1015,heads=16,secs=63',
        '-boot', 'c', '-nic', 'none', '-vga', 'std', '-display', 'none',
        '-debugcon', 'file:' + os.path.join(out, 'debugcon.txt'),
        '-trace', 'vga_vbe_write,file=' + os.path.join(out, 'vbe.txt'),
        '-monitor', 'unix:%s,server,nowait' % sock])
    t0 = time.time()
    events = [(int(x), 'shot') for x in a.shots.split(',') if x]
    events += [(int(k.split(':')[0]), k.split(':', 1)[1]) for k in a.keys.split(',') if k]
    events.sort()
    try:
        for t, ev in events:
            while time.time() - t0 < t:
                if q.poll() is not None:
                    raise SystemExit('qemu exited')
                time.sleep(1)
            if ev == 'shot':
                monitor(sock, 'screendump %s -f png' % os.path.join(out, 'shot_%03d.png' % t))
            else:
                monitor(sock, 'sendkey ' + ev)
        while time.time() - t0 < a.seconds:
            time.sleep(1)
    finally:
        try:
            monitor(sock, 'quit')
        except OSError:
            pass
        try:
            q.wait(10)
        except subprocess.TimeoutExpired:
            q.kill()
    log = open(os.path.join(out, 'debugcon.txt'), 'rb').read().decode('ascii', 'replace')
    print('---- debugcon (%d bytes)' % len(log)); print(log[-3000:])
    vbe = open(os.path.join(out, 'vbe.txt')).read().splitlines() if os.path.exists(os.path.join(out, 'vbe.txt')) else []
    print('---- ASVGA writes: %d' % len(vbe))
    for l in vbe[-30:]:
        print(l)


if __name__ == '__main__':
    main()
