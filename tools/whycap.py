#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Record a PROFILE_WHY build's profiler while a program runs on the board (docs/CPI_PROFILE.md).

  tools/whycap.py OUT.raw [--port /dev/ttyUSB1] [--seconds N]        stop earlier with Ctrl+C; then tools/whyprof.py OUT.raw

Start it before the program (opening the port can reset the board: wait for the PC to boot after that)."""
import argparse, collections, re, sys, time


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('out'); ap.add_argument('--port', default='/dev/ttyUSB1'); ap.add_argument('--seconds', type=float, default=3600)
    a = ap.parse_args()
    import serial
    s = serial.Serial(); s.port, s.baudrate, s.timeout = a.port, 115200, 0.5
    s.dtr = False; s.rts = False                    # (DTR resets the board, as tools/busstat.py says)
    t0 = t1 = time.time(); n = last = 0; tail = ''
    with open(a.out, 'xb') as f:                    # (never over an older recording)
        s.open()
        print('recording to %s; Ctrl+C ends it' % a.out)
        try:
            while time.time() - t0 < a.seconds:
                b = s.read(4096); f.write(b)
                tail += b.decode('latin1'); k = re.findall(r'%[0-9a-f]{10}\n', tail); n += len(k)
                tail = tail[tail.rfind('%'):] if '%' in tail else ''
                if re.fullmatch(r'%[0-9a-f]{10}\n', tail[:12]): tail = ''
                if time.time() - t1 >= 5:
                    print('\r%5d s  %7d samples (%d a second) ' % (time.time() - t0, n, (n - last) / (time.time() - t1)), end='', flush=True)
                    t1, last = time.time(), n
        except KeyboardInterrupt: pass
    print('\n%d samples in %s' % (n, a.out))
    return 0 if n else 1


if __name__ == '__main__': sys.exit(main())
