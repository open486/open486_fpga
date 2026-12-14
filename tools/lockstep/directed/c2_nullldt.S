# Directed lockstep test (core 2, 23 Nov 2026, found by gen_rand --mode task): segment loads with an LDT selector
# while the LDT is null (LLDT 0) or after a failed LLDT must raise #GP without touching memory. Paging on, page 0
# identity-mapped: after each case the page table entry of page 0 (accessed / dirty bits) is read into a register.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_nullldt.S pm32
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set PD, 0x20000
        .set PT0, 0x21000
        .set IDT, 0x23000
        .set RES, 0x25000
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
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
        cld
        mov     edi, IDT                        # every vector: the #GP-style stub (error code)
        mov     ecx, 32
1:      mov     eax, OFFSET gp + B
        mov     [edi], ax
        mov     word ptr [edi+2], 0x08
        mov     word ptr [edi+4], 0x8E00
        shr     eax, 16
        mov     [edi+6], ax
        add     edi, 8
        loop    1b
        lidt    [B + idtr]
        mov     edi, PD
        xor     eax, eax
        mov     ecx, 1024
        rep     stosd
        mov     dword ptr [PD], PT0 + 3
        mov     edi, PT0
        mov     eax, 3
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     3f
3:      xor     ebp, ebp
        xor     edi, edi
        mov     ax, 0x18                        # a real LDT first (base 26400h)
        lldt    ax
        xor     eax, eax                        # null LDT
        lldt    ax
        mov     dword ptr [RES], OFFSET 4f + B
        push    0x04
        pop     es                              # #GP(4)
4:      mov     esi, [PT0]                      # page 0's entry: unchanged (3)
        mov     dword ptr [RES], OFFSET 5f + B
        mov     ax, 0x0C
        mov     fs, ax                          # #GP(0Ch)
5:      mov     ebx, [PT0]
        mov     dword ptr [RES], OFFSET 6f + B
        lds     ecx, fword ptr [B + fp]         # #GP(14h)
6:      mov     ecx, [PT0]
        mov     ax, 0x10
        mov     ds, ax
        mov     dword ptr [RES], OFFSET 7f + B
        mov     ax, 0x10                        # LLDT with a data descriptor: #GP(10h), LDTR stays null
        lldt    ax
7:      mov     dword ptr [RES], OFFSET 8f + B
        push    0x04
        pop     gs                              # #GP(4)
8:      mov     edx, [PT0]
        mov     ax, 0x10
        mov     es, ax
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
gp:     pop     eax                             # error code -> EBP (accumulated), count in EDI
        shl     ebp, 8
        or      ebp, eax
        inc     edi
        mov     eax, [RES]
        mov     [esp], eax
        iretd
        .p2align 3
fp:     .long   0
        .word   0x14
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
        .word   0x002F, 0x6400                  # 18: LDT at 26400h
        .byte   0x02, 0x82, 0x00, 0x00
gdtr:   .word   0x1F
        .long   B + gdt
idtr:   .word   32 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
