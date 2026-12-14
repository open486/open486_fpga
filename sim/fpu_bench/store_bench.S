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
        # block: add reg
        mov     dx, 0x80
        mov     al, 1
        out     dx, al
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        # block: mov [m],eax
        mov     dx, 0x80
        mov     al, 2
        out     dx, al
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        # block: mov eax,[m]
        mov     dx, 0x80
        mov     al, 3
        out     dx, al
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        # block: mov [m],eax x4
        mov     dx, 0x80
        mov     al, 4
        out     dx, al
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2014], eax
        mov     dword ptr [0x2018], eax
        mov     dword ptr [0x201C], eax
        # block: fst m32
        mov     dx, 0x80
        mov     al, 5
        out     dx, al
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        # block: fst m64
        mov     dx, 0x80
        mov     al, 6
        out     dx, al
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        # block: fst st(1)
        mov     dx, 0x80
        mov     al, 7
        out     dx, al
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        fst     st(1)
        # block: fist m32
        mov     dx, 0x80
        mov     al, 8
        out     dx, al
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        # block: fld m32
        mov     dx, 0x80
        mov     al, 9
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
