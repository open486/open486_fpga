#!/usr/bin/env python3
"""Show the board's once-a-second bus statistics (debug_monitor heartbeat) as a table.

  busstat.py [PORT] [--baud 115200] [--hz 50000000]

Each heartbeat line is "@<last read address> <POST> WF WR RF RR ST RD ID IO" (hex):
  WF / WR  CPU write beats accepted: framebuffer (0xE0000000+) / everything else
  RF / RR  CPU read requests accepted: framebuffer / everything else
  ST       cycles a memory request waited to be accepted
  RD       cycles waiting for read data
  ID       cycles with no memory request (the CPU running from its caches, or stalled
           elsewhere)
  IO       cycles an I/O access was in progress
  UIP      the last instruction address of DPL-3 code (V86 / ring 3: VM, DOS, BIOS code;
           this field was the L2 hit count, the L2 is off)

  IP       linear address (CS base + EIP) of the instruction at that moment
  IQ / IV  hardware interrupts accepted / vector of the last one
Percentages are of all CPU clock cycles in the period. Other UART output passes through.
"""
import argparse, re, sys

LINE = re.compile(r'@([0-9a-f]{8}) ([0-9a-f]{2})((?: [0-9a-f]{8}){12})')


def main():
    p = argparse.ArgumentParser()
    p.add_argument('port', nargs='?', default='/dev/ttyUSB1')
    p.add_argument('--baud', type=int, default=115200)
    p.add_argument('--hz', type=float, default=50e6)
    a = p.parse_args()
    import serial                                   # pyserial
    # Open without pulsing DTR / RTS: on the Arty, DTR resets the board (ck_rst, like an
    # Arduino's auto-reset), so a plain open would reboot the PC under test.
    s = serial.Serial()
    s.port, s.baudrate, s.timeout = a.port, a.baud, 2
    s.dtr = False
    s.rts = False
    s.open()
    print('%9s %9s %9s %9s | %6s %6s %6s %6s %6s | %8s %8s %8s %6s %s' %
          ('fb wr/s', 'ram wr/s', 'fb rd/s', 'ram rd/s', 'wait%', 'rdlat%', 'idle%', 'io%', 'mem%', 'last rd', 'cpu ip', 'user ip', 'irq/s', 'vec'))
    buf = ''
    while True:
        buf += s.read(256).decode('ascii', 'replace')
        while '\n' in buf:
            line, buf = buf.split('\n', 1)
            m = LINE.search(line)
            if not m:
                if line.strip():
                    print(line.rstrip())
                continue
            wf, wr, rf, rr, st, rd, idl, io, uip, ip, iq, iv = (int(x, 16) for x in m.group(3).split())
            c = a.hz / 100.0
            busy = 100.0 - idl / c
            print('%9d %9d %9d %9d | %6.1f %6.1f %6.1f %6.1f %6.1f | %s %08x %08x %6d %02x' %
                  (wf, wr, rf, rr, st / c, rd / c, idl / c, io / c, busy, m.group(1), ip, uip, iq, iv & 0xFF))
            sys.stdout.flush()


if __name__ == '__main__':
    main()
