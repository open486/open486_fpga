# Self-checking simulation test (CPU586, pentium_spec.md 7.2; not lockstep: QEMU returns 0 / ignores unknown MSRs
# instead of #GP): the MSR set is 10h (the TSC) only. In flat 32-bit protected mode at CPL 0: RDMSR and WRMSR with
# ECX = 0, 1, 11h, 12h, 13h, 1Bh, 8Bh, 174h, 175h, 176h, 2FFh, C0000080h, 10h + 100000000h-style aliases (110h,
# 80000010h) raise #GP(0) and change nothing (EAX / EDX kept, the TSC not written); RDMSR / WRMSR 10h work. Then in
# real mode (CPL 0): RDMSR / WRMSR 10h work there too, and an unknown index still raises #GP (vector 13 by the IVT).
# (CPL 3 and V86 mode: p5_tsd.S, lockstep.)
# POST: B0 = pass; B1 = no #GP for an unknown index; B2 = a #GP for 10h; B3 = the error code; B4 = EAX / EDX changed
# by a faulting RDMSR; B5 = a faulting WRMSR wrote the TSC; B6 = real mode; BF = an unexpected exception. ECX = the
# index that failed.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/p5_msr.S WORKDIR (a CPU586 model)
# lockstep-cpu: 586
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set GPN, 0x700                         # #GP count, last error code
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     ds, ax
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
        mov     edi, IDT
        mov     ecx, 256
1:      mov     eax, OFFSET B + unexp
        mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        shr     eax, 16
        mov     [edi + 6], ax
        add     edi, 8
        loop    1b
        mov     eax, OFFSET B + gp
        mov     [IDT + 13 * 8], ax
        shr     eax, 16
        mov     [IDT + 13 * 8 + 6], ax
        lidt    [B + idtr]

        # the TSC far from the test values: 00000077_00000000h
        mov     ecx, 0x10
        xor     eax, eax
        mov     edx, 0x77
        wrmsr
        mov     esi, OFFSET B + idx
nxt:    mov     ecx, [esi]
        cmp     ecx, 0xFFFFFFFF
        je      good
        # RDMSR: #GP(0), EAX / EDX kept
        mov     dword ptr [GPN], 0
        mov     dword ptr [0x720], OFFSET B + 2f
        mov     eax, 0xA5A5A5A5
        mov     edx, 0x5A5A5A5A
        rdmsr
2:      cmp     dword ptr [GPN], 1
        jne     bad1
        cmp     dword ptr [GPN + 4], 0
        jne     bad3
        cmp     eax, 0xA5A5A5A5
        jne     bad4
        cmp     edx, 0x5A5A5A5A
        jne     bad4
        # WRMSR: #GP(0), the TSC not written
        mov     dword ptr [GPN], 0
        mov     dword ptr [0x720], OFFSET B + 2f
        xor     eax, eax
        mov     edx, 0x11
        wrmsr
2:      cmp     dword ptr [GPN], 1
        jne     bad1
        cmp     dword ptr [GPN + 4], 0
        jne     bad3
        push    ecx
        rdtsc
        pop     ecx
        cmp     edx, 0x77
        jne     bad5
        add     esi, 4
        jmp     nxt
good:   # 10h: no fault
        mov     dword ptr [GPN], 0
        mov     ecx, 0x10
        rdmsr
        mov     eax, 0x100
        xor     edx, edx
        wrmsr
        rdmsr
        cmp     dword ptr [GPN], 0
        jne     bad2
        test    edx, edx
        jnz     bad2
        cmp     eax, 0x100
        jb      bad2

        # real mode: RDMSR / WRMSR 10h work, an unknown index #GP (IVT vector 13)
        .byte   0xEA                            # to a 16-bit code segment first
        .long   pm16                            # (the 16-bit segment's base is F0000h)
        .word   0x18
        .code16
pm16:   mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, rm
rm:     xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7000
        lidt    cs:[ivtr]
        mov     word ptr [13 * 4], OFFSET rgp
        mov     word ptr [13 * 4 + 2], 0xF000
        mov     dword ptr [GPN], 0
        mov     ecx, 0x10
        mov     eax, 0x1000
        mov     edx, 0x5
        wrmsr
        rdmsr
        cmp     edx, 5
        jne     bad6r
        cmp     eax, 0x1000
        jb      bad6r
        mov     ecx, 0x1B
        rdmsr                                   # #GP: rgp skips it (2 bytes)
        cmp     dword ptr [GPN], 1
        jne     bad6r
        mov     al, 0xB0
        jmp     finr
bad6r:  mov     al, 0xB6
finr:   out     0x80, al
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      hlt
        jmp     1b
rgp:    push    bp
        mov     bp, sp
        add     word ptr [bp + 2], 2            # past the RDMSR
        inc     dword ptr [GPN]
        pop     bp
        iret
ivtr:   .word   0x3FF
        .long   0
        .code32

bad1:   mov     al, 0xB1
        jmp     fin
bad2:   mov     al, 0xB2
        jmp     fin
bad3:   mov     al, 0xB3
        jmp     fin
bad4:   mov     al, 0xB4
        jmp     fin
bad5:   mov     al, 0xB5
        jmp     fin
unexp:  mov     al, 0xBF
fin:    out     0x80, al
        mov     dx, 0x888C                      # (the testbench's end port)
        xor     al, al
        out     dx, al
done:   hlt
        jmp     done
gp:     inc     dword ptr ss:[GPN]
        pop     dword ptr ss:[GPN + 4]          # the error code
        push    eax
        mov     eax, ss:[0x720]
        mov     [esp + 4], eax                  # back past the instruction
        pop     eax
        iretd

        .p2align 2
idx:    .long   0, 1, 0x11, 0x12, 0x13, 0x1B, 0x8B, 0x174, 0x175, 0x176, 0x2FF, 0xC0000080, 0x110, 0x80000010
        .long   0xFFFFFFFF
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0x00009A0F0000FFFF              # 18 code16, base F0000h
        .quad   0x000092000000FFFF              # 20 data16
gdtr:   .word   39
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
