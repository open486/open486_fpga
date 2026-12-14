# Core 3 (85 MHz timing, fix 4: the FPU's tag bits written from a tag computed on each source): results of each tag
# class (valid, zero, special: denormal, infinity, NaN, unnormal / pseudo-denormal via FLD m80) written by the
# execution unit (FADD / FSUB / FMUL / FDIV / FILD) and by moves (FLD ST(i), FXCH, FST ST(i), FCHS, FABS), each
# followed by FNSTENV (the tag word into AX) and, every few steps, FNSAVE / FRSTOR (the saved tag word into BX).
# Run with the stack rotated (TOP moved by 0..7 first) so the tags of every physical slot are written.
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
        .set    D, 0xF0000
# the tag word after FNSTENV (into AX)
        .macro  TW
        fnstenv [0x5000]
        movzx   eax, word ptr [0x5008]
        .endm
# FNSAVE / FRSTOR: the saved tag word (into BX)
        .macro  TS
        fnsave  [0x5100]
        movzx   ebx, word ptr [0x5108]
        frstor  [0x5100]
        movzx   eax, word ptr [0x5108]
        .endm
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        xor     ecx, ecx
round:  fninit
        mov     edx, ecx                        # rotate the stack: TOP moved by (round mod 8), the registers empty
        and     edx, 7
1:      test    edx, edx
        jz      2f
        fdecstp
        dec     edx
        jmp     1b
2:      TW
        # execution-unit results of each class
        fld     dword ptr [one + D]
        fadd    dword ptr [half + D]            # valid
        TW
        fld     st(0)                           # move: valid
        fsub    st, st(1)                       # zero (result)
        TW
        fld     tbyte ptr [tiny + D]            # denormal (load)
        TW
        fmul    dword ptr [half + D]            # denormal (result, UE masked)
        TW
        fld1
        fdiv    dword ptr [zero + D]            # infinity (ZE masked)
        TW
        TS
        fldz
        fdiv    st, st(0)                       # NaN (IE masked)
        TW
        fild    qword ptr [i64 + D]             # valid (FILD)
        TW
        fild    qword ptr [i0 + D]              # zero (FILD)
        TW
        TS
        # moves of each class
        fld     st(3)                           # move: infinity
        TW
        fxch    st(2)
        TW
        fst     st(5)                           # move into an older slot
        TW
        fchs
        TW
        fstp    st(0)
        fstp    st(0)
        fld     st(3)                           # move (seven registers)
        fabs
        TW
        fxch    st(1)
        TW
        TS
        ffree   st(6)
        ffree   st(5)
        fld     tbyte ptr [unn + D]             # unnormal (FLD m80: special)
        TW
        fld     tbyte ptr [pden + D]            # pseudo-denormal
        TW
        fstp    st(2)                           # move over another
        TW
        fld     tbyte ptr [qnan + D]
        TW
        fld     tbyte ptr [inf + D]
        TW
        TS
        fcompp
        TW
        fstp    st(0)
        TW
        fincstp
        TW
        fdecstp
        TW
        TS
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
        .p2align 3
one:    .float  1.0
half:   .float  0.5
zero:   .float  0.0
i64:    .quad   0x123456789A
i0:     .quad   0
tiny:   .quad   0x4000000000000001              # exponent 0: denormal
        .word   0x0000
        .p2align 3
unn:    .quad   0x3000000000000000              # exponent 3FFF, bit 63 clear: unnormal
        .word   0x3FFF
        .p2align 3
pden:   .quad   0x8000000000000005              # exponent 0, bit 63 set: pseudo-denormal
        .word   0x0000
        .p2align 3
qnan:   .quad   0xC000000000001234
        .word   0xFFFF
        .p2align 3
inf:    .quad   0x8000000000000000
        .word   0x7FFF
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
