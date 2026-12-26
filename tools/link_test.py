#!/usr/bin/env python3
"""PCI link test, the host's side (docs/LINK_TEST.md): Arty shield header <-> MachXO2 at the link clock of the bitstream.

  tools/link_test.py [--loopback] [--port /dev/ttyUSB1] [--soak SECONDS] [--dwell SECONDS] [--min-eye 0.5]

Checks the wiring lane by lane, sweeps the clock phase over one bit in each direction (32 points) to find the eye, parks
in the middle and counts errors. --loopback: no MachXO2, 11 jumpers on the Arty's own header instead. Exit code 0 = pass, 1 = fail, 2 = no contact.
"""
import argparse, sys, time

POINTS = 32
DN = [f'd{i}' for i in range(16)] + ['ctl0', 'ctl1']
UP = [f'd{i}' for i in range(8)] + ['ctl0', 'ctl1']
LOOP = [f'IO{26 + i}->{f"IO{4 + i}" if i < 9 else "A"}' for i in range(10)]      # --loopback: dn[0..9] to up[0..9]
R_ID, R_KHZ, R_CTL, R_STAT, R_PS, R_STEPS, R_ERR, R_WORDS, R_LANES, R_RAW, R_SB = range(11)

class Fail(Exception): pass
class Unlocked(Fail): pass                      # a result of the link, not a missing board: exit code 1

class Serial:
    def __init__(self, port):
        import serial
        try: self.s = serial.Serial(port, 1000000, timeout=1)
        except serial.SerialException as e: raise Fail(e)
    def xfer(self, b, n):
        self.s.write(b)
        r = self.s.read(n)
        if len(r) != n: raise Fail('no answer from the Arty (is the link test bitstream loaded? the right port?)')
        return r
    def flush(self):
        self.s.write(bytes(6)); time.sleep(0.05); self.s.reset_input_buffer()   # ends a half-sent command
    def wait(self, sec): time.sleep(sec)

class Sim:                                      # sim/link_test: two named pipes; waits run in simulated time
    def __init__(self, base):
        self.o = open(base + '.in', 'wb', 0); self.i = open(base + '.out', 'rb', 0)
    def xfer(self, b, n):
        self.o.write(b); r = b''
        while len(r) < n:
            c = self.i.read(n - len(r))
            if not c: raise Fail('the simulation ended')
            r += c
        return r
    def flush(self): pass
    def wait(self, sec): self.xfer(b'D' + bytes([max(1, min(255, round(sec * 1e5)))]), 1)   # units of 10 us

class Link:
    def __init__(self, io): self.io = io; self.ctl = 0; self.cmd = 0
    def rd(self, a): return int.from_bytes(self.io.xfer(bytes([ord('R'), a]), 4), 'little')
    def wr(self, a, v):
        if self.io.xfer(bytes([ord('W'), a]) + (v & 0xffffffff).to_bytes(4, 'little'), 1) != b'K':
            raise Fail('bad answer from the Arty')
    def idle(self, bit):
        for _ in range(2000):
            s = self.rd(R_STAT)
            if not s >> bit & 1: return s
        raise Fail('the Arty stays busy')

    def control(self, **kw):                    # the Arty's: run, same, wire, word, reset
        pos = dict(run=(0, 1), same=(1, 1), wire=(2, 1), word=(3, 18), reset=(31, 1))
        for k, v in kw.items():
            p, w = pos[k]; self.ctl = self.ctl & ~(((1 << w) - 1) << p) | v << p
        self.wr(R_CTL, self.ctl)
    def bridge(self, **kw):                     # the bridge's: run, same, wire, word; returns its state before the command
        pos = dict(run=(0, 1), same=(1, 1), wire=(2, 1), word=(3, 10))
        for k, v in kw.items():
            p, w = pos[k]; self.cmd = self.cmd & ~(((1 << w) - 1) << p) | v << p
        self.wr(R_SB, 0b101 << 13 | self.cmd)
        self.idle(4)
        r = sum(self.rd(R_SB + 1 + i) << 32 * i for i in range(4))
        if r >> 112 != 0xB486: raise Fail(f'no answer from the bridge (got {r >> 112:04x}h, expected b486h)')
        return dict(lanes=r >> 86 & 0x3ffff, raw=r >> 68 & 0x3ffff, err=r >> 32 & 0xffffffff, words=r & 0xffffffff)
    def phase(self, up, steps):
        if steps:
            self.wr(R_PS, abs(steps) << 16 | (steps > 0) << 1 | up)
            if self.idle(2) >> 3 & 1: raise Fail(f'the {"up" if up else "down"} clock does not take phase steps')
    def lock_up(self, wire='the bridge (up_clk, IO13)'):
        self.control(reset=1); self.io.wait(1e-4); self.control(reset=0)
        for _ in range(50):
            self.io.wait(1e-3 if not isinstance(self.io, Sim) else 1e-5)
            if self.rd(R_STAT) >> 1 & 1: return
        raise Fail(f'no clock from {wire}')

    def measure(self, sec, up=True, down=True):
        """errors over `sec` in the directions asked for: {'up': {...}, 'down': {...}}"""
        r = {}
        if down: self.bridge(run=1)
        if up: self.control(run=1)
        self.io.wait(sec)
        if up:
            self.control(run=0); self.io.wait(1e-5)
            if not self.rd(R_STAT) >> 1 & 1:    # it does not come back by itself, and every lane then shows errors
                raise Unlocked(f'the returned clock (IO13) lost lock with {"all lanes switching together" if self.ctl & 2 else "independent lanes"}:'
                               ' the clock is too disturbed at this speed; this says nothing about the data lanes')
            r['up'] = dict(err=self.rd(R_ERR), words=self.rd(R_WORDS), lanes=self.rd(R_LANES))
        if down:
            self.bridge(run=0); r['down'] = self.bridge()
        return r

def names(mask, lanes): return ' '.join(n for i, n in enumerate(lanes) if mask >> i & 1) or '-'

def wiring(l):
    """each lane alone high, then alone low, static"""
    bad = []
    def check(n, lanes, send, arrow):
        full = (1 << n) - 1
        for i in range(n):
            hi, lo = send(1 << i) & full, ~send(full ^ 1 << i) & full
            if hi != 1 << i or lo != 1 << i:
                bad.append(f'  {arrow} {lanes[i]:5s} high alone: {names(hi, lanes)} high;  low alone: {names(lo, lanes)} low')
    l.control(wire=1); l.bridge(wire=1)
    def down(w): l.control(word=w); l.io.wait(1e-5); return l.bridge()['raw']
    def up(w): l.bridge(word=w); l.io.wait(1e-5); return l.rd(R_RAW)
    check(18, DN, down, 'Arty -> bridge')
    check(10, UP, up, 'bridge -> Arty')
    l.control(wire=0); l.bridge(wire=0)
    return bad

def loop_wiring(l):
    """the same through the jumpers: each output alone high, then alone low"""
    bad = []
    l.control(wire=1)
    def send(w): l.control(word=w); l.io.wait(1e-5); return l.rd(R_RAW) & 1023
    pins = [n.split('->')[1] for n in LOOP]
    for i in range(10):
        hi, lo = send(1 << i), ~send(1023 ^ 1 << i) & 1023
        if hi != 1 << i or lo != 1 << i:
            bad.append(f'  {LOOP[i]:9s} high alone: {names(hi, pins)} high;  low alone: {names(lo, pins)} low')
    l.control(wire=0)
    return bad

def loopback(l, o, ns, steps):
    l.lock_up('the jumper IO3->IO13')
    bad = loop_wiring(l)
    print('wiring: ' + ('ok' if not bad else 'WRONG'))
    if bad: print('\n'.join(bad)); return 1
    print('phase sweep (# = no errors):')
    e = sweep(l, 1, o.dwell, ns, steps, 'loopback', LOOP)
    if not e: print('FAIL: no working phase'); return 1
    print(f'soak: 2 patterns, {o.soak:g} s each ...', flush=True)
    good = e >= o.min_eye
    for same, name in ((0, 'independent lanes'), (1, 'all lanes together')):
        l.control(same=same); l.io.wait(1e-5)
        m = l.measure(o.soak, down=False)['up']; clean = m['err'] == 0 and m['words'] > 0
        good &= clean
        print(f'soak, {name}: {m["words"]} words, {m["err"]} with errors' + ('' if clean else f' (lanes {names(m["lanes"], LOOP)})'))
    l.control(same=0)
    if e < o.min_eye: print(f'the eye is {e:.0%} of a bit, below {o.min_eye:.0%}')
    print('PASS (loopback)' if good else 'FAIL (loopback)')
    return 0 if good else 1

def eye(ok):
    """the longest run of good points on the circle: (first, length)"""
    n = len(ok)
    if all(ok): return 0, n
    best = (0, 0)
    for s in range(n):
        if ok[s] and not ok[s - 1]:
            k = 0
            while ok[(s + k) % n]: k += 1
            if k > best[1]: best = (s, k)
    return best

def sweep(l, up, dwell, period_ns, steps, title=None, lane_names=None):
    title = title or ('bridge -> Arty' if up else 'Arty -> bridge'); lane_names = lane_names or (UP if up else DN)
    key, inc = ('up' if up else 'down'), steps // POINTS
    pts = []
    for _ in range(POINTS):
        try: pts.append(l.measure(dwell, up=up, down=not up)[key])
        except Fail: 
            if up: raise
            pts.append(None)                    # down: the sideband runs on this clock too
        l.phase(up, inc)
    # back at the start (a full period); clean = words arrived and none wrong
    ok = [p is not None and p['words'] > 0 and p['err'] == 0 for p in pts]
    first, width = eye(ok)
    lanes = 0
    for p in pts: lanes |= p['lanes'] if p else 0
    print(f'  {title}: [{"".join("#" if o else "." for o in ok)}]  '
          f'eye {width}/{POINTS} = {width * period_ns / POINTS:.1f} of {period_ns:.1f} ns')
    if not width: 
        print(f'    lanes in error: {names(lanes, lane_names)}'); return 0
    mid = (first + width // 2) % POINTS
    if mid > POINTS // 2: mid -= POINTS          # the shorter way round
    l.phase(up, mid * inc)
    return width / POINTS

def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument('--port', default='/dev/ttyUSB1')
    a.add_argument('--loopback', action='store_true', help='no MachXO2: 11 jumpers on the Arty (docs/LINK_TEST.md)')
    a.add_argument('--soak', type=float, default=60, help='seconds per pattern (default 60)')
    a.add_argument('--dwell', type=float, default=0.05, help='seconds per sweep point')
    a.add_argument('--min-eye', type=float, default=0.5, help='smallest eye that passes, as part of a bit')
    a.add_argument('--sim', help=argparse.SUPPRESS)
    o = a.parse_args()
    l = Link(Sim(o.sim) if o.sim else Serial(o.port))
    l.io.flush()
    if l.rd(R_ID) != 0x4C540001: raise Fail('this is not the link test bitstream')
    khz, steps = l.rd(R_KHZ), l.rd(R_STEPS)
    ns = 1e6 / khz
    print(f'link clock {khz / 1000:g} MHz' + (', loopback' if o.loopback else f': {khz * 2 / 1000:g} MB/s to the bridge, {khz / 1000:g} MB/s back'))
    if not l.rd(R_STAT) & 1: raise Fail('the Arty\'s clock generator is not locked')
    l.control(run=0, same=0, wire=0)
    if o.loopback: return loopback(l, o, ns, steps)
    try: l.bridge(run=0, same=0, wire=0)
    except Fail:                                # the first phase may be a bad one even for this slow port
        l.phase(0, steps // 4); l.bridge(run=0, same=0, wire=0)
    l.lock_up()

    bad = wiring(l)
    print('wiring: ' + ('ok' if not bad else 'WRONG'))
    if bad: print('\n'.join(bad)); return 1

    print('phase sweep (# = no errors):')
    e = [sweep(l, 0, o.dwell, ns, steps)]
    l.lock_up()                                 # its clock moved with the down phase
    e.append(sweep(l, 1, o.dwell, ns, steps))
    if not all(e): print('FAIL: no working phase'); return 1
    print(f'soak: 2 patterns, {o.soak:g} s each ...', flush=True)

    good = min(e) >= o.min_eye
    for same, name in ((0, 'independent lanes'), (1, 'all lanes together')):
        l.control(same=same); l.bridge(same=same); l.io.wait(1e-5)
        r = l.measure(o.soak)
        for k, w, lanes in (('down', 18, DN), ('up', 10, UP)):
            m = r[k]; clean = m['err'] == 0 and m['words'] > 0
            good &= clean
            print(f'soak, {name}, {"Arty -> bridge" if k == "down" else "bridge -> Arty"}: {m["words"]} words, {m["err"]} with errors'
                  + ('' if clean else f' (lanes {names(m["lanes"], lanes)})'))
    l.control(same=0); l.bridge(same=0)
    if min(e) < o.min_eye: print(f'the smaller eye is {min(e):.0%} of a bit, below {o.min_eye:.0%}')
    print('PASS' if good else 'FAIL')
    return 0 if good else 1

if __name__ == '__main__':
    try: sys.exit(main())
    except Fail as e: print(f'FAIL: {e}'); sys.exit(1 if isinstance(e, Unlocked) else 2)
