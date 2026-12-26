# Self-checking simulation test (not lockstep: QEMU does not check the DS limit). Regression: yes
# Core 3 (quake): x87 instructions whose memory operand faults (#GP: DS limit, as DJGPP's SIGFPE trick sets it; #NM:
# TS) and are retried after the handler, with sticky masked flags set (PE) - a faulting load that reached the FPU
# anyway (with no data / stale data) would load a wrong control word (FLDCW 0000h: ES at once, an IRQ 13 with
# NE = 0) or push a value. Loads: FLDCW, FLD m32 / m64, FIADD m16, FLDENV, FRSTOR; stores: FNSTCW, FST m32, FSTP m64,
# FNSTENV, FNSAVE. The control / status words and results are read back after each retry.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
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
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32 flat
        .quad   0x00409200000000FF              # 18 data32, limit FFh (byte granular)
gdtr:   .word   31
        .long   B + gdt
idtr:   .word   0x7FF
        .long   0x1000
        .code32
gph:    push    eax                             # #GP: DS back to flat, retry
        mov     ax, 0x10
        mov     ds, ax
        pop     eax
        add     esp, 4                          # (the error code)
        inc     ebx
        iretd
nmh:    push    eax                             # #NM: clear TS, retry
        mov     eax, cr0
        and     al, 0xF3
        mov     cr0, eax
        pop     eax
        inc     ebx
        iretd
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, 0x1000
        mov     ecx, 0x200
        xor     eax, eax
        rep     stosd
        mov     eax, OFFSET gph + B
        mov     word ptr [0x1000 + 13 * 8], ax
        mov     word ptr [0x1000 + 13 * 8 + 2], 0x08
        mov     word ptr [0x1000 + 13 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x1000 + 13 * 8 + 6], ax
        mov     eax, OFFSET nmh + B
        mov     word ptr [0x1000 + 7 * 8], ax
        mov     word ptr [0x1000 + 7 * 8 + 2], 0x08
        mov     word ptr [0x1000 + 7 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x1000 + 7 * 8 + 6], ax
        lidt    [B + idtr]
        mov     eax, cr0
        and     eax, ~0x2E                      # NE, TS, EM, MP clear
        mov     cr0, eax
        xor     ebx, ebx                        # faults taken
        xor     esi, esi                        # sum of control / status words
        xor     edi, edi                        # sum of results
        mov     word ptr [0x5000], 0x0C7F
        mov     dword ptr [0x5004], 0x40400000  # 3.0f
        mov     dword ptr [0x5008], 0
        mov     dword ptr [0x500C], 0x40080000  # 3.0
        mov     word ptr [0x5010], 7
        mov     ecx, 0
round:  fninit
        fld1
        fld     dword ptr [0x5004]
        fdivp   st(1), st                       # PE (masked)
        fistp   dword ptr [0x5100]
        mov     word ptr [0x5000], 0x0C7F
        test    cl, 1
        jz      1f
        mov     word ptr [0x5000], 0x087F
1:      call    setflt
        fldcw   [0x5000]                        # faults, retried
        call    chk
        call    setflt
        fld     dword ptr [0x5004]
        call    chk
        call    setflt
        fld     qword ptr [0x500C]
        call    chk
        call    setflt
        fiadd   word ptr [0x5010]
        call    chk
        call    setflt
        fnstcw  [0x5020]
        movzx   eax, word ptr [0x5020]
        add     esi, eax
        call    chk
        call    setflt
        fst     dword ptr [0x5024]
        add     edi, [0x5024]
        call    chk
        call    setflt
        fstp    qword ptr [0x5028]
        add     edi, [0x5028]
        add     edi, [0x502C]
        call    chk
        call    setflt
        fnstenv [0x5040]
        call    chk
        and     word ptr [0x5040 + 4], 0xFDFF
        mov     dword ptr [0x5040 + 12], 0      # (FIP / FDP: not compared)
        mov     dword ptr [0x5040 + 16], 0
        mov     dword ptr [0x5040 + 20], 0
        mov     dword ptr [0x5040 + 24], 0
        mov     word ptr [0x5040], 0x0C7F
        call    setflt
        fldenv  [0x5040]
        call    chk
        call    setflt
        fnsave  [0x5080]
        call    chk
        and     word ptr [0x5080 + 4], 0xFDFF
        mov     dword ptr [0x5080 + 12], 0
        mov     dword ptr [0x5080 + 16], 0
        mov     dword ptr [0x5080 + 20], 0
        mov     dword ptr [0x5080 + 24], 0
        call    setflt
        frstor  [0x5080]
        call    chk
        fistp   dword ptr [0x5100]
        add     edi, [0x5100]
        inc     ecx
        cmp     ecx, 4
        jne     round
        # every instruction faulted once (4 rounds of 11), and the sums are those of the same program without #GP (QEMU)
        mov     al, 0xB1
        cmp     ebx, 44
        jne     1f
        cmp     esi, 0x95110
        jne     1f
        cmp     edi, 0x43F0000E
        jne     1f
        mov     al, 0xB0
1:      out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
setflt: test    cl, 2                           # rounds 0, 1: #GP (DS limit FFh); 2, 3: #NM (TS)
        jnz     1f
        push    eax
        mov     ax, 0x18
        mov     ds, ax
        pop     eax
        ret
1:      push    eax
        mov     eax, cr0
        or      al, 0x08
        mov     cr0, eax
        pop     eax
        ret
chk:    fnstcw  [0x5030]
        movzx   eax, word ptr [0x5030]
        add     esi, eax
        fnstsw  [0x5034]
        and     word ptr [0x5034], 0xFDFF       # (C1: QEMU)
        movzx   eax, word ptr [0x5034]
        add     esi, eax
        ret
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
