# x87 throughput benchmark (64 KB ROM): unrolled blocks, timed by sim/fpu_bench/mon.v
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     eax, cr0
        and     eax, ~0x0C
        or      eax, 0x22
        mov     cr0, eax
        mov     dword ptr [0x2000], 0x3F800000       # 1.0f
        mov     dword ptr [0x2004], 0x3F800001
        mov     dword ptr [0x2008], 0
        mov     dword ptr [0x200C], 0x3FF00000       # 1.0 as double (high)
        fninit
        fld1
        fld1
        fld1
        # block: fld m32 (400 x87)
        mov     dx, 0x80
        mov     al, 1
        out     dx, al
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        # block: fld/fstp m32 (400 x87)
        mov     dx, 0x80
        mov     al, 2
        out     dx, al
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2010]
        # block: fld/fstp m64 (400 x87)
        mov     dx, 0x80
        mov     al, 3
        out     dx, al
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        fld     qword ptr [0x2000]
        fstp    qword ptr [0x2010]
        # block: fadd st,st1 (400 x87)
        mov     dx, 0x80
        mov     al, 4
        out     dx, al
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        # block: fmul st,st1 (400 x87)
        mov     dx, 0x80
        mov     al, 5
        out     dx, al
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        # block: fadd m32 (400 x87)
        mov     dx, 0x80
        mov     al, 6
        out     dx, al
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        # block: fmul m32 (400 x87)
        mov     dx, 0x80
        mov     al, 7
        out     dx, al
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        fmul    dword ptr [0x2004]
        # block: fxch (400 x87)
        mov     dx, 0x80
        mov     al, 8
        out     dx, al
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        # block: fdiv st,st1 (400 x87)
        mov     dx, 0x80
        mov     al, 9
        out     dx, al
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        # block: fsqrt (400 x87)
        mov     dx, 0x80
        mov     al, 10
        out     dx, al
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        # block: fcomp+fnstsw (402 x87)
        mov     dx, 0x80
        mov     al, 11
        out     dx, al
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        fld     st(0)
        fcomp   st(2)
        fnstsw  ax
        # block: fistp m32 (400 x87)
        mov     dx, 0x80
        mov     al, 12
        out     dx, al
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        fld     st(0)
        fistp   dword ptr [0x2010]
        # block: fsin (400 x87)
        mov     dx, 0x80
        mov     al, 13
        out     dx, al
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        # block: mixed int (402 x87)
        mov     dx, 0x80
        mov     al, 14
        out     dx, al
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     ecx
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
