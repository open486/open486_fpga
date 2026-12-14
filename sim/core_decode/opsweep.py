#!/usr/bin/env python3
"""Decoder test vectors covering every opcode: random tails after each one- and two-byte
opcode, with and without 66h / 67h prefixes, in 16- and 32-bit code; lengths from objdump.
Each sample is 16 bytes followed by 15 NOPs, so objdump realigns at every slot."""
import random, re, subprocess, sys, tempfile, os
rnd = random.Random(5)
PREFIX = {0x66, 0x67, 0xF0, 0xF2, 0xF3, 0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65}
out = open(sys.argv[1], 'w'); total = 0
for mode in ('i386', 'i8086'):
    samples = []
    for two in (0, 1):
        for op in range(256):
            if not two and (op in PREFIX or op == 0x0F): continue
            for k in range(24):
                pre = rnd.choice([[], [], [0x66], [0x67], [0x66, 0x67], [0x2E], [0xF3]])
                modrm = rnd.choice([rnd.randrange(256), rnd.randrange(0x00, 0x40) | 0x04, rnd.randrange(0, 0x40) | 0x05,
                                    0x06 | (rnd.randrange(8) << 3), 0x44 | (rnd.randrange(8) << 3), 0x84 | (rnd.randrange(8) << 3)])
                sib = rnd.choice([rnd.randrange(256), rnd.randrange(256) | 0x05])
                tail = [modrm, sib] + [rnd.randrange(256) for _ in range(14)]
                b = pre + ([0x0F, op] if two else [op]) + tail
                samples.append(bytes(b[:16]))
    data = b''.join(s + b'\x90' * 15 for s in samples)
    with tempfile.NamedTemporaryFile(delete=False) as f: f.write(data); path = f.name
    dis = subprocess.run(['objdump', '-D', '-b', 'binary', '-m', mode, path], capture_output=True, text=True).stdout.split('\n')
    os.unlink(path)
    ins = []
    for ln in dis:
        m = re.match(r'\s*([0-9a-f]+):\t([0-9a-f ]+)\t(.*)', ln)
        if not m: continue
        a, l, t = int(m.group(1), 16), len(m.group(2).split()), m.group(3)
        if t.strip() == '' and ins: ins[-1][1] += l
        else: ins.append([a, l, t])
    for a, l, t in ins:
        if a % 31 != 0 or '(bad)' in t or l > 15: continue
        s = samples[a // 31]
        # objdump treats some prefix-only / junk forms specially: skip those with a mnemonic of a prefix
        if t.split()[0] in ('data16', 'addr16', 'addr32', 'data32', 'rex', 'lock', 'repz', 'repnz', 'cs', 'ds', 'es', 'ss', 'fs', 'gs', 'rep'): continue
        out.write('%d %d %s\n' % (1 if mode == 'i386' else 0, l, ' '.join('%02x' % x for x in s))); total += 1
print(total, 'vectors')
