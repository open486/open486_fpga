#!/usr/bin/env python3
"""Register-write scripts for the opl3.v test (format: see ref_opl3.c).
Usage: gen_tests.py <out dir>   writes <name>.txt per test."""
import os
import random
import sys

SLOT_OFF = [0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 16, 17, 18, 19, 20, 21]
CH_OP = [(0, 3), (1, 4), (2, 5), (6, 9), (7, 10), (8, 11), (12, 15), (13, 16), (14, 17)]


class Script:
    def __init__(self):
        self.lines = []

    def w(self, r, v):
        self.lines.append('w %03x %02x' % (r, v & 0xFF))

    def s(self, n):
        self.lines.append('s %d' % n)

    def text(self):
        return '\n'.join(self.lines) + '\n'


def op_reg(base, ch, op):
    """register of operator op (0 / 1) of channel ch (0..17)"""
    bank, c = divmod(ch, 9)
    return (bank << 8) | (base + SLOT_OFF[CH_OP[c][op]])


def ch_reg(base, ch):
    bank, c = divmod(ch, 9)
    return (bank << 8) | (base + c)


def voice(sc, ch, ops, fb=0, con=0, pan=0x30):
    """ops: two tuples (r20, r40, r60, r80, rE0)"""
    for op, (a, b, c, d, e) in enumerate(ops):
        sc.w(op_reg(0x20, ch, op), a)
        sc.w(op_reg(0x40, ch, op), b)
        sc.w(op_reg(0x60, ch, op), c)
        sc.w(op_reg(0x80, ch, op), d)
        sc.w(op_reg(0xE0, ch, op), e)
    sc.w(ch_reg(0xC0, ch), pan | (fb << 1) | con)


def note(sc, ch, fnum, blk, on=True):
    sc.w(ch_reg(0xA0, ch), fnum & 0xFF)
    sc.w(ch_reg(0xB0, ch), (0x20 if on else 0) | (blk << 2) | (fnum >> 8))


def t_waves():
    sc = Script()
    sc.w(0x001, 0x20)
    for newm in (0, 1):
        sc.w(0x105, newm)
        for wf in range(8):
            voice(sc, 0, [(0x01, 0x3F, 0xF0, 0x0F, 0), (0x01, 0x00, 0xF0, 0x0F, wf)], con=0)
            note(sc, 0, 0x244, 4)
            sc.s(1500)
            note(sc, 0, 0x244, 4, False)
            sc.s(300)
            # the same waveform modulated (FM), and in the modulator with AM connection
            voice(sc, 0, [(0x02, 0x10, 0xF0, 0x0F, wf), (0x01, 0x00, 0xF0, 0x0F, wf)], fb=3, con=0)
            note(sc, 0, 0x1B0, 3)
            sc.s(1200)
            voice(sc, 0, [(0x03, 0x08, 0xF0, 0x0F, wf), (0x01, 0x08, 0xF0, 0x0F, 7 - wf)], fb=5, con=1)
            sc.s(1200)
            note(sc, 0, 0x1B0, 3, False)
            sc.s(300)
    return sc


def t_env():
    sc = Script()
    sc.w(0x001, 0x20)
    rnd = random.Random(1)
    for ar, dr, sl, rr, egt, ksr, ksl, blk in [
            (15, 0, 0, 15, 0, 0, 0, 4), (8, 4, 6, 5, 0, 0, 1, 4), (4, 2, 3, 3, 1, 0, 2, 6),
            (12, 8, 15, 7, 0, 1, 3, 7), (1, 1, 1, 1, 0, 1, 1, 1), (10, 12, 10, 10, 1, 1, 2, 0),
            (13, 14, 4, 13, 0, 1, 3, 5), (2, 0, 0, 2, 1, 0, 0, 2), (14, 15, 9, 15, 0, 1, 1, 7),
            (6, 6, 15, 6, 0, 0, 3, 3), (11, 3, 2, 12, 1, 1, 0, 6), (9, 9, 7, 4, 0, 0, 2, 5)]:
        tl = rnd.randrange(0, 20)
        voice(sc, 0, [(0x20 | ksr << 4 | egt << 5 | 1, 0x3F, ar << 4 | dr, sl << 4 | rr, 0),
                      (egt << 5 | ksr << 4 | 1, ksl << 6 | tl, ar << 4 | dr, sl << 4 | rr, 0)])
        fnum = rnd.randrange(0x100, 0x3FF)
        note(sc, 0, fnum, blk)
        sc.s(rnd.randrange(2000, 9000))
        note(sc, 0, fnum, blk, False)
        sc.s(rnd.randrange(1000, 6000))
        # retrigger while still releasing
        note(sc, 0, fnum, blk)
        sc.s(700)
        note(sc, 0, fnum, blk, False)
        sc.s(500)
    # NTS
    sc.w(0x008, 0x40)
    voice(sc, 1, [(0x11, 0x3F, 0x75, 0x35, 0), (0x11, 0x00, 0x75, 0x35, 0)])
    note(sc, 1, 0x2A0, 5)
    sc.s(4000)
    note(sc, 1, 0x2A0, 5, False)
    sc.s(3000)
    return sc


def t_fb():
    sc = Script()
    for fb in range(8):
        voice(sc, 2, [(0x01, 0x00, 0xF2, 0x14, 0), (0x01, 0x00, 0xF2, 0x14, 0)], fb=fb, con=fb & 1)
        note(sc, 2, 0x16B, 4)
        sc.s(1500)
        note(sc, 2, 0x16B, 4, False)
        sc.s(400)
    return sc


def t_lfo():
    sc = Script()
    for bdv in (0x00, 0x40, 0x80, 0xC0):
        sc.w(0x0BD, bdv)
        voice(sc, 3, [(0xC1, 0x20, 0xF0, 0x00, 0), (0xC1, 0x00, 0xF0, 0x00, 0)])
        voice(sc, 4, [(0x81, 0x3F, 0xF0, 0x00, 0), (0x82, 0x00, 0xF0, 0x00, 0)])
        voice(sc, 5, [(0x41, 0x3F, 0xF0, 0x00, 0), (0x41, 0x00, 0xF0, 0x00, 0)])
        note(sc, 3, 0x3FF, 3)
        note(sc, 4, 0x200, 5)
        note(sc, 5, 0x381, 6)
        sc.s(16000)
        for ch in (3, 4, 5):
            note(sc, ch, 0x100, 2, False)
        sc.s(500)
    return sc


def t_rhythm():
    sc = Script()
    sc.w(0x001, 0x20)
    # bass drum, snare / hi-hat, tom / cymbal voices (typical AdLib settings)
    voice(sc, 6, [(0x00, 0x0B, 0xA8, 0x4C, 0), (0x00, 0x00, 0xD6, 0x4F, 0)], fb=4, con=0)
    voice(sc, 7, [(0x0C, 0x00, 0xF7, 0xB5, 0), (0x0C, 0x00, 0xF7, 0xB5, 1)], fb=0, con=0)
    voice(sc, 8, [(0x05, 0x00, 0xF8, 0xB5, 0), (0x01, 0x00, 0xF6, 0xB5, 2)], fb=0, con=1)
    note(sc, 6, 0x157, 2, False)
    note(sc, 7, 0x201, 3, False)
    note(sc, 8, 0x1C8, 2, False)
    rnd = random.Random(7)
    for k in range(60):
        bits = rnd.randrange(0, 32)
        sc.w(0x0BD, 0x20)
        sc.s(rnd.randrange(5, 50))
        sc.w(0x0BD, 0x20 | bits | (rnd.randrange(4) << 6))
        sc.s(rnd.randrange(300, 3000))
        if k == 30:
            note(sc, 7, 0x3A0, 5, False)
            note(sc, 8, 0x0F3, 4, True)     # key bits of a rhythm channel
    sc.w(0x0BD, 0x00)
    sc.s(2000)
    return sc


def rand_voice(rnd, newm):
    wfm = 7 if newm else 3
    return [(rnd.randrange(256), rnd.randrange(256), rnd.randrange(256), rnd.randrange(256),
             rnd.randrange(256) & wfm) for _ in range(2)]


def t_all(newm, seed):
    sc = Script()
    rnd = random.Random(seed)
    sc.w(0x001, 0x20)
    sc.w(0x105, newm)
    nch = 18 if newm else 9
    for ch in range(nch):
        ops = rand_voice(rnd, newm)
        ops = [(a, (b & 0xC0) | min(b & 0x3F, 0x18) if i == 1 else b, c | 0x40, d, e)
               for i, (a, b, c, d, e) in enumerate(ops)]
        voice(sc, ch, ops, fb=rnd.randrange(8), con=rnd.randrange(2), pan=rnd.choice([0x10, 0x20, 0x30]) if newm else 0)
    sc.w(0x0BD, rnd.randrange(4) << 6)
    for ch in range(nch):
        note(sc, ch, rnd.randrange(0x80, 0x400), rnd.randrange(8))
    sc.s(6000)
    for t in range(200):
        ch = rnd.randrange(nch)
        note(sc, ch, rnd.randrange(0x80, 0x400), rnd.randrange(8), rnd.random() < 0.6)
        sc.s(rnd.randrange(20, 400))
    return sc


def t_4op():
    sc = Script()
    rnd = random.Random(44)
    sc.w(0x105, 1)
    sc.w(0x104, 0x3F)
    for alg in range(4):
        for p in range(6):
            ch = p if p < 3 else p + 6          # first channel of each pair
            ops1 = [(0x21, 0x1A, 0xF3, 0x24, rnd.randrange(8)), (0x01, 0x10, 0xF3, 0x24, rnd.randrange(8))]
            ops2 = [(0x02, 0x14, 0xF2, 0x25, rnd.randrange(8)), (0x01, 0x04, 0xF2, 0x25, rnd.randrange(8))]
            voice(sc, ch, ops1, fb=rnd.randrange(8), con=alg >> 1, pan=0x30)
            voice(sc, ch + 3, ops2, fb=rnd.randrange(8), con=alg & 1, pan=[0x10, 0x20, 0x30][p % 3])
            note(sc, ch, rnd.randrange(0x100, 0x3FF), rnd.randrange(2, 6))
            note(sc, ch + 3, rnd.randrange(0x100, 0x3FF), rnd.randrange(2, 6))   # ignored (pair)
        sc.s(3000)
        for p in range(6):
            ch = p if p < 3 else p + 6
            note(sc, ch, 0x200, 4, False)
        sc.s(1500)
    # switch pairs off and on while notes sound
    for p in range(6):
        ch = p if p < 3 else p + 6
        note(sc, ch, 0x2E5, 4)
    sc.s(1000)
    sc.w(0x104, 0x15)
    sc.s(1000)
    note(sc, 4, 0x155, 5)
    sc.s(1000)
    sc.w(0x104, 0x2A)
    sc.s(1000)
    sc.w(0x104, 0x00)
    sc.s(1000)
    for ch in range(18):
        note(sc, ch, 0x200, 4, False)
    sc.s(2000)
    return sc


def t_stereo():
    sc = Script()
    sc.w(0x105, 1)
    for i, pan in enumerate([0x00, 0x10, 0x20, 0x30, 0xF0]):
        voice(sc, 9 + i, [(0x01, 0x3F, 0xF0, 0x0F, 0), (0x01, 0x04, 0xF0, 0x0F, i)], pan=pan)
        note(sc, 9 + i, 0x200 + 0x40 * i, 4)
    sc.s(3000)
    sc.w(0x105, 0)                           # back to OPL2 mode: C0 writes give both sides
    sc.w(0x1C9, 0x10)
    sc.w(0x0C0, 0x10)
    voice(sc, 0, [(0x01, 0x3F, 0xF0, 0x0F, 0), (0x01, 0x04, 0xF0, 0x0F, 6)], pan=0x10)
    note(sc, 0, 0x300, 4)
    sc.s(3000)
    return sc


def t_fuzz(seed, n):
    """random writes to every register, random gaps"""
    sc = Script()
    rnd = random.Random(seed)
    for k in range(n):
        r = rnd.randrange(512)
        if r & 0xFF in (0x02, 0x03, 0x04) and r < 0x100:
            continue
        v = rnd.randrange(256)
        if (r & 0xF0) == 0x40 and rnd.random() < 0.7:
            v &= 0xDF                         # mostly audible levels
        sc.w(r, v)
        if rnd.random() < 0.3:
            sc.s(rnd.randrange(1, 300))
    sc.s(3000)
    return sc


TESTS = {
    'waves': t_waves, 'env': t_env, 'fb': t_fb, 'lfo': t_lfo, 'rhythm': t_rhythm,
    'all9': lambda: t_all(0, 9), 'all18': lambda: t_all(1, 18), '4op': t_4op, 'stereo': t_stereo,
    'fuzz1': lambda: t_fuzz(1, 3000), 'fuzz2': lambda: t_fuzz(2, 3000), 'fuzz3': lambda: t_fuzz(3, 6000),
}

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for name, f in TESTS.items():
        open(os.path.join(out, name + '.txt'), 'w').write(f().text())
