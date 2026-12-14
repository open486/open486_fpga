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
        # block: mov [m],eax
        mov     dx, 0x80
        mov     al, 3
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        dec     cx
        jnz     1b
        # block: mov eax,[m]
        mov     dx, 0x80
        mov     al, 4
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        dec     cx
        jnz     1b
        # block: fxch
        mov     dx, 0x80
        mov     al, 5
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
        # block: fadd st,st1
        mov     dx, 0x80
        mov     al, 6
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        dec     cx
        jnz     1b
        # block: fmul st,st1
        mov     dx, 0x80
        mov     al, 7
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
        # block: fadd m32
        mov     dx, 0x80
        mov     al, 8
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        fadd    dword ptr [0x2000]
        dec     cx
        jnz     1b
        # block: fld/fstp st0
        mov     dx, 0x80
        mov     al, 9
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        fld     dword ptr [0x2000]
        fstp    st(0)
        dec     cx
        jnz     1b
        # block: fst m32
        mov     dx, 0x80
        mov     al, 10
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        fst     dword ptr [0x2010]
        dec     cx
        jnz     1b
        # block: fst m64
        mov     dx, 0x80
        mov     al, 11
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        fst     qword ptr [0x2010]
        dec     cx
        jnz     1b
        # block: fld/fstp m32
        mov     dx, 0x80
        mov     al, 12
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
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
        dec     cx
        jnz     1b
        # block: fist m32
        mov     dx, 0x80
        mov     al, 13
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        fist    dword ptr [0x2010]
        dec     cx
        jnz     1b
        # block: fcomp+fnstsw
        mov     dx, 0x80
        mov     al, 14
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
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
        dec     cx
        jnz     1b
        # block: fdiv st,st1
        mov     dx, 0x80
        mov     al, 15
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        fdiv    st, st(1)
        dec     cx
        jnz     1b
        # block: mixed
        mov     dx, 0x80
        mov     al, 16
        out     dx, al
        mov     cx, 40
        .p2align 4
1:
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
        fld     dword ptr [0x2000]
        add     eax, ebx
        fmul    st, st(2)
        mov     [0x2020], eax
        fstp    dword ptr [0x2010]
        inc     esi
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
