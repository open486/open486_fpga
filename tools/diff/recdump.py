#!/usr/bin/env python3
"""Read a differential record (sim/pc_soc DIFF_REC, diff_dpi.cpp): summary, or the entries around a retire number.

  recdump.py REC.zst                       counts, the last cycle mark, the last state
  recdump.py REC.zst --at N [--before B] [--after A]
                                           every entry (retires, interrupts, I/O, device reads, exceptions) from
                                           retire N-B to N+A
A record still being written can be read (it stops at the end of what is there)."""
import argparse, struct, subprocess, sys

FN = ['eip', 'cs', 'efl', 'eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi', 'ds', 'es', 'ss', 'fs', 'gs']

def entries(path):
    p = subprocess.Popen(['zstd', '-q', '-dc', path], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    f = p.stdout
    st = [0] * 16; n = 0
    def rd(k):
        b = f.read(k)
        if len(b) != k: raise EOFError
        return b
    try:
        while True:
            t = rd(1)[0]
            if t == ord('R'):
                m, = struct.unpack('<H', rd(2))
                for k in range(16):
                    if m >> k & 1: st[k], = struct.unpack('<I', rd(4))
                n += 1
                yield ('R', n, list(st))
            elif t == ord('I'):
                v, c = struct.unpack('<BQ', rd(9)); yield ('I', c, v)
            elif t in (ord('P'), ord('O')):
                pt, be, d, c = struct.unpack('<HBIQ', rd(15)); yield (chr(t), c, (pt, be, d))
            elif t == ord('M'):
                a, be, d, c = struct.unpack('<IBIQ', rd(17)); yield ('M', c, (a, be, d))
            elif t == ord('D'):
                s, a, be, d, c = struct.unpack('<BIBIQ', rd(18)); yield ('D', c, (s, a, be, d))
            elif t == ord('E'):
                v, r, e, cs, c = struct.unpack('<BIHHQ', rd(17)); yield ('E', c, (v, r, e, cs))
            elif t == ord('C'):
                c, cy = struct.unpack('<QQ', rd(16)); yield ('C', c, cy)
            elif t == ord('Z'):
                return
            else:
                print('bad tag %02x after %d retires' % (t, n)); return
    except EOFError:
        return
    finally:
        p.kill()

def sfmt(s):
    return ' '.join('%s=%0*x' % (FN[k], 4 if k == 1 or k >= 11 else 8, s[k]) for k in range(16))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('rec'); ap.add_argument('--at', type=int); ap.add_argument('--before', type=int, default=50)
    ap.add_argument('--after', type=int, default=10)
    a = ap.parse_args()
    cnt = {}; last = None; mark = None
    lo = hi = None
    if a.at is not None: lo, hi = a.at - a.before, a.at + a.after
    for e in entries(a.rec):
        cnt[e[0]] = cnt.get(e[0], 0) + 1
        if e[0] == 'R': last = e
        if e[0] == 'C': mark = e
        if lo is not None:
            pos = e[1]
            if pos < lo: continue
            if pos > hi: break
            if e[0] == 'R': print('#%d %s' % (e[1], sfmt(e[2])))
            elif e[0] == 'I': print('   after #%d: INT vector %02x' % (e[1], e[2]))
            elif e[0] in 'PO': print('   at #%d: %s %04x be %x = %08x' % (e[1], 'IN ' if e[0] == 'P' else 'OUT', *e[2]))
            elif e[0] == 'M': print('   at #%d: device read %08x be %x = %08x' % (e[1], *e[2]))
            elif e[0] == 'D': print('   at #%d: DMA write (src %d) %08x be %x = %08x' % (e[1], *e[2]))
            elif e[0] == 'E': print('   at #%d: event vector %02x ret %08x err %04x cs %04x' % (e[1], *e[2]))
    if lo is None:
        print('entries:', ' '.join('%s %d' % kv for kv in sorted(cnt.items())))
        if mark: print('last cycle mark: retire #%d at cycle %d' % (mark[1], mark[2]))
        if last: print('last retire #%d %s' % (last[1], sfmt(last[2])))

main()
