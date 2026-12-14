#!/usr/bin/env python3
"""Lockstep checker, reference side: run a 64 KB ROM image as the BIOS of QEMU (-cpu 486,
ISA PC, no devices used), single-step it through QEMU's gdb stub and write the state after
every instruction in the format of the RTL's +rtrace (sim/pc_soc/tb_pc_soc.v):
    EIP CS EFLAGS EAX ECX EDX EBX ESP EBP ESI EDI DS ES SS FS GS   (hex)

  qemu_trace.py ROM.bin OUT.txt [--max N] [--stop-eip HEX]

The gdb stub masks interrupts and timers while single-stepping (QEMU's default
NOIRQ|NOTIMER step flags), so a run is deterministic."""
import argparse, os, socket, struct, subprocess, sys, time

def checksum(s):
    return '%02x' % (sum(s.encode()) & 0xff)

class Gdb:
    def __init__(self, port):
        for _ in range(100):
            try:
                self.s = socket.create_connection(('127.0.0.1', port))
                self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)   # one tiny packet per step
                self.s.settimeout(20)    # QEMU not answering: fail with the step count instead of hanging
                break
            except OSError:
                time.sleep(0.05)
        else:
            raise SystemExit('cannot connect to the QEMU gdb stub')
        self.buf = b''
    def _read_packet(self):
        while True:
            i = self.buf.find(b'$')
            if i >= 0:
                j = self.buf.find(b'#', i)
                if j >= 0 and len(self.buf) >= j + 3:
                    pkt = self.buf[i + 1:j].decode()
                    self.buf = self.buf[j + 3:]
                    self.s.sendall(b'+')
                    return pkt
            try:
                d = self.s.recv(65536)
            except socket.timeout:
                raise SystemExit('QEMU stopped answering the gdb stub (no reply for 20 s)')
            if not d: raise SystemExit('gdb stub closed the connection')
            self.buf += d
    def cmd(self, c, want=None):
        """send a packet and return the reply; with want (a predicate), skip any other packet
        (a stray stop reply or notification otherwise shifts every later reply by one)"""
        self.s.sendall(('$%s#%s' % (c, checksum(c))).encode())
        while True:
            pkt = self._read_packet()
            if want is None or want(pkt): return pkt

# QEMU i386 'g' packet: eax ecx edx ebx esp ebp esi edi eip eflags cs ss ds es fs gs, 32-bit LE each
NAMES = ['eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi', 'eip', 'eflags', 'cs', 'ss', 'ds', 'es', 'fs', 'gs']

def regs(g):
    r = g.cmd('g', want=lambda p: len(p) >= 128 and all(ch in '0123456789abcdefxX' for ch in p[:128]))
    v = [struct.unpack('<I', bytes.fromhex(r[8 * k:8 * k + 8]))[0] for k in range(16)]
    return dict(zip(NAMES, v))

def line(r):
    # rtrace order; the selectors are 16 bits wide
    return '%08x %04x %08x %08x %08x %08x %08x %08x %08x %08x %08x %04x %04x %04x %04x %04x\n' % (
        r['eip'], r['cs'] & 0xffff, r['eflags'], r['eax'], r['ecx'], r['edx'], r['ebx'], r['esp'],
        r['ebp'], r['esi'], r['edi'], r['ds'] & 0xffff, r['es'] & 0xffff, r['ss'] & 0xffff,
        r['fs'] & 0xffff, r['gs'] & 0xffff)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('rom'); ap.add_argument('out')
    ap.add_argument('--max', type=int, default=200000)
    ap.add_argument('--stop-eip', type=lambda x: int(x, 16), default=None,
                    help='stop after reaching this EIP (e.g. the final hlt)')
    ap.add_argument('--port', type=int, default=0, help='gdb stub port (default: a free one)')
    # (CPU586) the reference CPU: 486 (default), or LOCKSTEP_CPU / --cpu - lsrun.sh sets the Pentium personality's
    # (486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de: CPUID 052Ch / EDX 0131h) for a CPU586 model
    ap.add_argument('--cpu', default=os.environ.get('LOCKSTEP_CPU') or '486', help='QEMU -cpu (default 486 or $LOCKSTEP_CPU)')
    a = ap.parse_args()
    if a.port == 0:
        with socket.socket() as t:
            t.bind(('127.0.0.1', 0)); a.port = t.getsockname()[1]
    q = subprocess.Popen(['qemu-system-i386', '-M', 'isapc', '-cpu', a.cpu,   # 486: EDX after reset 0480h (486DX4), as our cores (docs/CPU_DIFFERENCES.md R2; was model=5,stepping=11 = 045Bh)
                           '-m', '16',
                          '-bios', a.rom, '-display', 'none', '-serial', 'none', '-monitor', 'none',
                          '-gdb', 'tcp:127.0.0.1:%d' % a.port, '-S'],
                         stdout=subprocess.DEVNULL, stderr=open(a.out + '.qemu.log', 'w'))   # (an unread pipe filled up and blocked QEMU)
    try:
        g = Gdb(a.port)
        g.cmd('?')
        n = 0
        with open(a.out, 'w') as f:
            r = regs(g)
            while n < a.max:
                # never step a HLT: with interrupts masked for single-stepping it would not return
                lin = r['eip'] + (r['cs'] << 4 if r['cs'] == 0xf000 else 0)
                if g.cmd('m%x,1' % lin, want=lambda p: len(p) == 2 or p.startswith('E')) == 'f4': break
                g.cmd('s', want=lambda p: p[:1] in ('T', 'S'))
                r = regs(g)
                f.write(line(r)); n += 1
                f.flush()      # (the trace is complete even if the run is killed)
                if a.stop_eip is not None and r['eip'] == a.stop_eip: break
        print('%d instructions' % n)
    finally:
        q.kill(); q.wait()

if __name__ == '__main__':
    main()
