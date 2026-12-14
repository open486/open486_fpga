# Core 3 (quake): FNSTCW / FNSTSW m16 followed at once by an integer load that overlaps it (Quake's Sys_SetFPCW:
# fnstcw [60CF0h]; mov eax, [60CF0h] - a 32-bit load over the 16-bit x87 store, no FWAIT; DJGPP floor(): fnstcw /
# fwait / mov ax, [ebp-4]; Quake 19FB1h: fnstcw [esp+24h]; mov edx, [esp+24h]). The x87 store piece is pending in the
# store queue (its data comes from the FPU later); the load must see it. Offsets 0-7 in a line (the 32-bit load
# also covering bytes beyond the store, straddling 4 / 8 / 16 bytes), loads at the store's address, 2 bytes below
# it, 16- and 8-bit loads, the store-then-load with one ALU op between, and FNSTSW m16 the same way. The buffer is
# refilled with a pattern before each round, the control word differs per round.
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
        fninit
        xor     edi, edi                        # sum of everything loaded
        xor     ebp, ebp                        # round
        mov     word ptr [0x5000], 0x037F
round:  mov     eax, ebp
        imul    eax, eax, 0x1357
        and     ax, 0x0F3F                      # a control word for this round (exceptions masked or not:
        or      ax, 0x003F                      # all masked here - nothing is executed that could raise)
        mov     [0x5000], ax
        fldcw   [0x5000]
        # the pattern
        mov     eax, ebp
        imul    eax, eax, 0x9E3779B9
        mov     ecx, 8
        mov     ebx, 0x60CE0
1:      mov     [ebx], eax
        rol     eax, 5
        add     ebx, 4
        dec     ecx
        jnz     1b
        mov     esi, ebp
        and     esi, 7
        add     esi, 0x60CF0                    # Quake's address + 0..7
        fnstcw  [esi]                           # Sys_SetFPCW
        mov     eax, [esi]
        add     edi, eax
        fnstcw  [esi + 4]
        mov     eax, [esi + 2]                  # the load covers the store's upper half and two bytes below
        add     edi, eax
        fnstcw  [esi + 8]
        movzx   eax, word ptr [esi + 8]
        add     edi, eax
        fnstcw  [esi + 12]
        mov     al, [esi + 13]                  # its upper byte only
        movzx   eax, al
        add     edi, eax
        fnstcw  [esi - 8]
        fwait                                   # (floor's idiom)
        mov     ax, [esi - 8]
        and     ax, 0xF3FF
        or      ax, 0x0400
        mov     [esi - 6], ax
        fldcw   [esi - 6]
        mov     eax, [esi - 8]
        add     edi, eax
        fnstcw  [esi - 12]
        inc     ebx                             # one ALU op between
        mov     eax, [esi - 12]
        add     edi, eax
        fnstsw  [esi - 16]
        mov     eax, [esi - 16]
        add     edi, eax
        mov     eax, [esi - 4]                  # untouched pattern bytes next to the stores
        add     edi, eax
        fldcw   [0x5000]
        inc     ebp
        cmp     ebp, 24
        jne     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
