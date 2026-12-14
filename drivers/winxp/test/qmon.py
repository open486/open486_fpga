#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# QEMU monitor driver: mon.py SOCK cmd...   cmds: "shot NAME" (png), "sleep S", "type TEXT" (\n = Enter),
# "key K" (sendkey K, e.g. meta_l-r), anything else = a monitor command (info output printed)
import socket, sys, time, os, subprocess
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.settimeout(1.0)
def rd():
    out = b''
    try:
        while True:
            d = s.recv(65536)
            if not d: break
            out += d
    except socket.timeout: pass
    return out.decode(errors='replace')
rd()
M = {' ':'spc','.':'dot','\\':'backslash','/':'slash',':':'shift-semicolon',';':'semicolon','-':'minus',
     '_':'shift-minus','\n':'ret',',':'comma','=':'equal','>':'shift-dot','<':'shift-comma','&':'shift-7',
     '"':'shift-apostrophe',"'":'apostrophe','|':'shift-backslash','*':'shift-8','{':'shift-bracket_left',
     '}':'shift-bracket_right','[':'bracket_left',']':'bracket_right','%':'shift-5','!':'shift-1','(':'shift-9',')':'shift-0'}
for c in sys.argv[2:]:
    if c.startswith('shot '):
        n = c[5:]
        s.sendall(('screendump %s.ppm\n' % n).encode()); time.sleep(1.0); rd()
        subprocess.run(['python3', '-I', '-c', 'import sys;from PIL import Image;Image.open(sys.argv[1]).save(sys.argv[2])', n + '.ppm', n + '.png'])
        os.remove(n + '.ppm')
    elif c.startswith('sleep '):
        time.sleep(float(c[6:]))
    elif c.startswith('key '):
        s.sendall(('sendkey %s\n' % c[4:]).encode()); time.sleep(0.3); rd()
    elif c.startswith('type '):
        for ch in c[5:].replace('\\n', '\n'):
            k = M.get(ch)
            if k is None:
                k = ('shift-' + ch.lower()) if ch.isupper() else ch
            s.sendall(('sendkey %s\n' % k).encode()); time.sleep(0.06)
        rd()
    else:
        s.sendall((c + '\n').encode()); time.sleep(0.4); r = rd()
        if c.startswith('info'): print(r)
