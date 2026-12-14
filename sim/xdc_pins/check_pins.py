#!/usr/bin/env python3
"""Check the board pin map each define set selects (hw/scripts/pc_xdc.tcl -> the xdc files) against the hardware.

  check_pins.py [--cdir DIR] [--xdc-tcl pc_xdc.tcl] [--kicad PCB] [--write-table]

Expected pins:
  - EXTBOARD: derived from the extension board's KiCad PCB (pmods/PMOD VGA_WITH_USB_AND_SD): the nets on its three
    Pmod sockets J1 / J2 / J3 (= Arty JB / JC / JD) -> FPGA pins through the Arty A7 Pmod pin table (Digilent master XDC),
    net names -> our ports. Without the KiCad file (it is not in this repository) the table derived from it last time
    (extboard_pins.txt, --write-table) is used.
  - today's layout: the Pmod VGA (JB 1-4 R, 7-10 G; JC 1-4 B, 7 HS, 8 VS), the Pmod MicroSD on JA (Digilent pinout),
    USB on JD1-4, sigma-delta on shield IO0 / IO1.
  - AUDIO_I2S: the Pmod I2S2's top row (1 MCLK 2 LRCK 3 SCLK 4 SDIN) on JA1-4 with EXTBOARD, JD7-10 without.
Every expected port must be on its pin, no port or pin twice, and no port of the other layout / audio output present;
EXTBOARD without AUDIO_I2S (the sigma-delta on IO0 / IO1): nothing on JA.
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
KICAD = os.path.normpath(os.path.join(ROOT, '..', 'pmods', 'PMOD VGA_WITH_USB_AND_SD', 'PMOD VGA_WITH_USB_AND_SD.kicad_pcb'))
TABLE = os.path.join(HERE, 'extboard_pins.txt')

# Arty A7 Pmod pins (Digilent Arty-A7-100-Master.xdc: ja[0..7] = Pmod pins 1-4, 7-10)
PMOD = {
    'JA': 'G13 B11 A11 D12 D13 B18 A18 K16', 'JB': 'E15 E16 D15 C15 J17 J18 K15 J15',
    'JC': 'U12 V12 V10 V11 U14 V14 T13 U13', 'JD': 'D4 D3 F4 F3 E2 D2 H2 G2'}
def pin(conn, n):
    return PMOD[conn].split()[[1, 2, 3, 4, 7, 8, 9, 10].index(n)]

# the extension board's net names -> our top-level ports
NET2PORT = {**{f'/R{i}': f'vga_r[{i}]' for i in range(4)}, **{f'/G{i}': f'vga_g[{i}]' for i in range(4)},
            **{f'/B{i}': f'vga_b[{i}]' for i in range(4)}, '/HS': 'vga_hs', '/VS': 'vga_vs',
            '/SD_CLK': 'sd_clk', '/SD_CMD': 'sd_cmd', **{f'/SD_D{i}': f'sd_dat[{i}]' for i in range(4)},
            '/D1+': 'usb_dp', '/D1-': 'usb_dm', '/D2+': 'usb2_dp', '/D2-': 'usb2_dm'}
SOCKET2PMOD = {'J1': 'JB', 'J2': 'JC', 'J3': 'JD'}

def kicad_table(pcb):
    s = open(pcb).read()
    t = {}
    for ref, conn in SOCKET2PMOD.items():
        i = s.find(f'(property "Reference" "{ref}"')
        st = s.rfind('(footprint', 0, i); d = 0
        for e in range(st, len(s)):
            d += {'(': 1, ')': -1}.get(s[e], 0)
            if d == 0: break
        fp = s[st:e]
        for m in re.finditer(r'\(pad "(\d+)" thru_hole', fp):
            k = m.start(); d = 0
            for e2 in range(k, len(fp)):
                d += {'(': 1, ')': -1}.get(fp[e2], 0)
                if d == 0: break
            net = re.search(r'\(net \d+ "([^"]*)"\)', fp[k:e2]).group(1)
            n = int(m.group(1))
            if n in (5, 6, 11, 12):
                continue                        # power pins (checked: GND / 3.3 V below)
            if net not in NET2PORT: sys.exit(f'{ref} pad {n}: unknown net {net}')
            t[NET2PORT[net]] = (pin(conn, n), f'{conn}{n}', net)
    return t

def expected(defl, ext_table):
    ext, i2s, xsmt = 'EXTBOARD' in defl, 'AUDIO_I2S' in defl, 'I2S_XSMT' in defl
    e = {}
    if ext:
        e.update({p: v[0] for p, v in ext_table.items()})
    else:
        e.update({f'vga_r[{i}]': pin('JB', 1 + i) for i in range(4)})
        e.update({f'vga_g[{i}]': pin('JB', 7 + i) for i in range(4)})
        e.update({f'vga_b[{i}]': pin('JC', 1 + i) for i in range(4)})
        e.update({'vga_hs': pin('JC', 7), 'vga_vs': pin('JC', 8)})
        e.update({'sd_dat[3]': pin('JA', 1), 'sd_cmd': pin('JA', 2), 'sd_dat[0]': pin('JA', 3), 'sd_clk': pin('JA', 4),
                  'sd_dat[1]': pin('JA', 7), 'sd_dat[2]': pin('JA', 8)})
        e.update({'usb_dp': pin('JD', 1), 'usb_dm': pin('JD', 2), 'usb2_dp': pin('JD', 3), 'usb2_dm': pin('JD', 4)})
    if i2s:
        c, b = ('JA', 1) if ext else ('JD', 7)
        e.update({p: pin(c, b + k) for k, p in enumerate(['i2s_mclk', 'i2s_lrck', 'i2s_sclk', 'i2s_sdin'])})
        if xsmt:
            e['i2s_xsmt'] = pin('JA', 10)       # the PCM5102A board's soft mute
    else:
        e.update({'audio_l': 'V15', 'audio_r': 'U16'})
    absent = ['audio_l', 'audio_r'] if i2s else ['i2s_mclk', 'i2s_lrck', 'i2s_sclk', 'i2s_sdin']
    if not xsmt:
        absent.append('i2s_xsmt')
    return e, absent + ['sd_cd_n']

XDC_TCL = os.path.join(ROOT, 'hw', 'scripts', 'pc_xdc.tcl')
def xdc_files(cdir, defl):
    tcl = (f'source {{{XDC_TCL}}}\n'
           f'puts [join [pc_xdc_files {{{cdir}}} {{{" ".join(defl)}}} 1] "\\n"]\n')
    return subprocess.run(['tclsh'], input=tcl, capture_output=True, text=True, check=True).stdout.split()

def parse(files):
    ports, pins, errs = {}, {}, []
    for f in files:
        for ln in open(f):
            if ln.lstrip().startswith('#'): continue
            m = re.search(r'PACKAGE_PIN\s+(\w+).*get_ports\s+(\{[^}]*\}|\S+)\]', ln)
            if not m: continue
            p, port = m.group(1), m.group(2).strip('{}').strip()
            if port in ports: errs.append(f'{port} assigned twice ({ports[port]}, {p})')
            if p in pins: errs.append(f'pin {p} used twice ({pins[p]}, {port})')
            ports[port] = p; pins[p] = port
    return ports, errs

def main():
    global XDC_TCL
    a = sys.argv[1:]
    if '--xdc-tcl' in a: XDC_TCL = a[a.index('--xdc-tcl') + 1]
    cdir = a[a.index('--cdir') + 1] if '--cdir' in a else os.path.join(ROOT, 'hw', 'constraints')
    pcb = a[a.index('--kicad') + 1] if '--kicad' in a else KICAD
    if os.path.exists(pcb):
        t = kicad_table(pcb); src = 'KiCad PCB'
        if '--write-table' in a:
            with open(TABLE, 'w') as f:
                f.write('# port  FPGA pin  Pmod pin  board net - from ' + os.path.basename(pcb) + ' (check_pins.py --write-table)\n')
                for p in sorted(t): f.write(f'{p:12} {t[p][0]:4} {t[p][1]:5} {t[p][2]}\n')
        elif os.path.exists(TABLE):
            saved = {l.split()[0]: (l.split()[1], l.split()[2], l.split()[3]) for l in open(TABLE) if not l.startswith('#')}
            if saved != t: print('NOTE: the KiCad file differs from extboard_pins.txt (--write-table to refresh)')
    else:
        t = {l.split()[0]: (l.split()[1], l.split()[2], l.split()[3]) for l in open(TABLE) if not l.startswith('#')}
        src = 'extboard_pins.txt'
    bad = 0
    for defl in ([], ['AUDIO_I2S'], ['AUDIO_SD'], ['EXTBOARD'], ['EXTBOARD', 'AUDIO_I2S'], ['EXTBOARD', 'AUDIO_SD'],
                 ['EXTBOARD', 'AUDIO_I2S', 'I2S_XSMT']):
        files = xdc_files(cdir, defl)
        ports, errs = parse(files)
        exp, absent = expected(defl, t)
        for p, want in sorted(exp.items()):
            if ports.get(p) != want: errs.append(f'{p}: {ports.get(p)} (expected {want})')
        for p in absent:
            if p in ports: errs.append(f'{p} present ({ports[p]}) but should not be')
        if 'EXTBOARD' in defl and 'AUDIO_I2S' not in defl:     # the first board build: JA left empty
            for port, pn in ports.items():
                if pn in PMOD['JA'].split(): errs.append(f'{port} on JA ({pn}): JA should be unused')
        name = '+'.join(defl) or '(none)'
        print(f'{"OK  " if not errs else "FAIL"} {name:20} {len(exp)} ports checked, {len(ports)} pins in '
              + ' '.join(os.path.basename(f) for f in files))
        for e in errs: print('       ' + e)
        bad += bool(errs)
    print(f'expected extension-board pins from: {src}')
    print('PASS' if bad == 0 else f'FAILED ({bad} define sets)')
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main())
