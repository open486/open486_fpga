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
        mov     di, 0x2000
        mov     cx, 0x0C00
        mov     eax, 0x3FC00000
8:      mov     dword ptr [di], eax
        add     di, 4
        loop    8b
        mov     dword ptr [0x7004], 0x3F800001
        fninit
        fld     dword ptr [0x7004]
        fld     dword ptr [0x7004]
        fldpi
        fldpi
        xor     bx, bx
        xor     si, si
        # block: empty loop
        mov     dx, 0x80
        mov     al, 1
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        dec     cx
        jnz     1b
        # block: add reg
        mov     dx, 0x80
        mov     al, 2
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        dec     cx
        jnz     1b
        # block: fld m32/fstp st0
        mov     dx, 0x80
        mov     al, 3
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        fld     dword ptr [bx+0x2000]
        fstp    st(0)
        dec     cx
        jnz     1b
        # block: fld st1/fstp st0
        mov     dx, 0x80
        mov     al, 4
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        fld     st(1)
        fstp    st(0)
        dec     cx
        jnz     1b
        # block: fmul m32
        mov     dx, 0x80
        mov     al, 5
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        fmul    dword ptr [si+0x3000]
        dec     cx
        jnz     1b
        # block: fmul st,st1
        mov     dx, 0x80
        mov     al, 6
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        dec     cx
        jnz     1b
        # block: fadd st1,st
        mov     dx, 0x80
        mov     al, 7
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        fadd    st(1), st
        dec     cx
        jnz     1b
        # block: fxch
        mov     dx, 0x80
        mov     al, 8
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        dec     cx
        jnz     1b
        # block: fld+fmul+faddp
        mov     dx, 0x80
        mov     al, 9
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x3000]
        faddp   st(1), st
        dec     cx
        jnz     1b
        # block: fst m32
        mov     dx, 0x80
        mov     al, 10
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        fst     dword ptr [0x2F00]
        dec     cx
        jnz     1b
        # block: mp3 synthesis
        mov     dx, 0x80
        mov     al, 11
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        add     bx, 0x20
        faddp   st(2), st
        and     bx, 0x1FC
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        add     bx, 0x20
        faddp   st(3), st
        and     bx, 0x1FC
        faddp   st(5), st
        faddp   st(2), st
        dec     cx
        jnz     1b
        # block: mp3, x87 only
        mov     dx, 0x80
        mov     al, 12
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3000]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3000]
        fxch    st(1)
        faddp   st(2), st
        faddp   st(2), st
        fld     dword ptr [bx+0x2000]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2800]
        fmul    dword ptr [si+0x300C]
        fld     dword ptr [bx+0x2040]
        fmul    dword ptr [si+0x3008]
        fld     dword ptr [bx+0x2840]
        fmul    dword ptr [si+0x3008]
        fxch    st(3)
        faddp   st(6), st
        faddp   st(3), st
        faddp   st(5), st
        faddp   st(2), st
        dec     cx
        jnz     1b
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
