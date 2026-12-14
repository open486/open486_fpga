#!/usr/bin/env python3
"""Random x87 programs with golden results from the host CPU, for sim/fpu/tb_fpu.v.

  fpu_programs.py OUT [--programs N] [--length L] [--seed S]

OUT lines:
  P                                       program start (FNINIT)
  I E MM IN SW AX OUT                     instruction ESC E, ModR/M MM; IN / OUT the 108-byte
                                          memory operand area before / after (hex); SW the
                                          status word and AX afterwards (before the FNCLEX that
                                          follows an instruction leaving ES set)
  S IMG                                   final FNSAVE image (108 bytes, hex)
The instructions are the ones fpu.v implements (no transcendentals yet). Results come from build/fpu/x87prog (tools/x87prog.c).
"""
import argparse, os, random, struct, subprocess

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')


def rnd_ext(r):
    s = r.getrandbits(1)
    k = r.random()
    if k < 0.05: return s << 79
    if k < 0.08: return (s << 79) | (0x7FFF << 64) | 0x8000000000000000
    if k < 0.10: return (s << 79) | (0x7FFF << 64) | 0xC000000000000000 | r.getrandbits(62)
    if k < 0.11: return (s << 79) | (0x7FFF << 64) | 0x8000000000000000 | (r.getrandbits(61) + 1)
    if k < 0.12: return (s << 79) | (r.randint(1, 0x7FFE) << 64) | r.getrandbits(63)
    if k < 0.17: return (s << 79) | r.getrandbits(r.randint(1, 64))
    if k < 0.25: return (s << 79) | (r.randint(1, 80) << 64) | r.getrandbits(64) | (1 << 63)
    if k < 0.32: return (s << 79) | (r.randint(0x7FB0, 0x7FFE) << 64) | r.getrandbits(64) | (1 << 63)
    m = r.getrandbits(64) | (1 << 63)
    if r.random() < 0.3:                                   # short significand
        b = r.choice([8, 24, 53])
        m = (m >> (64 - b)) << (64 - b)
    return (s << 79) | (r.randint(0x3FFF - 40, 0x3FFF + 70) << 64) | m


def rnd_float(r, bits):
    ebits, fbits = (8, 23) if bits == 32 else (11, 52)
    emax = (1 << ebits) - 1
    s = r.getrandbits(1)
    k = r.random()
    if k < 0.05:   e, f = 0, 0
    elif k < 0.08: e, f = emax, 0
    elif k < 0.10: e, f = emax, (1 << (fbits - 1)) | r.getrandbits(fbits - 1)
    elif k < 0.12: e, f = emax, r.getrandbits(fbits - 1) or 1
    elif k < 0.20: e, f = 0, r.getrandbits(fbits) or 1
    else:          e, f = r.randint(1, emax - 1), r.getrandbits(fbits)
    return (s << (bits - 1)) | (e << fbits) | f


def rnd_int(r, bits):
    k = r.random()
    if k < 0.1: return 0
    if k < 0.2: return (1 << (bits - 1))                   # most negative
    if k < 0.3: return r.getrandbits(8)
    return r.getrandbits(bits)


def le(v, n):
    return v.to_bytes(n, 'little')


def rnd_cw(r):
    masks = 0x3F if r.random() < 0.7 else r.getrandbits(6)
    return 0x0040 | masks | (r.choice([0, 2, 3, 3, 3]) << 8) | (r.getrandbits(2) << 10)


def instr(r):
    """(esc, modrm, memory bytes)"""
    m = lambda reg: (reg << 3) | 3                         # memory form
    x = lambda base, i: base | i                           # register form
    c = r.random()
    i = r.randint(0, 7)
    if r.random() < 0.06:                                                # FXTRACT FPREM1 FPREM FSCALE
        return 1, r.choice([0xF4, 0xF5, 0xF8, 0xFD]), b''
    if r.random() < 0.05:                                                # FBLD / FBSTP
        if r.random() < 0.5:
            return 7, (6 << 3) | 3, bytes(r.getrandbits(8) for _ in range(12))
        k = r.random()
        n = 0 if k < 0.1 else (10 ** 18 - 1) if k < 0.2 else r.randrange(10 ** r.randint(1, 18))
        txt = '%018d' % n
        bcd = bytes(((int(txt[17 - 2 * i - 1]) << 4) | int(txt[17 - 2 * i])) for i in range(9))
        return 7, (4 << 3) | 3, bcd + bytes([0x80 if r.getrandbits(1) else 0x00])
    if c < 0.10: return 1, m(0), le(rnd_float(r, 32), 4)                 # FLD m32
    if c < 0.17: return 5, m(0), le(rnd_float(r, 64), 8)                 # FLD m64
    if c < 0.24: return 3, m(5), le(rnd_ext(r), 10)                      # FLD m80
    if c < 0.27: return 7, m(0), le(rnd_int(r, 16), 2)                   # FILD m16
    if c < 0.30: return 3, m(0), le(rnd_int(r, 32), 4)                   # FILD m32
    if c < 0.33: return 7, m(5), le(rnd_int(r, 64), 8)                   # FILD m64
    if c < 0.43:                                                         # arithmetic, memory
        esc = r.choice([0, 4, 2, 6])
        data = {0: le(rnd_float(r, 32), 4), 4: le(rnd_float(r, 64), 8),
                2: le(rnd_int(r, 32), 4), 6: le(rnd_int(r, 16), 2)}[esc]
        return esc, m(r.randint(0, 7)), data
    if c < 0.55:                                                         # arithmetic, registers
        esc = r.choice([0, 4, 6])
        op = r.choice([0, 1, 4, 5, 6, 7])                  # (compares are generated below)
        return esc, 0xC0 | (op << 3) | i, b''
    junk = bytes(r.getrandbits(8) for _ in range(12))
    if c < 0.58: return 1, m(r.choice([2, 3])), junk                     # FST(P) m32
    if c < 0.61: return 5, m(r.choice([2, 3])), junk                     # FST(P) m64
    if c < 0.63: return 3, m(7), junk                                    # FSTP m80
    if c < 0.65: return 7, m(r.choice([2, 3])), junk                     # FIST(P) m16
    if c < 0.67: return 3, m(r.choice([2, 3])), junk                     # FIST(P) m32
    if c < 0.68: return 7, m(7), junk                                    # FISTP m64
    if c < 0.71: return 1, x(0xC0, i), b''                               # FLD ST(i)
    if c < 0.73: return 1, x(0xC8, i), b''                               # FXCH
    if c < 0.75: return 5, x(r.choice([0xD0, 0xD8]), i), b''             # FST / FSTP ST(i)
    if c < 0.76: return 5, x(0xC0, i), b''                               # FFREE
    if c < 0.80: return 1, r.choice([0xE0, 0xE1, 0xE4, 0xE5]), b''       # FCHS FABS FTST FXAM
    if c < 0.83: return 1, r.randint(0xE8, 0xEE), b''                    # constants
    if c < 0.86: return 1, r.choice([0xFA, 0xFC]), b''                   # FSQRT FRNDINT
    if c < 0.87: return 1, r.choice([0xF6, 0xF7]), b''                   # FDECSTP FINCSTP
    if c < 0.90:                                                         # compares
        return r.choice([(0, x(0xD0, i)), (0, x(0xD8, i)), (6, 0xD9), (5, x(0xE0, i)),
                         (5, x(0xE8, i)), (2, 0xE9)]) + (b'',)
    if c < 0.93: return 1, m(5), le(rnd_cw(r), 2)                        # FLDCW
    if c < 0.94: return 1, m(7), junk                                    # FNSTCW
    if c < 0.95: return 5, m(7), junk                                    # FNSTSW m16
    if c < 0.96: return 7, 0xE0, b''                                     # FNSTSW AX
    if c < 0.97: return 3, 0xE2, b''                                     # FNCLEX
    if c < 0.98: return 1, m(6), bytes(28)                               # FNSTENV
    if c < 0.985: return 3, 0xE3, b''                                    # FNINIT
    return 1, 0xD0, b''                                                  # FNOP


def rnd_norm_float(r, bits):
    """mostly an ordinary normal number (the fast path's operands), sometimes an extreme or a special"""
    if r.random() < 0.12: return rnd_float(r, bits)
    ebits, fbits = (8, 23) if bits == 32 else (11, 52)
    bias = (1 << (ebits - 1)) - 1
    if r.random() < 0.1: e = r.choice([r.randint(1, 8), r.randint((1 << ebits) - 9, (1 << ebits) - 2)])
    else:                e = bias + r.randint(-20, 20)
    return (r.getrandbits(1) << (bits - 1)) | (e << fbits) | r.getrandbits(fbits)


def instr_fast(r):
    """(esc, modrm, memory bytes) - the mix of x87 code the fast path (fpu_fpipe, #56) is for: loads, add / sub /
    subr / mul chains in all forms, FXCH, some stores and status reads; precision / rounding changed with exceptions
    masked; now and then a divide, compare or special operand (which must drain the pipeline first)"""
    m = lambda reg: (reg << 3) | 3
    i = r.randint(0, 7)
    c = r.random()
    if c < 0.16: return 1, m(0), le(rnd_norm_float(r, 32), 4)            # FLD m32
    if c < 0.24: return 5, m(0), le(rnd_norm_float(r, 64), 8)            # FLD m64
    if c < 0.32: return 1, 0xC0 | i, b''                                 # FLD ST(i)
    if c < 0.50:                                                         # arithmetic, memory (real)
        esc = r.choice([0, 0, 4])
        op = r.choice([0, 0, 1, 1, 4, 5]) if r.random() < 0.9 else r.choice([6, 7])
        return esc, m(op), le(rnd_norm_float(r, 32 if esc == 0 else 64), 4 if esc == 0 else 8)
    if c < 0.72:                                                         # arithmetic, registers
        esc = r.choice([0, 4, 6, 6])
        op = r.choice([0, 0, 1, 1, 4, 5]) if r.random() < 0.9 else r.choice([6, 7])
        return esc, 0xC0 | (op << 3) | i, b''
    if c < 0.78: return 1, 0xC8 | i, b''                                 # FXCH
    junk = bytes(r.getrandbits(8) for _ in range(12))
    if c < 0.82: return r.choice([1, 5]), m(r.choice([2, 3])), junk      # FST(P) m32 / m64
    if c < 0.84: return 5, 0xD8 | i, b''                                 # FSTP ST(i)
    if c < 0.86: return 7, 0xE0, b''                                     # FNSTSW AX
    if c < 0.88: return r.choice([(0, 0xD0 | i), (0, 0xD8 | i), (6, 0xD9)]) + (b'',)    # compares
    if c < 0.91:                                                         # FLDCW: masked, any precision / rounding
        cw = 0x007F | (r.choice([0, 2, 3]) << 8) | (r.getrandbits(2) << 10)
        if r.random() < 0.1: cw &= ~(1 << r.randint(0, 5))               #  (now and then an unmasked one)
        return 1, m(5), le(cw, 2)
    if c < 0.93: return 1, r.choice([0xE0, 0xE1, 0xE8, 0xEE]), b''      # FCHS FABS FLD1 FLDZ
    if c < 0.95: return 1, 0xF7, b''                                     # FINCSTP
    if c < 0.97: return 3, 0xE2, b''                                     # FNCLEX
    return instr(r)                                                      # anything else


def block_fast(r):
    """a run of independent work, as Winamp's MP3 filter / OpenGL transforms: loads and multiplies into fresh
    registers, then the adds into accumulators (results in flight overlap the next loads and multiplies)"""
    m = lambda reg: (reg << 3) | 3
    out = []
    for _ in range(r.randint(1, 3)):
        out.append((1, m(0), le(rnd_norm_float(r, 32), 4)))                        # fld m32
        out.append((0, m(r.choice([1, 1, 0, 4])), le(rnd_norm_float(r, 32), 4)))   # fmul / fadd / fsub m32
    if len(out) >= 4 and r.random() < 0.5: out.append((1, 0xC9, b''))             # fxch st(1)
    for _ in range(r.randint(1, 2)):
        out.append((6, 0xC0 | (r.choice([0, 0, 1, 4, 5]) << 3) | r.randint(1, 3), b''))   # faddp / fmulp / fsub(r)p st(i)
    return out


def rnd_store_ext(r, dbl):
    """(--stores) an extended value for FST m32 / m64: around the target's range limits and rounding edges"""
    s = r.getrandbits(1)
    lo, hi = (0x3C01, 0x43FE) if dbl else (0x3F81, 0x407E)
    k = r.random()
    if k < 0.25:   e = r.randint(lo - 3, lo + 3)
    elif k < 0.5:  e = r.randint(hi - 4, hi + 2)
    else:          e = 0x3FFF + r.randint(-30, 30)
    kb = 53 if dbl else 24                                     # kept significand bits
    m = r.getrandbits(64) | (1 << 63)
    t = r.random()
    if t < 0.2:   m |= ((1 << kb) - 1) << (64 - kb)            # all ones kept: a round up carries
    elif t < 0.35: m = (m >> (64 - kb)) << (64 - kb)           # exact
    elif t < 0.5: m = ((m >> (64 - kb)) << (64 - kb)) | (1 << (63 - kb))   # exactly halfway
    return (s << 79) | (e << 64) | m


def block_stores(r):
    """(--stores) FLD m80 of an edge value, then FST / FSTP m32 / m64"""
    dbl = r.random() < 0.5
    esc = 5 if dbl else 1
    op = r.choice([2, 3])
    return [(3, (5 << 3) | 3, le(rnd_store_ext(r, dbl), 10)),
            (esc, (op << 3) | 3, bytes(r.getrandbits(8) for _ in range(8)))]


def progs_p2(r, vecf, n):
    """(--p2) instruction-level replay of the phase 2 model's vectors (tools/fpu3n/p2gen.py lines: op a b cw fmt den
    scale): FLDCW, FLD m80 b, FLD m80 a, the instruction, then the results stored. Biased to the rare cases: special,
    denormal, unnormal, tiny / huge operands and results, every RC, masked and unmasked exceptions. Half the programs
    chain a second one (FLD m80 of the next vector's a, then FADD / FSUB / FMUL / FDIV ST, ST(1): the first result as
    an operand). Left out, as host x87 differences of every core (core 2's fpu.v too): PC = 01 (reserved: the host
    rounds to 64 bits, fpu_arith to 53 - it is made 10), a compare with DE unmasked (the host still sets C3-C0 - DE
    is masked for those) and FSCALE with UE unmasked (the host raises no UE for an exact denormal - UE masked)."""
    vs = []
    with open(vecf) as f:
        for line in f:
            t = line.split()
            if len(t) == 7:
                vs.append(tuple(int(x, 16) for x in t))
    r.shuffle(vs)
    m = lambda reg: (reg << 3) | 3
    junk = bytes(12)
    progs = []
    for op, a, b, cw, fmt, den, sc in vs:
        if len(progs) >= n:
            break
        if op == 5 and fmt in (0, 3):
            continue                                   # (ROUND to extended: no single instruction does just that)
        if op in (13, 15):
            continue                                   # (CVT / LDF: the loads' own tests)
        if op == 8:
            v = sc - (1 << 18) if sc & 0x20000 else sc
            b = 0 if v == 0 else ((1 << 79) if v < 0 else 0) | ((0x3FFF + abs(v).bit_length() - 1) << 64) | \
                (abs(v) << (64 - abs(v).bit_length()))
        cwi = (cw & 0x0F3F) | 0x0040
        if cwi & 0x0300 == 0x0100: cwi ^= 0x0300                         # (PC 01 -> 10)
        if op in (11, 12): cwi |= 0x0002                                  # (DE masked)
        if op == 8: cwi |= 0x0010                                         # (UE masked)
        prog = [(1, m(5), le(cwi, 2)), (3, m(5), le(b, 10)), (3, m(5), le(a, 10))]
        if op == 0:   prog.append((0, 0xC1, b''))                         # FADD ST, ST(1)
        elif op == 1: prog.append((0, 0xE1, b''))                         # FSUB ST, ST(1)
        elif op == 2: prog.append((0, 0xC9, b''))                         # FMUL ST, ST(1)
        elif op == 3: prog.append((0, 0xF1, b''))                         # FDIV ST, ST(1)
        elif op == 4: prog.append((1, 0xFA, b''))                         # FSQRT
        elif op == 5: prog.append((1 if fmt == 1 else 5, m(2), junk))     # FST m32 / m64
        elif op in (6, 7): prog.append((1, 0xFC, b''))                    # FRNDINT
        elif op == 8: prog.append((1, 0xFD, b''))                         # FSCALE
        elif op == 9: prog.append((1, 0xF8, b''))                         # FPREM
        elif op == 10: prog.append((1, 0xF5, b''))                        # FPREM1
        elif op in (11, 12):
            prog.append((0, 0xD1, b'') if op == 11 else (5, 0xE1, b''))   # FCOM / FUCOM ST(1)
            prog.append((7, 0xE0, b''))                                   # FNSTSW AX
        elif op == 14:
            prog.append([(7, m(2), junk), (3, m(2), junk), (7, m(7), junk), (7, m(6), junk)][fmt])  # FIST(P), FBSTP
        if op not in (5, 11, 12, 14) and r.random() < 0.5:               # (a dependent second operation)
            a2 = vs[r.randrange(len(vs))][1]
            prog += [(3, m(5), le(a2, 10)), (0, r.choice([0xC1, 0xE1, 0xC9, 0xF1]), b'')]
            prog.append((3, m(7), junk))
        prog += [(3, m(7), junk), (3, m(7), junk)]                        # FSTP m80 x 2
        progs.append(prog)
    return progs


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out')
    p.add_argument('--programs', type=int, default=200)
    p.add_argument('--length', type=int, default=24)
    p.add_argument('--seed', type=int, default=1)
    p.add_argument('--fast', action='store_true', help='the fast-path mix (instr_fast)')
    p.add_argument('--stores', action='store_true', help='FST / FSTP m32 / m64 rounding edges, all rounding modes')
    p.add_argument('--p2', help='phase 2 vectors (tools/fpu3n/p2gen.py) as one-instruction programs')
    a = p.parse_args()
    r = random.Random(a.seed)
    exe = os.path.join(ROOT, 'build', 'fpu', 'x87prog')
    src = os.path.join(ROOT, 'tools', 'x87prog.c')
    if not os.path.exists(exe) or os.path.getmtime(exe) < os.path.getmtime(src):
        subprocess.check_call(['gcc', '-O1', '-o', exe, src])
    progs = progs_p2(r, a.p2, a.programs) if a.p2 else []
    for _ in range(0 if a.p2 else a.programs):
        if a.stores:
            cw = 0x007F | (r.choice([0, 2, 3]) << 8) | (r.getrandbits(2) << 10)
            if r.random() < 0.1: cw &= ~0x20                      # (PE unmasked now and then: the slow path)
            prog = [(1, (5 << 3) | 3, le(cw, 2))]                 # FLDCW
            while len(prog) < r.randint(8, a.length):
                prog += block_stores(r)
            progs.append(prog)
        elif a.fast:
            prog = [(1, 0xE8, b''), (1, 0xE8, b''), (1, 0xEE, b'')]          # (fld1 fld1 fldz: accumulators)
            while len(prog) < r.randint(8, a.length):
                prog += block_fast(r) if r.random() < 0.45 else [instr_fast(r)]
            progs.append(prog)
        else:
            progs.append([instr(r) for _ in range(r.randint(4, a.length))])
    inp = []
    for prog in progs:
        inp.append('P')
        for esc, modrm, data in prog:
            inp.append('I %d %02X %s' % (esc, modrm, data.ljust(108, b'\0').hex().upper()))
        inp.append('E')
    out = subprocess.run([exe], input='\n'.join(inp) + '\n', capture_output=True, text=True,
                         check=True).stdout.split('\n')
    o = iter(out)
    with open(a.out, 'w') as f:
        for prog in progs:
            f.write('P\n')
            for esc, modrm, data in prog:
                _, sw, ax, after = next(o).split()
                f.write('I %d %02X %s %s %s %s\n' % (esc, modrm, data.ljust(108, b'\0').hex().upper(),
                                                     sw, ax, after))
            f.write('S %s\n' % next(o).split()[1])
    print('wrote %d programs to %s' % (len(progs), a.out))


if __name__ == '__main__':
    main()
