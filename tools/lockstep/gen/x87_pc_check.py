#!/usr/bin/env python3
"""x87_pc_check.py TEST.S TEST.rtl.txt TEST.ref.txt: checks the results of an x87_pc.py test (FADD FSUB FMUL FDIV
FSQRT at a precision / rounding control, stored as a double and by FISTP) against exact rational arithmetic, for the
RTL and for QEMU. Prints every RTL result that is wrong; a test's .accept list (QEMU's errors) is only valid when the
RTL has none."""
import re, struct, math, subprocess, sys, tempfile, os
from fractions import Fraction as F
srcf, rtlf, reff = sys.argv[1:4]
src = open(srcf).read().split('\n')
obj = os.path.join(tempfile.mkdtemp(), 'p.o')
subprocess.check_call(['as', '--32', '-o', obj, srcf])
data={m.group(1):F(float(m.group(2))) for m in (re.match(r'(d\d+):\s+\.double\s+(\S+)',l) for l in src) if m}
# addresses after each "mov ebx, [0x5020]"
dis=subprocess.check_output(['objdump','-d','-M','intel',obj]).decode().split('\n')
ends=[]
for i,l in enumerate(dis):
    if re.search(r'mov +ebx,DWORD PTR ds:0x5020',l):
        nxt=next(x for x in dis[i+1:] if re.match(r'\s+[0-9a-f]+:',x))
        ends.append(int(nxt.split(':')[0],16)+0xF0000)
def rnd(x,bits,rc):
    if x==0: return x
    s=-1 if x<0 else 1; a=abs(x)
    e=a.numerator.bit_length()-a.denominator.bit_length()
    while F(2)**e>a: e-=1
    while F(2)**(e+1)<=a: e+=1
    q=a/F(2)**(e-bits+1); n=q.numerator//q.denominator; r=q-n
    if rc==0: up = r>F(1,2) or (r==F(1,2) and n%2)
    elif rc==1: up = (s<0 and r>0)      # down
    elif rc==2: up = (s>0 and r>0)      # up
    else: up=False
    n+=up
    return s*n*F(2)**(e-bits+1)
def rint(x,rc):
    fl=math.floor(x); r=x-fl
    if rc==0: v=fl+1 if (r>F(1,2) or (r==F(1,2) and fl%2)) else fl
    elif rc==1: v=fl
    elif rc==2: v=fl+(r>0)
    else: v=math.trunc(x)
    return v & 0xffffffff if -2**31<=v<2**31 else 0x80000000
def sqrtr(x,bits,rc):
    # exact enough: scale to integer and isqrt with many extra bits, then round (sticky via remainder)
    k=200; v=x*F(2)**(2*k); n=v.numerator//v.denominator; r=math.isqrt(n)
    exact = (r*r==n and v.denominator==1)
    y=F(r,1)/F(2)**k
    if not exact: y+=F(1,2**(k+1))   # sticky: strictly between
    return rnd(y,bits,rc)
st=[]; cw=0x37f; pend=None; exp=[]
for l in src:
    t=l.split('#')[0].strip()
    m=re.match(r'mov\s+word ptr \[0x5000\], (0x[0-9A-Fa-f]+)',t)
    if m: pend=int(m.group(1),16); continue
    if t.startswith('fldcw'): cw=pend; continue
    if t=='fninit': st=[]; cw=0x37f; continue
    m=re.match(r'fld\s+qword ptr \[B \+ (d\d+)\]',t)
    if m: st.append(data[m.group(1)]); continue
    pc={0:24,2:53,3:64}[(cw>>8)&3]; rc=(cw>>10)&3
    m=re.match(r'f(add|sub|mul|div)p st\(1\), st',t)
    if m:
        b=st.pop(); a=st.pop(); o=m.group(1)
        v={'add':a+b,'sub':a-b,'mul':a*b,'div':a/b}[o]; st.append(rnd(v,pc,rc)); continue
    if t=='fabs': st[-1]=abs(st[-1]); continue
    if t=='fsqrt': st[-1]=sqrtr(st[-1],pc,rc); continue
    if t.startswith('fst ') and '0x5010' in t:
        v=rnd(st[-1],53,rc); d=struct.unpack('<II',struct.pack('<d',float(v))); continue_d=d
        dd=d; continue
    if t.startswith('fistp'):
        exp.append((dd[0],dd[1],rint(st.pop(),rc))); continue
    if re.match(r'f\w+',t) and not t.startswith('fst'): print('unhandled',t)
def trace(p):
    rec={}
    for ln in open(p):
        v=ln.split()
        if len(v)!=16: continue
        e=int(v[0],16)
        if e in set(ends): rec.setdefault(e,[]).append((int(v[3],16),int(v[5],16),int(v[6],16)))
    return [rec[e][0] for e in ends]
rtl,ref=trace(rtlf),trace(reff)
print(len(exp),'results', len(ends),'checkpoints')
br=bq=0
for i,(e,a,b) in enumerate(zip(exp,rtl,ref)):
    if a!=e: br+=1; print('RTL WRONG',i,[hex(x) for x in e],[hex(x) for x in a])
    if b!=e: bq+=1
print('RTL wrong:', br, ' QEMU wrong:', bq); sys.exit(1 if br else 0)
