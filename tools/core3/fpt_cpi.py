#!/usr/bin/env python3
"""c3n_fpt cycle costs: CPU cycles per instruction of each timed loop, after the loop overhead.
   tools/core3/fpt_cpi.py tools/lockstep/directed/c3n_fpt.S SIM.LOG [SIM.LOG ...]
Each loop runs 100 iterations between two post codes (`[post] NN at cycle C` in the simulation log). The body is the
lines between its label and `dec ecx`; section 0x10 (an empty loop) gives the overhead per iteration."""
import re, sys

def bodies(src):
    lines = open(src).read().split('\n')
    out, post, body, inb = {}, None, [], False
    for l in lines:
        s = l.split('#')[0].strip()
        m = re.match(r'mov\s+al,\s*0x([0-9a-fA-F]+)', s)
        if m:
            post = int(m.group(1), 16)
        elif re.match(r'^[4-9][0-9]:$', s) and post is not None and post >= 0x10:
            inb, body = True, []
        elif inb:
            if s.startswith('dec') and 'ecx' in s:
                out[post] = body; inb = False
            elif s and not s.startswith('.') and not re.match(r'^[0-9]:$', s):
                body.append(s)
    return out

def posts(log):
    p = {}
    for m in re.finditer(r'\[post\] ([0-9a-fA-F]+) at cycle (\d+)', open(log, errors='replace').read()):
        p.setdefault(int(m.group(1), 16), int(m.group(2)))
    return p

b = bodies(sys.argv[1])
logs = [posts(f) for f in sys.argv[2:]]
for k in sorted(b):
    row = []
    for p in logs:
        if k in p and k + 1 in p and 0x10 in p and 0x11 in p:
            ov = (p[0x11] - p[0x10]) / 100.0
            n = len(b[k]) or 1
            row.append('%7.2f' % (((p[k + 1] - p[k]) / 100.0 - ov) / n if k != 0x10 else ov))
        else:
            row.append('      -')
    print('%02x  %2d instr  %s   %s' % (k, len(b[k]), ' '.join(row), '; '.join(b[k][:3])))
