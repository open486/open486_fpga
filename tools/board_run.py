#!/usr/bin/env python3
"""Unattended board run: load a bitstream over JTAG, record the UART, type keys, decode snapshots.

  board_run.py BITFILE [--seconds 240] [--out DIR] [--port /dev/ttyUSB1]
               [--at T TEXT]... [--repeat T0 T1 PERIOD KEY]...

For a DEBUG_SNAP (+ UART_KBD) build of our core. dbg_snap takes snapshots by itself (when the
core's trail freezes, and every ~2.7 s); UART_KBD types the bytes this script sends as set-2 scan
codes. TEXT is typed literally, with {KEY} for named keys ({ENTER} {ESC} {F8} {SHIFT+F5} {DOWN} ...).
  --at 40 "cd \\games\\wolf3d{ENTER}wolf3d{ENTER}"      type at 40 s after loading
  --repeat 3 25 0.3 F8                                  press F8 every 0.3 s from 3 s to 25 s
Writes DIR/uart.raw and DIR/report.txt and prints the report: a timeline of the snapshots, every
exception seen, the first frozen snapshot and the last one decoded in full.
Loading replaces whatever runs on the board (Windows reboots).
Core 3 run-time freeze rule (--freeze, sent over the UART right after loading: escape C3h + 8 bytes; see
hw/rtl/cpu/core3/c3_dbg.v): comma-separated terms
  vec=0e | vec=any     the exception vector (default any)       cpl0      at CPL 0 only
  anymode              also in real / V86 mode (default: protected mode outside V86)
  cr2=HHHH/MMMM        CR2[31:16] & MMMM == HHHH                 cr2!=HHHH/MMMM   ... does NOT match
  count=N              freeze on the (N+1)-th match (default 0)
  st=OOO[/DDDDDDDD]    (gdifix builds) a store watch instead: the committed store into the dword at page offset OOO
                       (hex, any page, any size) whose data is DDDDDDDD (no /DATA: any data); entry 0 is "exception
                       0xfd", its third word the store's data. e.g. --freeze "st=9f0/0000016f" (GDI 54FE's frame)
  stip=HHHH            (with st=) ... and the store's instruction has EIP[15:0] == HHHH; a /DATA of st= then
                       compares the data's low 16 bits. e.g. --freeze "st=9f0,stip=28e1" (QT_Thunk's PUSH [BFFBC07C])
  irq                  hardware interrupts match too (their vector), e.g. --freeze "vec=75,irq" (the first IRQ 13
                       under CWSDPMI: the trail then ends with the 2048 micro-ops before the x87 error's interrupt)
  ip=HHHH/MMMM         (stallw builds, C3w6 on) the faulting EIP[15:0] & MMMM == HHHH (instead of a CR2 term);
                       ip!=HHHH/MMMM  ... does NOT match. e.g. --freeze "vec=0d,ip=5d89/ffff"
  cs=HHHH[/MMMM]        (stallw builds, C3w7 on) the faulting instruction's CS selector & MMMM == HHHH (one of
                       cr2= / ip= / cs=); cs!= ... does NOT match. e.g. --freeze "vec=0d,cs=040f" (GDI's code)
  now                  (stallw builds) freeze at once - with --no-load, dumps the trail of a core that is running
                       or stuck now (entry 0: "exception 0xfe")
  nowd                 (stallw builds) the stall watchdog off. It is on by default: nothing committed for 2^26
                       clocks while not halted (0.9 s at 75 MHz) freezes the trail (entry 0: "exception 0xff")
  e.g. --freeze "vec=0e,cpl0,cr2!=c000/c000"   (the first ring-0 #PF with CR2 below C0000000)
       --freeze "vec=0e,cpl0,cr2=2ee8/ffff"
After the frozen snapshot core 3 prints its commit trail (the last 2048 committed micro-ops); the report lists it
oldest first (flags: R = register write rN, S = ESP write, M = store, E = instruction end; X = exception, I = interrupt).
Core 3 (CORE3 DEBUG_SNAP UART_KBD): its record (hw/rtl/cpu/core3/c3_dbg.v, dword 74 = C3E00000h, or C3E00001h with the units' state) is decoded with
the PIC's state, the last 4 events of any kind (hardware interrupts too), IF / halted and the freeze registers.
"""
import argparse, os, re, struct, subprocess, sys, threading, time

VIVADO = os.environ.get('VIVADO', 'vivado')    # (Vivado 2025.2: on PATH, or its path in $VIVADO)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------------------------------------------------------------- set-2 scan codes
S2 = dict(zip('abcdefghijklmnopqrstuvwxyz',
              [0x1C, 0x32, 0x21, 0x23, 0x24, 0x2B, 0x34, 0x33, 0x43, 0x3B, 0x42, 0x4B, 0x3A, 0x31, 0x44, 0x4D,
               0x15, 0x2D, 0x1B, 0x2C, 0x3C, 0x2A, 0x1D, 0x22, 0x35, 0x1A]))
S2.update(zip('1234567890', [0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45]))
S2.update({' ': 0x29, '\\': 0x5D, '.': 0x49, '-': 0x4E, '=': 0x55, '/': 0x4A, ';': 0x4C, "'": 0x52, ',': 0x41,
           '[': 0x54, ']': 0x5B, '`': 0x0E})
SHIFTED = {':': ';', '_': '-', '+': '=', '?': '/', '"': "'", '<': ',', '>': '.', '!': '1', '@': '2', '#': '3',
           '$': '4', '%': '5', '^': '6', '&': '7', '*': '8', '(': '9', ')': '0'}
NAMED = {'ENTER': 0x5A, 'ESC': 0x76, 'SPACE': 0x29, 'TAB': 0x0D, 'BKSP': 0x66, 'SHIFT': 0x12, 'CTRL': 0x14,
         'ALT': 0x11, 'F1': 0x05, 'F2': 0x06, 'F3': 0x04, 'F4': 0x0C, 'F5': 0x03, 'F6': 0x0B, 'F7': 0x83,
         'F8': 0x0A, 'F9': 0x01, 'F10': 0x09, 'F11': 0x78, 'F12': 0x07}
EXTENDED = {'UP': 0x75, 'DOWN': 0x72, 'LEFT': 0x6B, 'RIGHT': 0x74}

def key_bytes(name):
    """one key (a character or a name, optionally SHIFT+/CTRL+/ALT+ prefixed): make + break bytes"""
    mods = []
    while '+' in name and len(name) > 1:
        m, name = name.split('+', 1)
        mods.append(NAMED[m.upper()])
    if len(name) == 1:
        c = name
        if c.isupper(): mods.append(0x12); c = c.lower()
        elif c in SHIFTED: mods.append(0x12); c = SHIFTED[c]
        seq = [[S2[c]], [0xF0, S2[c]]]
    elif name.upper() in EXTENDED:
        k = EXTENDED[name.upper()]; seq = [[0xE0, k], [0xE0, 0xF0, k]]
    else:
        k = NAMED[name.upper()]; seq = [[k], [0xF0, k]]
    out = [[m] for m in mods] + seq + [[0xF0, m] for m in reversed(mods)]
    return out

def text_keys(text):
    keys = []
    for m in re.finditer(r'\{([^}]+)\}|(.)', text, re.S):
        if m.group(1): keys.append(m.group(1))
        elif m.group(2) == '\n': keys.append('ENTER')
        else: keys.append(m.group(2))
    return keys

def send_key(ser, name):
    for chunk in key_bytes(name):
        for b in chunk:
            ser.write(bytes([b])); time.sleep(0.004)        # PS/2 sends ~1 byte/ms; leave room
        time.sleep(0.02)
    time.sleep(0.03)

# ---------------------------------------------------------------- board
def program(bit):
    r = subprocess.run([VIVADO, '-mode', 'batch', '-nojournal', '-nolog', '-source',
                        os.path.join(ROOT, 'hw/scripts/program.tcl'), '-tclargs', bit],
                       capture_output=True, text=True)
    return 'PROGRAMMED' in r.stdout

# ---------------------------------------------------------------- snapshots
def snapshots(text):
    """each SNAP block: header (7 words) + 1 stack line + 4 code lines + 10 extra lines"""
    out = []
    lines = text.split('\n')
    for i, l in enumerate(lines):
        if not l.startswith('SNAP '): continue
        try:
            head = [int(x, 16) for x in l.split()[1:8]]
            body = []
            for k in range(1, 16): body += [0 if x.startswith('-') else int(x, 16) for x in lines[i + k].split()]   # (-------- : code not readable)
            if len(head) < 7 or len(body) < 8 + 32 + 80: continue
            out.append((head, body[:8], body[8:40], body[40:120]))
        except (ValueError, IndexError):
            continue
    return out

VEC = {0xfe: 'FREEZE-NOW', 0xff: 'STALL-WATCHDOG', 0: '#DE', 1: '#DB', 3: '#BP', 4: '#OF', 5: '#BR', 6: '#UD', 7: '#NM', 8: '#DF', 10: '#TS', 11: '#NP',
       12: '#SS', 13: '#GP', 14: '#PF', 16: '#MF', 17: '#AC'}

def excs(x):
    out = []
    for k in range({0xC3E00001: 5, 0xC3E00002: 4}.get(x[74], 8)):   # (stall3 layout: 5, then the units' state; C3h6: 4)
        e, ve, c2 = x[41 + 3 * k], x[42 + 3 * k], x[43 + 3 * k]
        if e or ve: out.append((e, ve, c2))
    return out

def exc_str(e):
    ip, ve, c2 = e
    v = (ve >> 16) & 0xff
    return 'eip %08x  cpl %d  %-4s (%02x) err %04x  cr2 %08x' % (ip, (ve >> 28) & 3, VEC.get(v, ''), v, ve & 0xffff, c2)

def is_c3(x):
    return x[74] in (0xC3E00000, 0xC3E00001, 0xC3E00002)           # core 3's layouts (hw/rtl/cpu/core3/c3_dbg.v)

# (stall3) dwords 56-64 of layout C3E00001h: the units' state at the freeze - (name, bits) MSB first (c3_dbg.v)
UNITS = [
    ('c3_fpu', [('wp', 6), ('cp', 6), ('sent', 6), ('rp', 6), ('rf_wp', 6), ('', 2)]),
    ('c3_fpu', [('dcnt', 4), ('lag', 7), ('open', 1), ('snt', 1), ('wildp', 1), ('go_r', 1), ('mf_r', 1), ('mfq', 1), ('hr', 1),
                ('fdn', 1), ('axok', 1), ('cf_ok', 1), ('s_es', 1), ('s_msk', 1), ('s_cnt', 6), ('', 3)]),
    ('c3_fpx', [('st', 3), ('k', 5), ('r_n', 5), ('h_v', 1), ('h_start', 1), ('h_abort', 1), ('busy', 1), ('idle', 1), ('quiet', 1),
                ('cf_rp', 6), ('started', 6), ('', 1)]),
    ('c3_fpx', [('h_op', 11), ('out_valid', 1), ('out_skip', 1), ('busy_run', 1), ('rf_space', 1), ('sn_req', 1), ('gap', 1),
                ('pv', 1), ('axl', 1), ('ferr', 1), ('unimpl', 1), ('rf_wp', 6), ('', 5)]),
    ('c3_dmem', [('sq_n', 3), ('q_pnd', 4), ('q_dead', 4), ('m_v', 1), ('m_pend', 1), ('m_cf', 1), ('m_ri', 1), ('m_use', 1),
                 ('m_have', 1), ('m_ldu', 1), ('m_sto', 1), ('a2_v', 1), ('a2_ld', 1), ('sel_m', 1), ('sel_d', 1), ('la_ok', 1),
                 ('mp_acc', 1), ('e_wait', 1), ('', 6)]),
    ('W', [('w_v', 1), ('own_w', 1), ('cmt', 1), ('w_st', 1), ('w_flt', 1), ('fp_hold', 1), ('fp_mf', 1), ('wk_need', 1),
           ('wk_dn', 1), ('wk_f', 1), ('wk_req', 1), ('ev_pend', 1), ('int_r', 1), ('w_io', 1), ('io_dn', 1), ('srs_p', 1),
           ('smc_p', 1), ('w_hser', 1), ('w_slow', 1), ('w_cross', 1), ('class', 6), ('', 6)]),
    ('c3_mem fetch', [('f_st', 2), ('c_v', 1), ('ic_busy', 1), ('f_on', 1), ('smc_hold', 1), ('ws_v', 1), ('cp_ok', 1), ('ct_v', 1),
                      ('iq_flush', 1), ('iq_n', 4), ('pq_n', 4), ('rc_held', 1), ('rc_trig', 1), ('eb_trig', 1), ('eb_req', 1),
                      ('b_state', 2), ('wb_n', 4), ('inv_fl', 1), ('f_idle', 1), ('', 2)]),
    ('c3_mem', [('spend', 32)]),
    ('c3_mem engine', [('k_st', 4), ('e_st', 4), ('eng', 1), ('ini', 1), ('s_v', 1), ('r_v', 1), ('rp_v', 1), ('r_bad', 1), ('acc', 1),
                       ('wk_done', 1), ('wk_flt', 1), ('wk_ed', 1), ('c_dead', 1), ('avm_read', 1), ('avm_write', 1),
                       ('avm_waitrequest', 1), ('f_ll32', 1), ('ct_miss', 1), ('ct_good_r', 1), ('cp_v', 1), ('pq_head_kind', 2), ('lim_mk', 1), ('pg_mk', 1), ('f_past', 1), ('f_atl', 1)]),
]

# (C3h6) dword 53 of layout C3E00002h: c3_decode's D1 / D2 state
DC = ('D1 / D2', [('ring', 6), ('fend', 1), ('fpf', 1), ('tqf', 1), ('mka', 1), ('d1_stop', 1), ('pmk', 1), ('pcnt', 4), ('d2_v', 1),
                  ('own_d2', 1), ('bad_now', 1), ('d2_lim', 1), ('d2_L', 4), ('d2_cnt', 4), ('ser_pend', 1), ('q_full', 1), ('evh', 1),
                  ('fe_rs', 1)])

def units_str(x):
    r = ['  unit state at the freeze (dwords 56-64%s):' % (', 53' if x[74] == 0xC3E00002 else '')]
    for i, (u, fl) in enumerate(UNITS + ([DC] if x[74] == 0xC3E00002 else [])):
        w, p, t = x[56 + i if i < len(UNITS) else 53], 32, []
        for n, b in fl:
            p -= b
            if n: t.append('%s %s' % (n, ('%x' % (w >> p & ((1 << b) - 1))) if b > 1 else (w >> p & 1)))
        r.append('    %-13s %08x  %s' % (u, w, ' '.join(t)))
    if x[74] == 0xC3E00002:
        r.append('    fetch         f_ll %08x  fp %08x  (dwords 54, 55)' % (x[54], x[55]))
    return r

EVF = ((7, 'hw-int'), (6, 'INT-n'), (5, 'VM'), (4, 'PE'), (3, 'in-delivery'))

def ev_str(ip, cv, sp):
    f = (cv >> 8) & 0xff
    fl = ' '.join(n for b, n in EVF if f >> b & 1)
    v = cv & 0xff
    kind = '' if f & 0xC0 else VEC.get(v, 'exc')
    return 'eip %08x  cs %04x  vec %02x %-4s cpl %d  esp %08x  [%s]' % (ip, cv >> 16, v, kind, f & 3, sp, fl)

def pic_str(x):
    m, sl, iv = x[21], x[22], x[23]
    return ('PIC master IMR %02x ISR %02x IRR %02x | slave IMR %02x ISR %02x IRR %02x | presents vector %02x INTR %d hold %d'
            % (m >> 16 & 0xff, m >> 8 & 0xff, m & 0xff, sl >> 16 & 0xff, sl >> 8 & 0xff, sl & 0xff, iv >> 16 & 0xff, iv >> 31, iv >> 30 & 1))

def decode(snap):
    head, stk, code, x = snap
    if is_c3(x): return decode_c3(snap)
    ip, cs, ssb, esp, ebp, cr3, codeat = head
    r = ['SNAP  ip %08x  cs %04x  ss_base %08x  esp %08x  ebp %08x  cr3 %08x' % (ip, cs, ssb, esp, ebp, cr3),
         '  EFLAGS %08x  CR0 %08x (PE %d PG %d)  last vector %02x  transfers %d  frozen %d' %
         (x[36], x[37], x[37] & 1, x[37] >> 31, x[38], x[39], x[40] & 1),
         '  stack: ' + ' '.join('%08x' % w for w in stk),
         '  trail (newest first: from -> to, ESP after):']
    for k in range(12):
        f, t, sp = x[3 * k], x[3 * k + 1], x[3 * k + 2]
        if f or t:
            note = '   <- exception %s, error %04x' % (VEC.get(t & 0xff, hex(t & 0xff)), sp & 0xffff) if t >> 8 == 0xEEEEEE else ''
            if t >> 8 == 0xC3C3C3: note = '   <- ring-3 %s loop (2000th in a row in this page), error %04x; at the freeze EBX field = EDX, ESP field = CS:IP' % (VEC.get(t & 0xff, hex(t & 0xff)), sp & 0xffff)
            if t >> 16 == 0xB1B1: note = '   <- IRET of INT %02x left SP %04x, the interrupt came at SP %04x' % (t & 0xff, sp & 0xffff, sp >> 16)
            r.append('    %08x -> %08x   esp %08x%s' % (f, t, sp, note))
    r.append('  exceptions outside V86 (newest first):')
    for e in excs(x): r.append('    ' + exc_str(e))
    r.append('  IRETs that left a different SP than their interrupt came with (%d in all; last 3 sites):' % x[74])
    for k in range(3):
        a, v, sp = x[65 + 3 * k], x[66 + 3 * k], x[67 + 3 * k]
        if a or v: r.append('    IRET at %08x (back to CS %04x) of INT %02x: SP %04x at the interrupt, %04x after' % (a, v >> 16, v & 0xff, sp >> 16, sp & 0xffff))
    r.append('  at the freeze: DS %04x ES %04x  SS %04x attr %04x  EAX %08x EBX %08x ESP (IRET freeze: CS:IP) %08x' %
             (x[75] >> 16, x[75] & 0xffff, x[76] >> 16, x[76] & 0xffff, x[77], x[78], x[79]))
    r.append('  code at %08x: %s' % (codeat, b''.join(struct.pack('<I', w) for w in code).hex()))
    return '\n'.join(r)

def decode_c3(snap):
    head, stk, code, x = snap
    ip, cs, ssb, esp, ebp, cr3, codeat = head
    ef = x[36]
    r = ['SNAP (core 3)  ip %08x  cs %04x  ss_base %08x  esp %08x  ebp %08x  cr3 %08x' % (ip, cs, ssb, esp, ebp, cr3),
         '  EFLAGS %08x (IF %d VM %d)  CR0 %08x (PE %d PG %d)  last vector %02x  transfers %d  frozen %d  halted %d' %
         (ef, ef >> 9 & 1, ef >> 17 & 1, x[37], x[37] & 1, x[37] >> 31, x[38], x[39], x[40] & 1, x[40] >> 1 & 1),
         '  CPU INTR %d vector %02x (clk_cpu side)  hardware interrupts taken %d (16 bits, wraps)  exceptions: %d listed, %d in all (incl. INT n)' %
         (x[40] >> 3 & 1, x[40] >> 8 & 0xff, x[40] >> 16, x[65], x[66]),
         '  ' + pic_str(x),
         '  stack: ' + ' '.join('%08x' % w for w in stk),
         '  trail (newest first: linear from -> to, ESP after):']
    for k in range(7):
        f, t, sp = x[3 * k], x[3 * k + 1], x[3 * k + 2]
        if f or t:
            note = ('   <- store watch: the store\'s data %08x (the freeze)' % sp if t == 0xEEEEEEFD else
                    '   <- exception %s, error %04x (the freeze)' % (VEC.get(t & 0xff, hex(t & 0xff)), sp & 0xffff)) if t >> 8 == 0xEEEEEE else ''
            r.append('    %08x -> %08x   esp %08x%s' % (f, t, sp, note))
    r.append('  last events of any kind (newest first; interrupts / INT n: the return EIP):')
    for k in range(4):
        if x[24 + 3 * k] or x[25 + 3 * k]: r.append('    ' + ev_str(x[24 + 3 * k], x[25 + 3 * k], x[26 + 3 * k]))
    r.append('  exceptions in protected mode outside V86 (newest first):')
    for e in excs(x): r.append('    ' + exc_str(e))
    if x[40] & 1:
        r.append('  at the freeze: CS %04x CPL %d%s  EAX %08x EBX %08x ECX %08x EDX %08x ESI %08x EDI %08x EBP %08x ESP %08x' %
                 (x[67] >> 16, x[67] >> 8 & 3, ' (a fault while delivering an event)' if x[67] & 1 else '',
                  x[77], x[78], x[68], x[69], x[70], x[71], x[72], x[79]))
        r.append('                 EFLAGS %08x  DS %04x ES %04x  SS %04x attr %04x' % (x[73], x[75] >> 16, x[75] & 0xffff, x[76] >> 16, x[76] & 0xffff))
    if x[74] in (0xC3E00001, 0xC3E00002): r += units_str(x)
    r.append('  code at %08x: %s' % (codeat, b''.join(struct.pack('<I', w) for w in code).hex()))
    return '\n'.join(r)

def freeze_cfg(spec):
    """--freeze terms -> c3_dbg's 64-bit cfg"""
    cfg = 1 << 8; vec_set = False; st = {}
    for t in [x.strip().lower() for x in spec.split(',') if x.strip()]:
        if t.startswith('vec='):
            v = t[4:]
            if v == 'any': cfg |= 1 << 9
            else: cfg |= int(v, 16) & 0xff
            vec_set = True
        elif t == 'cpl0': cfg |= 1 << 10
        elif t == 'anymode': cfg |= 1 << 11
        elif t == 'irq': cfg |= 1 << 14
        elif t == 'now': cfg |= 1 << 24                 # (stallw) freeze at once (with --no-load: dump the trail now)
        elif t == 'nowd': cfg |= 1 << 15                # (stallw) the stall watchdog off
        elif t.startswith('cr2=') or t.startswith('cr2!='):
            inv = t.startswith('cr2!='); hv, mv = t.split('=', 1)[1].split('/')
            cfg |= (1 << 12) | (inv << 13) | ((int(hv, 16) & 0xffff) << 32) | ((int(mv, 16) & 0xffff) << 48)
        elif t.startswith('ip=') or t.startswith('ip!='):    # (stallw builds) the faulting EIP's low 16 bits
            inv = t.startswith('ip!='); hv, mv = t.split('=', 1)[1].split('/')
            cfg |= (1 << 12) | (inv << 13) | (1 << 25) | ((int(hv, 16) & 0xffff) << 32) | ((int(mv, 16) & 0xffff) << 48)
        elif t.startswith('cs=') or t.startswith('cs!='):    # (stallw, C3w7 on) the faulting instruction's CS selector
            inv = t.startswith('cs!='); hv, mv = (t.split('=', 1)[1] + '/ffff').split('/')[:2]
            cfg |= (1 << 12) | (inv << 13) | (1 << 26) | ((int(hv, 16) & 0xffff) << 32) | ((int(mv, 16) & 0xffff) << 48)
        elif t.startswith('st='):                       # (gdifix) store watch: st=OFFS[/DATA] (page offset, hex)
            v = t[3:].split('/'); st['off'] = int(v[0], 16); st['data'] = int(v[1], 16) if len(v) > 1 else None
            vec_set = True
        elif t.startswith('stip='): st['ip'] = int(t[5:], 16) & 0xffff   # (gdifix) ... by the store's EIP[15:0]
        elif t.startswith('count='): cfg |= (int(t[6:]) & 0xff) << 16
        else: raise SystemExit('--freeze: unknown term ' + t)
    if not vec_set: cfg |= 1 << 9
    if st:
        if 'off' not in st: raise SystemExit('--freeze: stip= needs st=')
        o = st['off'] >> 2
        cfg |= (1 << 27) | (o & 0xff) | ((o >> 8 & 3) << 28)
        if st.get('ip') is not None:
            cfg |= (1 << 31) | (st['ip'] << 32) | ((st['data'] or 0) & 0xffff) << 48
        else: cfg |= ((st['data'] or 0) & 0xffffffff) << 32
        if st['data'] is None: cfg |= 1 << 30
    return cfg

def freeze_str(cfg):
    wd = '' if cfg >> 15 & 1 else '; stall watchdog on (no commit for 2^26 clocks)'
    if cfg >> 24 & 1: return 'freeze now' + wd
    if cfg >> 27 & 1:
        if cfg >> 31 & 1: dd = ' by EIP[15:0] %04x%s' % (cfg >> 32 & 0xffff, '' if cfg >> 30 & 1 else ' with data[15:0] %04x' % (cfg >> 48 & 0xffff))
        else: dd = '' if cfg >> 30 & 1 else ' with data %08x' % (cfg >> 32 & 0xffffffff)
        return 'store watch: a committed store into page offset %03x (dword)%s, match #%d' % (
            ((cfg >> 28 & 3) << 8 | (cfg & 0xff)) << 2, dd, (cfg >> 16 & 0xff) + 1) + wd
    if not cfg >> 8 & 1: return 'default (the first ring-0 exception in protected mode that is not #PF / #NM / #DB)' + wd
    t = ['vector any' if cfg >> 9 & 1 else 'vector %02x' % (cfg & 0xff)]
    if cfg >> 10 & 1: t.append('CPL 0')
    if cfg >> 14 & 1: t.append('hardware interrupts too')
    t.append('any mode' if cfg >> 11 & 1 else 'protected mode outside V86')
    if cfg >> 12 & 1: t.append('%s & %04x %s %04x' % ('CS' if cfg >> 26 & 1 else 'EIP[15:0]' if cfg >> 25 & 1 else 'CR2[31:16]', cfg >> 48 & 0xffff, '!=' if cfg >> 13 & 1 else '==', cfg >> 32 & 0xffff))
    t.append('match #%d' % ((cfg >> 16 & 0xff) + 1))
    return ', '.join(t) + wd

def trail(text):
    """the commit trail dumps: [(wp, cfg, [(flags, eip, value, addr)...])]"""
    out = []
    lines = text.split('\n')
    for i, l in enumerate(lines):
        t = l.split()
        if len(t) != 5 or t[0] != 'R': continue
        try:
            wp, ch, cl, n = int(t[1], 16), int(t[2], 16), int(t[3], 16), int(t[4], 16)
            ent = []
            for l2 in lines[i + 1:i + 1 + n]:
                u = l2.split()
                if len(u) != 5 or u[0] != 'T': break
                e = tuple(int(x, 16) for x in u[1:])
                if any(e): ent.append(e)                  # (entries never written are zero)
            out.append((wp, ch << 32 | cl, ent))
        except ValueError:
            continue
    return out

REGN = ['eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi']

def trail_str(tr):
    wp, cfg, ent = tr
    r = ['commit trail: %d entries (oldest first), freeze rule: %s' % (len(ent), freeze_str(cfg))]
    for f, eip, v, a in ent:
        kind, cpl = f >> 2 & 3, f & 3
        if kind == 1:
            r.append('  %08x  X  exception %02x %-4s err %04x  cr2 %08x  cpl %d' % (eip, a & 0xff, VEC.get(a & 0xff, ''), a >> 16, v, cpl))
            continue
        if kind == 2:
            r.append('  %08x  I  interrupt %02x (taken in HLT)' % (eip, a & 0xff)); continue
        if kind == 3:                                   # (winfix) a restart event (c3_dbg kind 3)
            st, src, lost = v >> 16, v >> 8 & 0xff, v & 1
            if src == 0xA0:
                rf = (f >> 4) << 2 | (f & 3)
                names = ['int/db/hlt', 'E-redirect', 'serializing', 'load-walk', 'store-restart', 'fault',
                         'PT', 'taken', 'e_slow', 'NONJUMP-PT']
                c = [n for i, n in enumerate(names) if rf >> (9 - i) & 1]
                fl = rf >> 4 != 0
                r.append('  --------  R  [%04x] W %s %s  %s  (E micro-op NXT %08x)%s' % (st, 'restart at' if fl else 'PTG',
                         '%08x' % eip, ' '.join(c), a, '  LOST some' if lost else ''))
            else:
                k = ['', 'ret', 'call', '?', 'bad', '?', '?', '?'][src & 7]
                r.append('  --------  R  [%04x] D2 restart (%s) at %08x  (next %08x)%s' % (st, k or 'jr', eip, a, '  LOST some' if lost else ''))
            continue
        cf = f >> 4
        we, idx, spw, st, end = cf >> 7 & 1, cf >> 3 & 15, cf >> 2 & 1, cf >> 1 & 1, cf & 1
        what = []
        if we: what.append('%s=%08x' % (REGN[idx] if idx < 8 else 't%d' % (idx - 8), v))
        elif spw: what.append('esp=%08x' % v)
        if st: what.append('[%08x]<-%s' % (a, '%08x' % v if not we and not spw else 'st'))
        elif not we and not spw: what.append('(addr %08x)' % a)
        r.append('  %08x  %s%s  %s' % (eip, 'E' if end else ' ', ' cpl%d' % cpl, '  '.join(what)))
    return '\n'.join(r)

def report(text):
    rep = []
    posts = re.findall(r'\[([0-9a-f]{2})\]', text)
    rep.append('POST codes: %s' % ' '.join(dict.fromkeys(posts)))
    hb = [l for l in text.split('\n') if l.startswith('@')]
    rep.append('heartbeats: %d; last: %s' % (len(hb), hb[-1] if hb else '-'))
    sn = snapshots(text)
    rep.append('snapshots: %d' % len(sn))
    rep.append('timeline (#, ip, cs, CR0 PE/PG, frozen, transfers, newest exception; core 3: IF, halted, interrupts taken, newest event):')
    for i, s in enumerate(sn):
        head, x = s[0], s[3]
        ex = excs(x)
        c3 = '  IF %d hlt %d irqs %5d  %s' % (x[36] >> 9 & 1, x[40] >> 1 & 1, x[40] >> 16, ev_str(x[24], x[25], x[26])) if is_c3(x) else ''
        rep.append('  %3d  ip %08x cs %04x  PE %d PG %d  frz %d  n %08x  %s%s' %
                   (i, head[0], head[1], x[37] & 1, x[37] >> 31, x[40] & 1, x[39], exc_str(ex[0]) if ex else '-', c3))
    seen = []
    for s in sn:
        for e in reversed(excs(s[3])):
            if e not in seen: seen.append(e)
    rep.append('all exceptions outside V86 seen (oldest first, %d):' % len(seen))
    for e in seen: rep.append('    ' + exc_str(e))
    frozen = [s for s in sn if s[3][40] & 1]
    if frozen: rep.append('--- first frozen snapshot ---\n' + decode(frozen[0]))
    if sn: rep.append('--- last snapshot ---\n' + decode(sn[-1]))
    for tr in trail(text): rep.append('--- ' + trail_str(tr))
    return '\n'.join(rep)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('bit', nargs='?'); ap.add_argument('--seconds', type=int, default=240)
    ap.add_argument('--out', default='board_run'); ap.add_argument('--port', default='/dev/ttyUSB1')
    ap.add_argument('--at', nargs=2, action='append', default=[], metavar=('T', 'TEXT'))
    ap.add_argument('--repeat', nargs=4, action='append', default=[], metavar=('T0', 'T1', 'PERIOD', 'KEY'))
    ap.add_argument('--no-load', action='store_true', help='do not program; record what runs now')
    ap.add_argument('--decode', help='only decode an existing uart.raw')
    ap.add_argument('--after-ping', metavar='HOST', help='--at / --repeat times count from when HOST first answers a ping (Windows up)')
    ap.add_argument('--ping-timeout', type=int, default=600)
    ap.add_argument('--freeze', help='core 3: the run-time freeze rule (see above), sent 1 s after loading')
    a = ap.parse_args()
    if a.decode:
        print(report(open(a.decode, 'rb').read().decode('latin1').replace('\r', ''))); return
    import serial
    os.makedirs(a.out, exist_ok=True)
    raw = os.path.join(a.out, 'uart.raw')
    # programming over JTAG resets the board's FTDI chip, which kills an open UART handle: load
    # first, then open the port (reopening it whenever it fails)
    if not a.no_load:
        if not program(os.path.abspath(a.bit)):
            print('PROGRAMMING FAILED'); sys.exit(1)
    t0 = time.time()
    stop = threading.Event()
    port = {'ser': None}
    def opened():
        while port['ser'] is None and not stop.is_set():
            try: port['ser'] = serial.Serial(a.port, 115200, timeout=0.2)
            except (serial.SerialException, OSError): time.sleep(0.2)
        return port['ser']
    def rd():
        with open(raw, 'wb') as f:
            while not stop.is_set():
                s_ = opened()
                if s_ is None: break
                try: f.write(s_.read(4096)); f.flush()
                except (serial.SerialException, OSError):
                    try: s_.close()
                    except Exception: pass
                    port['ser'] = None; time.sleep(0.2)
    th = threading.Thread(target=rd); th.start()
    class W:                                            # the key sender writes through the current handle
        def write(self, b):
            s_ = opened()
            try: s_.write(b)
            except (serial.SerialException, OSError): port['ser'] = None
    ser = W()
    if a.freeze:
        cfg = freeze_cfg(a.freeze)
        time.sleep(1.0)
        ser.write(bytes([0xC3]) + cfg.to_bytes(8, 'little'))
        print('freeze rule sent: %016x = %s' % (cfg, freeze_str(cfg)), flush=True)
    # the key schedule: (time, key)
    sched = []
    for t, txt in a.at:
        for k in text_keys(txt): sched.append((float(t), k))
    for t0s, t1s, per, key in a.repeat:
        t = float(t0s)
        while t <= float(t1s): sched.append((t, key)); t += float(per)
    sched.sort(key=lambda e: e[0])
    tk = t0                                             # the key schedule's time base
    if a.after_ping:
        while time.time() - t0 < a.ping_timeout:
            if subprocess.run(['ping', '-c', '1', '-W', '1', a.after_ping], stdout=subprocess.DEVNULL).returncode == 0: break
            time.sleep(2)
        tk = time.time()
        msg = 'ping %s answered at %.0f s' % (a.after_ping, tk - t0) if tk - t0 < a.ping_timeout else 'NO PING after %d s' % a.ping_timeout
        print(msg, flush=True); open(os.path.join(a.out, 'ping.txt'), 'w').write(msg + '\n')
    for t, k in sched:
        t += tk - t0
        while time.time() - t0 < t: time.sleep(0.01)
        send_key(ser, k)
    while time.time() - t0 < a.seconds: time.sleep(0.2)
    stop.set(); th.join()
    rep = report(open(raw, 'rb').read().decode('latin1').replace('\r', ''))
    open(os.path.join(a.out, 'report.txt'), 'w').write(rep + '\n')
    print(rep)

if __name__ == '__main__':
    main()
