        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     ebx, 7
        mov     cl, 3
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebx, 7
        mov     cl, 3
        # block: empty loop
        mov     al, 1
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fadd st,st(1)
        mov     al, 2
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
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
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fmul st,st(1)
        mov     al, 3
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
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
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fdiv st,st(1)
        mov     al, 4
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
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
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fsqrt
        mov     al, 5
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        fsqrt
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fxch st(1)
        mov     al, 6
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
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
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fld st / fstp st
        mov     al, 7
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        fld     st(0)
        fstp    st(0)
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fld m32 / fstp m32
        mov     al, 8
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     dword ptr [0x2000], 0x3F800000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        fld     dword ptr [0x2000]
        fstp    dword ptr [0x2004]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fmul m32
        mov     al, 9
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     dword ptr [0x2000], 0x3F800000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        fmul    dword ptr [0x2000]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fild m32 / fistp m32
        mov     al, 10
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     dword ptr [0x2008], 1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        fild    dword ptr [0x2008]
        fistp   dword ptr [0x200C]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: fsin
        mov     al, 11
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        fninit
        fld1
        fld1
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        fsin
        dec     ecx
        jnz     1b
        pop     ecx
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
