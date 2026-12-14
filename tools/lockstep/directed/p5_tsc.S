# Self-checking simulation test (CPU586, pentium_spec.md 7.2; not lockstep: TSC values and HLT): the time-stamp
# counter, in real mode (CPL 0).
#   1. RDTSC 10000 times: EDX:EAX always increases.
#   2. WRMSR 10h with 00000000_FFFFFF00h + k (k = 0..63: every phase of the read loop against the carry), then RDTSC
#      in a loop across the low half's wrap: never backwards, never a jump of 10000h or more (a torn read - EAX before
#      the wrap with EDX after it - shows as both), and EDX reaches 1.
#   3. HLT between two IRQ 0s (PIT channel 0, mode 2, count 2048): the delta counts the halted cycles too, at least
#      30 and at most 130 clocks per PIT tick (CLK_HZ / 1.193182 MHz: 42 at 50 MHz, 75 at 90 MHz).
#   4. WRMSR 10h = 12345678_9ABC0000h, RDMSR 10h: EDX = 12345678h (all 64 bits written), EAX - 9ABC0000h < 2000.
# POST: B0 = pass; B1 = step 1; B2 = step 2 (backwards / a jump); B6 = step 2 (EDX never 1); B3 / B4 = step 3 (too
# few / too many); B5 = step 4. EBX / ECX / ESI / EDI: the values involved.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/p5_tsc.S WORKDIR (a CPU586 model)
# lockstep-cpu: 586
        .intel_syntax noprefix
        .code16
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     sp, 0x7000
        # 1. monotonic
        rdtsc
        mov     esi, eax
        mov     edi, edx
        mov     ecx, 10000
1:      rdtsc
        cmp     edx, edi
        ja      2f
        jb      bad1
        cmp     eax, esi
        jbe     bad1
2:      mov     esi, eax
        mov     edi, edx
        dec     ecx
        jnz     1b

        # 2. across the low half's wrap, 64 phases
        xor     ebp, ebp                        # k
3:      mov     ecx, 0x10
        mov     eax, 0xFFFFFF00
        add     eax, ebp
        xor     edx, edx
        wrmsr
        rdtsc
        mov     esi, eax
        mov     edi, edx
        mov     bx, 2000                        # (reads before giving up: B6)
4:      rdtsc
        mov     ecx, eax                        # the step: EDX:EAX - EDI:ESI, must be 1 .. FFFFh
        sub     ecx, esi
        push    edx
        sbb     edx, edi
        jnz     bad2p                           # (a borrow or a step of 2^32 or more)
        pop     edx
        test    ecx, ecx
        jz      bad2
        cmp     ecx, 0x10000
        jae     bad2
        mov     esi, eax
        mov     edi, edx
        cmp     edx, 1
        je      5f
        dec     bx
        jnz     4b
        jmp     bad6
5:      inc     ebp
        cmp     ebp, 64
        jb      3b

        # 3. counts while halted: IRQ 0 (PIC at 08h, only IRQ 0 unmasked), the PIT's channel 0 every 2048 ticks
        mov     word ptr [0x08 * 4], OFFSET irq0
        mov     word ptr [0x08 * 4 + 2], 0xF000
        mov     al, 0x11
        out     0x20, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0x34
        out     0x43, al
        xor     al, al
        out     0x40, al
        mov     al, 0x08
        out     0x40, al
        sti
        hlt                                     # (the first IRQ 0: in phase with the PIT)
        rdtsc
        mov     esi, eax
        mov     edi, edx
        hlt                                     # one PIT period, halted
        rdtsc
        cli
        sub     eax, esi
        sbb     edx, edi
        mov     ecx, eax
        test    edx, edx
        jnz     bad4
        cmp     eax, 2048 * 30
        jb      bad3
        cmp     eax, 2048 * 130
        ja      bad4

        # 4. WRMSR / RDMSR 10h: 64 bits
        mov     ecx, 0x10
        mov     eax, 0x9ABC0000
        mov     edx, 0x12345678
        wrmsr
        rdmsr
        mov     esi, eax
        mov     edi, edx
        cmp     edx, 0x12345678
        jne     bad5
        sub     eax, 0x9ABC0000
        cmp     eax, 2000
        jae     bad5
        mov     al, 0xB0
        jmp     fin
bad1:   mov     al, 0xB1
        jmp     fin
bad2p:  pop     edx
bad2:   mov     ebx, ebp
        mov     al, 0xB2
        jmp     fin
bad3:   mov     al, 0xB3
        jmp     fin
bad4:   mov     al, 0xB4
        jmp     fin
bad5:   mov     al, 0xB5
        jmp     fin
bad6:   mov     ebx, ebp
        mov     al, 0xB6
fin:    out     0x80, al
        mov     dx, 0x888C                      # (the testbench's end port)
        xor     al, al
        out     dx, al
done:   hlt
        jmp     done
irq0:   push    ax
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
