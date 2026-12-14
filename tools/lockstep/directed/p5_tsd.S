# Directed lockstep test (CPU586, pentium_spec.md 7.2): CR4.TSD and the privilege checks of the new system
# instructions. CR4.TSD = 1: RDTSC works at CPL 0, raises #GP(0) at CPL 3 and in V86 mode; TSD = 0: RDTSC works at
# CPL 3 and in V86 mode. RDMSR raises #GP(0) at CPL 3 and in V86 mode (whatever TSD), MOV r32, CR4 at CPL 3 too.
# The exception stubs leave EAX = the vector, EBP = the error code (compared) and go on at the recovery address;
# INT 40h-43h (DPL 3 gates, IOPL 3 in V86 mode) come back to ring 0 for the next part. RDTSC's values differ from
# QEMU's (compare.py: tsc-value): EAX / EDX are overwritten right after each RDTSC that works.
# lockstep-cpu: 586
# tools/lockstep/run.sh tools/lockstep/directed/p5_tsd.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set TSS, 0x5000
        .set RECOVER, 0x6F0
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, IDT                        # the IDT: a stub per vector (40h-43h: DPL 3)
        mov     ecx, 256
        mov     eax, OFFSET B + stubs
1:      mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        mov     edx, eax
        shr     edx, 16
        mov     [edi + 6], dx
        add     eax, 16
        add     edi, 8
        dec     ecx
        jnz     1b
        mov     eax, OFFSET B + h40
        mov     ebx, 0x40
        call    gate3
        mov     eax, OFFSET B + h41
        mov     ebx, 0x41
        call    gate3
        mov     eax, OFFSET B + h42
        mov     ebx, 0x42
        call    gate3
        mov     eax, OFFSET B + h43
        mov     ebx, 0x43
        call    gate3
        lidt    [B + idtr]
        mov     edi, TSS                        # the TSS: ESP0 / SS0
        xor     eax, eax
        mov     ecx, 0x68 / 4
        rep stosd
        mov     dword ptr [TSS + 4], 0x7000
        mov     dword ptr [TSS + 8], 0x10
        mov     word ptr [TSS + 0x66], 0x68
        mov     ax, 0x28
        ltr     ax
        mov     dword ptr [RECOVER], 0

        # ---- CPL 0, TSD = 1: RDTSC works
        mov     eax, 4
        mov     cr4, eax
        mov     ebx, cr4
        rdtsc
        mov     eax, 0x11111111
        mov     edx, 0x22222222
        # ---- to ring 3 (TSD = 1)
        push    0x23
        push    0x6000
        push    0x2
        push    0x1B
        push    OFFSET B + r3a
        iretd
r3a:    mov     dword ptr [RECOVER], OFFSET B + 1f
        rdtsc                                   # #GP(0)
1:      mov     dword ptr [RECOVER], OFFSET B + 1f
        mov     ecx, 0x10
        rdmsr                                   # #GP(0)
1:      mov     dword ptr [RECOVER], OFFSET B + 1f
        mov     esi, cr4                        # #GP(0)
1:      mov     dword ptr [RECOVER], OFFSET B + 1f
        mov     eax, 0x12345678
        mov     edx, 0
        wrmsr                                   # #GP(0)
1:      int     0x40
h40:    mov     ax, 0x10                        # (ring 0: the frame is dropped)
        mov     ds, ax
        mov     es, ax
        mov     esp, 0x7000
        xor     eax, eax                        # TSD = 0
        mov     cr4, eax
        push    0x23
        push    0x6000
        push    0x2
        push    0x1B
        push    OFFSET B + r3b
        iretd
r3b:    rdtsc                                   # works at CPL 3 now
        mov     eax, 0x33333333
        mov     edx, 0x44444444
        mov     dword ptr [RECOVER], OFFSET B + 1f
        rdmsr                                   # still #GP(0)
1:      int     0x41
h41:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     esp, 0x7000
        mov     eax, 4                          # TSD = 1, then V86 mode (IOPL 3: INT n through the IDT)
        mov     cr4, eax
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0x6000
        push    0x23002
        push    0xF000
        push    OFFSET v86a
        iretd
h42:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     esp, 0x7000
        xor     eax, eax                        # TSD = 0, V86 mode again
        mov     cr4, eax
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0x6000
        push    0x23002
        push    0xF000
        push    OFFSET v86b
        iretd
h43:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     esp, 0x7000
        mov     ebx, cr4
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done

        .code16
v86a:   mov     dword ptr [RECOVER], OFFSET 1f
        rdtsc                                   # #GP(0): TSD, V86 mode is CPL 3
1:      mov     dword ptr [RECOVER], OFFSET 1f
        mov     ecx, 0x10
        rdmsr                                   # #GP(0)
1:      int     0x42
v86b:   rdtsc                                   # works (TSD = 0)
        mov     eax, 0x55555555
        mov     edx, 0x66666666
        mov     dword ptr [RECOVER], OFFSET 1f
        rdmsr                                   # #GP(0)
1:      int     0x43
        .code32

# EAX = the address of handler, EBX = the vector: a DPL 3 interrupt gate
gate3:  mov     [IDT + ebx * 8], ax
        shr     eax, 16
        mov     [IDT + ebx * 8 + 6], ax
        mov     word ptr [IDT + ebx * 8 + 4], 0xEE00
        ret

# the exception stubs (16 bytes each): EAX = the vector, EBP = the error code, back to the recovery address
        .p2align 4
stubs:
        .irp    v, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        .if     (\v == 8) || ((\v >= 10) && (\v <= 14)) || (\v == 17)
        .else
        push    0
        .endif
        push    \v
        jmp     xh
        .p2align 4
        .endr
        .rept   224
        push    0
        push    0xFF
        jmp     xh
        .p2align 4
        .endr
xh:     pop     eax                             # the vector
        pop     ebp                             # the error code
        mov     ecx, ss:[RECOVER]
        test    ecx, ecx
        jz      unexp
        mov     dword ptr ss:[RECOVER], 0
        mov     [esp], ecx
        iretd
unexp:  mov     al, 0xBF
        out     0x80, al
4:      hlt
        jmp     4b

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code, ring 0
        .quad   0x00CF93000000FFFF              # 10 data, ring 0
        .quad   0x00CFFB000000FFFF              # 18 code, ring 3
        .quad   0x00CFF3000000FFFF              # 20 data, ring 3
        .word   0x0067, TSS                     # 28 TSS (32-bit, available)
        .byte   0x00, 0x89, 0x00, 0x00
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
