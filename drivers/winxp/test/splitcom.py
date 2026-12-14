#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# split a COM1 capture of ===BEGIN f=== ... ===END f=== blocks into DIR/f (UTF-16 .reg files -> UTF-8)
import sys, re, os
data = open(sys.argv[1], 'rb').read(); out = sys.argv[2]; os.makedirs(out, exist_ok=True)
for m in re.finditer(rb'===BEGIN (\S+)=== \r?\n(.*?)===END \1===', data, re.S):
    name, body = m.group(1).decode(), m.group(2)
    if body[:2] == b'\xff\xfe': body = body[2:].decode('utf-16-le', 'replace').encode()
    open(os.path.join(out, name), 'wb').write(body.replace(b'\r\n', b'\n'))
    print(name, len(body))
