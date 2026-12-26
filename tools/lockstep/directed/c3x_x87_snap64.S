# run.sh c3x_x87_snap64.S pm32
# The FPU's snapshot (c3_fpx: instructions started mod 64, status, masks) was sent only when it differed from the last one.
# Exactly 64 (or 128 ...) x87 instructions run without a quiet FPU cycle, with the same status word at the end, gave the
# same snapshot: none was sent, and FNSTSW AX / FWAIT waited for good (ck_NOLNA on the board, 23 Dec 2026: an OpenGL
# screensaver, FNSTSW AX at 0137:7D284E76, lag 64, everything else idle). FSQRT of 1.0: slow (the queue stays full, the
# FPU never quiet) and the status word does not change.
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
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     esi, 0x30000
        mov     edi, 0x31000
        fninit
        fld1
        fnstsw  ax
        fnstsw  ax
        mov     al, 32
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   63
        fsqrt
        .endr
        fnstsw  ax
        inc     ebx
        fnstsw  ax
        mov     al, 33
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   64
        fsqrt
        .endr
        fnstsw  ax
        inc     ebx
        fnstsw  ax
        mov     al, 34
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   65
        fsqrt
        .endr
        fnstsw  ax
        inc     ebx
        fnstsw  ax
        mov     al, 35
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   128
        fsqrt
        .endr
        fnstsw  ax
        inc     ebx
        fnstsw  ax
        mov     al, 36
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   64
        fsqrt
        .endr
        fnstsw  ax
        inc     ebx
        fnstsw  ax
        mov     al, 37
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   63
        fsqrt
        .endr
        fwait
        inc     ebx
        fnstsw  ax
        mov     al, 38
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   64
        fsqrt
        .endr
        fwait
        inc     ebx
        fnstsw  ax
        mov     al, 39
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   65
        fsqrt
        .endr
        fwait
        inc     ebx
        fnstsw  ax
        mov     al, 40
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   128
        fsqrt
        .endr
        fwait
        inc     ebx
        fnstsw  ax
        mov     al, 41
        out     0x80, al
        mov     ecx, 20
1:      dec     ecx
        jnz     1b
        .rept   64
        fsqrt
        .endr
        fwait
        inc     ebx
        fnstsw  ax
        mov     edx, eax
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
