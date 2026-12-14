#!/usr/bin/env python3
"""Lockstep checker: compare the RTL's retire trace (sim/pc_soc +rtrace -> build/rtrace.txt)
with QEMU's (tools/lockstep/qemu_trace.py), instruction by instruction.

  compare.py RTL.txt REF.txt [--rom ROM.bin] [--flags-mask HEX] [--context N]

--rom (the 64 KB image at F0000) lets the checker see each instruction's bytes, for rules
that depend on the instruction (an IN loads a device value: QEMU's devices are not ours).

Both traces: one line per finished instruction, the state after it:
    EIP CS EFLAGS EAX ECX EDX EBX ESP EBP ESI EDI DS ES SS FS GS
- Leading records are skipped until both traces reach the same EIP (the RTL logs its reset).
- rep: our core logs every iteration with the next instruction's EIP, QEMU with the rep's own
  EIP (RF set while it runs). So a run of records with the same EIP keeps its last record on
  the RTL side and its first on the reference side; EFLAGS.RF (bit 16) is never compared.
- Known, accepted differences (ACCEPT below) are tolerated: the difference is remembered
  per field and carried along until the two sides agree on that field again.
- A test can list values where QEMU itself is known to be wrong: --accept FIELD:RTL:REF (run.sh takes
  them from the source's `# lockstep-accept:` lines). Only that exact pair of values is accepted, in that
  register, or in another one it is moved to.
- --expect FIELD:VALUE:EIP checks the RTL alone against a value QEMU does not give (a real 486's, where QEMU's
  differs and a compare.py rule accepts that difference): every RTL record at that EIP must hold VALUE in FIELD, and
  there must be one. run.sh / lsrun.sh take them from the source's `# lockstep-expect: FIELD VALUE LABEL` lines.
- --skip LO:HI drops the records of code the RTL runs alone (asynchronous event handlers), see --help.
Stops at the first real divergence and prints the records around it (--all: lists every difference
instead, as `# lockstep-accept:` lines - for writing a test's list, after checking each value)."""
import argparse, sys

F = ['eip', 'cs', 'eflags', 'eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi', 'ds', 'es', 'ss', 'fs', 'gs']

# name, field(s), xor-mask the difference has to fit in, why
ACCEPT = [
    ('cr0-reset', ('eax', 'ebx', 'ecx', 'edx', 'esi', 'edi', 'ebp'), 0x60000000,
     'a 486 resets CR0 to 60000010h (CD, NW set); our core to 00000010h - visible after MOV r32,CR0'),
]
# (docs/CPU_DIFFERENCES.md lists every accepted difference and why)

SKIP = []                                       # (--skip) EIP ranges whose records are dropped from both traces

def load(p, keep):
    out = []
    skipped = False
    with open(p) as f:
        for ln in f:
            v = ln.split()
            if len(v) != len(F): continue
            r = dict(zip(F, (int(x, 16) for x in v)))
            if any(lo <= r['eip'] < hi for lo, hi in SKIP):
                skipped = True; continue
            if SKIP: r['sk'] = skipped; skipped = False
            if out and out[-1]['eip'] == r['eip'] and out[-1]['cs'] == r['cs']:     # rep iterations (a far transfer to the same offset is not one)
                if keep == 'last': out[-1] = r
                continue
            out.append(r)
    return out

CODE = []                                       # (--code) extra code: (linear base, bytes)

def opcode(rom, r):
    """The bytes of the instruction that starts at record r's EIP (ROM code: real mode F000:xxxx or flat
    protected mode at F0000-FFFFF; or a --code region), prefixes skipped; None if unknown."""
    lin = (r['cs'] << 4) + r['eip'] if r['cs'] == 0xf000 else r['eip']
    b = None
    for base, data in CODE:
        if base <= lin < base + len(data): b = data[lin - base:lin - base + 16]
    if b is None:
        if rom is None or not 0xf0000 <= lin < 0x100000: return None
        b = rom[lin - 0xf0000:lin - 0xf0000 + 16]
    k = 0
    while k < len(b) and b[k] in (0x66, 0x67, 0xf2, 0xf3, 0xf0, 0x26, 0x2e, 0x36, 0x3e, 0x64, 0x65): k += 1
    return b[k:]

CF, PF, AF, ZF, SF, OF = 0x1, 0x4, 0x10, 0x40, 0x80, 0x800

def undef_flags(op, prev):
    """EFLAGS bits the instruction starting with bytes op leaves undefined (Intel 486 manual);
    prev = the state before it (for shift counts in CL)."""
    if not op: return 0
    b0 = op[0]; modrm = op[1] if len(op) > 1 else 0; reg = (modrm >> 3) & 7
    if b0 in (0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d,
              0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x84, 0x85, 0xa8, 0xa9):
        return AF                                                  # AND OR XOR TEST
    if b0 in (0x80, 0x81, 0x83) and reg in (1, 4, 6): return AF    # OR AND XOR imm
    if b0 in (0xf6, 0xf7):
        if reg == 0: return AF                                     # TEST imm
        if reg in (4, 5): return SF | ZF | AF | PF                 # MUL IMUL
        if reg in (6, 7): return CF | PF | AF | ZF | SF | OF       # DIV IDIV
    if b0 in (0x69, 0x6b): return SF | ZF | AF | PF                # IMUL r, r/m, imm
    if b0 in (0xc0, 0xc1, 0xd0, 0xd1, 0xd2, 0xd3):                 # shifts / rotates
        if b0 in (0xd0, 0xd1): n = 1
        elif b0 in (0xd2, 0xd3): n = prev['ecx'] & 31
        else:
            # immediate after ModR/M (+SIB/disp for memory forms; the generator uses registers)
            n = op[2] & 31 if (modrm >> 6) == 3 and len(op) > 2 else 2
        if n == 0: return 0
        m = OF if n > 1 else 0
        if reg >= 4: m |= AF                                       # SHL SHR SAL SAR
        return m
    if b0 in (0x37, 0x3f): return OF | SF | ZF | PF                # AAA AAS
    if b0 in (0x27, 0x2f): return OF                               # DAA DAS
    if b0 in (0xd4, 0xd5): return OF | AF | CF                     # AAM AAD
    if b0 == 0x0f and len(op) > 1:
        b1 = op[1]; modrm = op[2] if len(op) > 2 else 0; reg = (modrm >> 3) & 7
        if b1 == 0xaf: return SF | ZF | AF | PF                    # IMUL r, r/m
        if b1 in (0xbc, 0xbd): return CF | OF | SF | AF | PF       # BSF BSR
        if b1 in (0xa3, 0xab, 0xb3, 0xbb, 0xba): return OF | SF | AF | PF   # BT BTS BTR BTC
        if b1 in (0xa4, 0xac, 0xa5, 0xad):                         # SHLD SHRD
            n = (op[3] & 31) if b1 in (0xa4, 0xac) and (modrm >> 6) == 3 and len(op) > 3 else (prev['ecx'] & 31 if b1 in (0xa5, 0xad) else 2)
            if n == 0: return 0
            return AF | (OF if n > 1 else 0)
    return 0

# rules that depend on the instruction: opcode test, fields, mask, name
INSN = [
    (lambda op: op[:1] in (b'\xe4', b'\xe5', b'\xec', b'\xed'), ('eax',), 0xffffffff, 'in-device-value'),
    # the generated #PF handler starts with xchg ebp,[esp]: EBP = the error code. For a
    # read-modify-write (ADD [m],r ...) faulting on its read, our core (like a 486:
    # the read is checked with write intent) reports W/R = 1; QEMU reports 0.
    (lambda op: op[:3] == b'\x87\x2c\x24', ('ebp',), 0x2, 'pf-errcode-rmw'),
    # LAR r32: bits 19:16 of the result are undefined (Intel: mask 00FxFF00h); our core returns
    # the descriptor's limit bits there, QEMU zeroes them
    (lambda op: op[:2] == b'\x0f\x02', ('eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi'), 0x000f0000, 'lar-undefined-bits'),
    # FNSTSW AX: C1 (bit 9). A 486 clears it in compares and most arithmetic; QEMU leaves the last FPREM / FXAM value
    (lambda op: op[:2] == b'\xdf\xe0', ('eax',), 0x200, 'fnstsw-c1'),
    # (CPU586) RDTSC / RDMSR (10h: the TSC; any other index is #GP on our core): the time-stamp counter's value differs
    # from QEMU's. The difference is carried until the register is overwritten; TSC values are checked by self-checking
    # tests (tools/lockstep/directed/p5_tsc.S), not against QEMU
    (lambda op: op[:2] in (b'\x0f\x31', b'\x0f\x32'), ('eax', 'edx'), 0xffffffff, 'tsc-value'),
]

def fmt(r):
    return ' '.join('%s=%x' % (k, r[k]) for k in F)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('rtl'); ap.add_argument('ref')
    ap.add_argument('--flags-mask', type=lambda x: int(x, 16), default=0,
                    help='EFLAGS bits never compared (e.g. 10 for AF)')
    ap.add_argument('--context', type=int, default=4)
    ap.add_argument('--rom', default=None)
    ap.add_argument('--code', action='append', default=[], help='HEXBASE:FILE - code the program runs at that linear address')
    ap.add_argument('--accept', action='append', default=[], help='FIELD:RTL:REF (hex) - a known reference error')
    ap.add_argument('--expect', action='append', default=[],
                    help='FIELD:VALUE:EIP (hex) - every RTL record at EIP must hold VALUE (a 486 value QEMU lacks)')
    ap.add_argument('--all', action='store_true', help='list every difference, do not stop')
    ap.add_argument('--skip', action='append', default=[],
                    help='LO:HI (hex) - drop records whose EIP is in [LO, HI) from both traces: handlers of events only '
                         'the RTL has (IRQs - QEMU steps with interrupts masked - and what they cause: #NM after an IRQ '
                         'set TS, #PF on a page an IRQ unmapped). After them the record of IRET (the same EIP as the '
                         'record before the event, the state restored) folds into it like a rep iteration')
    a = ap.parse_args()
    known = set()
    for t in a.accept:
        fld, x, y = t.split(':'); known.add((fld, int(x, 16), int(y, 16)))
    for c in a.code:
        base, f = c.split(':', 1); CODE.append((int(base, 16), open(f, 'rb').read()))
    rom = open(a.rom, 'rb').read() if a.rom else None
    for t in a.skip:
        lo, hi = t.split(':'); SKIP.append((int(lo, 16), int(hi, 16)))
    rtl, ref = load(a.rtl, 'last'), load(a.ref, 'first')
    a.flags_mask |= 0x10000                    # RF
    # align on the first EIP the reference has
    i = next((k for k, r in enumerate(rtl) if r['eip'] == ref[0]['eip']), None)
    if i is None: sys.exit('no common starting EIP (ref starts at %x)' % ref[0]['eip'])
    rtl = rtl[i:]
    # (--expect) the RTL alone against the 486's value
    for t in a.expect:
        fld, v, e = t.split(':'); v, e = int(v, 16), int(e, 16)
        hits = [r for r in rtl if r['eip'] == e]
        if not hits:
            print('EXPECT FAILED: no RTL record at EIP %x (%s = %x expected)' % (e, fld, v)); sys.exit(1)
        for r in hits:
            if r[fld] != v:
                print('EXPECT FAILED: at EIP %x the RTL has %s = %x, a 486 gives %x' % (e, fld, r[fld], v)); sys.exit(1)
    carried = {}            # field -> (accepted xor difference, rule name)
    saved_flags = 0         # the last accepted EFLAGS difference that went away (see IRET)
    moved_ok = set()        # (rtl value, ref value) pairs accepted in some register
    used = set()
    same = lambda x, y: all(x[f] == y[f] for f in F if f != 'eflags') and ((x['eflags'] ^ y['eflags']) & ~a.flags_mask) == 0
    n = min(len(rtl), len(ref))
    k = -1
    while k + 1 < n:
        k += 1
        a_, b_ = rtl[k], ref[k]
        # (--skip) QEMU's single step sometimes runs an instruction retried after an exception handler's IRET in the
        # same step as the IRET: its trace then lacks that record. Right after a skipped handler only, an RTL record
        # the reference does not have is dropped when the next one matches the reference exactly
        if SKIP and (a_.get('sk') or b_.get('sk')) and a_['eip'] != b_['eip'] and k + 1 < len(rtl) and same(rtl[k + 1], b_):
            del rtl[k]; n = min(len(rtl), len(ref)); a_ = rtl[k]; used.add('qemu-merged-step')
        bad = []
        for fld in F:
            x, y = a_[fld], b_[fld]
            if fld == 'eflags': x &= ~a.flags_mask; y &= ~a.flags_mask
            d = x ^ y
            if d == 0:
                if fld == 'eflags' and fld in carried: saved_flags = carried[fld][0]   # pushed with an exception?
                carried.pop(fld, None); continue
            if fld in carried and carried[fld][0] == d: continue
            rule = next((r for r in ACCEPT if fld in r[1] and (d & ~r[2]) == 0), None)
            # an accepted value moved to another register (MOV, XCHG, PUSH/POP, ...)
            if rule is None and fld not in ('eip', 'eflags') and (x, y) in moved_ok:
                rule = ('accepted-value-moved',)
            op = opcode(rom, ref[k - 1]) if k > 0 else None      # the instruction just finished
            prev_ok = carried[fld][0] if fld in carried else 0   # an earlier accepted difference still present
            if rule is None and fld == 'eflags' and op and (d & ~(undef_flags(op, ref[k - 1]) | prev_ok)) == 0:
                rule = ('undefined-flags',)
            # IRET restores EFLAGS pushed by an exception: an undefined-flag difference the
            # interrupted program had comes back (it was masked when it first appeared)
            if rule is None and fld == 'eflags' and op and op[:1] == b'\xcf' and (d & ~(saved_flags | prev_ok)) == 0:
                rule = ('iret-restores-undefined-flags',)
            if rule is None and (fld, x, y) in known:
                rule = ('test-known-reference-error',)
            if rule is None and op:
                ir = next((r for r in INSN if r[0](op) and fld in r[1] and (d & ~r[2]) == 0), None)
                if ir: rule = (ir[3],)
            if rule:
                carried[fld] = (d, rule[0]); used.add(rule[0])
                if fld not in ('eip', 'eflags'): moved_ok.add((x, y))
                continue
            bad.append('%s rtl=%x ref=%x' % (fld, a_[fld], b_[fld]))
        if bad and a.all:
            for b in bad:
                fld, xv, yv = b.split()[0], int(b.split('rtl=')[1].split()[0], 16), int(b.split('ref=')[1], 16)
                print('# lockstep-accept: %s %x %x    (instruction %d, EIP %x)' % (fld, xv, yv, k, b_['eip']))
                carried[fld] = (xv ^ yv, 'listed'); moved_ok.add((xv, yv))
            continue
        if bad:
            print('DIVERGENCE at instruction %d (after the instruction ending at the EIPs below): %s' % (k, '; '.join(bad)))
            for j in range(max(0, k - a.context), min(n, k + 2)):
                print('  %s %6d rtl %s' % ('>' if j == k else ' ', j, fmt(rtl[j])))
                print('  %s %6s ref %s' % ('>' if j == k else ' ', '', fmt(ref[j])))
            print('accepted differences used: %s' % (', '.join(sorted(used)) or 'none'))
            sys.exit(1)
    # the RTL stopping early (a stopped core, a hang) is a failure, not a shorter match (the reference
    # normally has one record more: the last instruction's end)
    if len(rtl) + 1 < len(ref):
        print('SHORT: the RTL stopped after %d of the reference\'s %d records (next ref EIP %x)'
              % (len(rtl), len(ref), ref[len(rtl)]['eip']))
        sys.exit(1)
    print('MATCH: %d instructions (rtl %d, ref %d records); accepted differences used: %s'
          % (n, len(rtl), len(ref), ', '.join(sorted(used)) or 'none'))

if __name__ == '__main__':
    main()
