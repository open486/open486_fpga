# Core 3 (85 MHz timing, fix 3: fpu3n_ctl's register hazard / stack check from per-stack-position bits): for each
# i = 0..7 a long operation writing ST(i) (FDIV ST(i), ST; FSQRT for ST(0)) immediately followed by an instruction
# reading or writing ST(i) (FADD ST, ST(i); FXCH ST(i); FST ST(i); FCOM ST(i); FMUL ST(i), ST), with TOP rotated
# (0..7: every physical slot behind every ST(i)); then the microcode forms whose register comes from the word
# (u_rik: FPREM, FXTRACT, FSCALE) right behind slow operations. The status word (C1 masked: QEMU differs) and ST(0)
# are read back into the integer registers after each step. (Empty-register #IS cases are not here: QEMU does not
# check the tags of arithmetic operands, so a lockstep compare cannot judge them; tb_c3fpu's random programs and the
# shadow compare cover them.)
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
# the status word (C1 masked) into AX, ST(0) into EDX:EBX
        .macro  RB
        fnstsw  [0x5008]
        and     word ptr [0x5008], 0xFDFF
        movzx   eax, word ptr [0x5008]
        fst     qword ptr [0x5000]
        mov     ebx, [0x5000]
        mov     edx, [0x5004]
        .endm
        .macro  STI i
        fdiv    st(\i), st
        fadd    st, st(\i)
        RB
        fdiv    st(\i), st
        fxch    st(\i)
        RB
        fxch    st(\i)
        fdiv    st(\i), st
        fst     st(\i)
        RB
        fdiv    st(\i), st
        fcom    st(\i)
        RB
        fdiv    st(\i), st
        fmul    st(\i), st
        fxch    st(\i)
        RB
        fxch    st(\i)
        fabs
        fsqrt
        fadd    st(\i), st
        fsub    st, st(\i)
        RB
        .endm
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        xor     ecx, ecx
round:  fninit
        mov     edi, ecx                        # TOP moved by the round number (the registers stay empty)
1:      test    edi, edi
        jz      2f
        fdecstp
        dec     edi
        jmp     1b
2:      fld1
        fldpi
        fldl2t
        fldl2e
        fldlg2
        fldln2
        fld     dword ptr [v3 + 0xF0000]
        fld     dword ptr [v7 + 0xF0000]
        STI     1
        STI     2
        STI     3
        STI     4
        STI     5
        STI     6
        STI     7
        STI     0
        # microcode forms that take their register from the word, behind slow operations
        fninit
        mov     edi, ecx
3:      test    edi, edi
        jz      4f
        fdecstp
        dec     edi
        jmp     3b
4:      fld     dword ptr [v7 + 0xF0000]
        fld     dword ptr [v100 + 0xF0000]
        fdiv    st, st(1)
        fprem
        RB
        fsqrt
        fprem
        RB
        fdiv    st(1), st
        fxtract
        RB
        fadd    st, st(1)
        fdiv    st, st(2)
        fscale
        RB
        fsqrt
        fxtract
        fmul    st, st(1)
        RB
        fdiv    st(3), st
        fscale
        fcom    st(3)
        RB
        inc     ecx
        cmp     ecx, 8
        jne     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 2
v3:     .float  3.0
v7:     .float  7.25
v100:   .float  100.5
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
