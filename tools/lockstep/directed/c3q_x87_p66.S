# Core 3 (quake): 66h-prefixed x87 control instructions as DJGPP's floor() / ceil() use them (66 D9 6D FE: data16
# fldcw [ebp-2]; 66 D9 7D FC data16 fnstcw), with FRNDINT / FISTP depending on the rounding control just loaded, and
# 66h on FNSTSW m16 / FLDCW with other addressing forms. All exceptions stay masked.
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
        mov     ebp, 0x6000
        fninit
        xor     edi, edi
        xor     esi, esi
        mov     ecx, 0
round:  fld     dword ptr [vals + 0xF0000 + ecx * 4]
        .byte   0x66
        fnstcw  [ebp - 4]
        fwait
        mov     ax, [ebp - 4]
        and     ax, 0xF3FF
        mov     dx, cx
        and     dx, 3
        shl     dx, 10
        or      ax, dx                          # rounding control 0..3 by round
        mov     [ebp - 2], ax
        .byte   0x66
        fldcw   [ebp - 2]
        fld     st(0)
        frndint
        fistp   dword ptr [ebp + 8]
        add     edi, [ebp + 8]
        fld     st(0)
        fistp   dword ptr [ebp + 12]
        add     edi, [ebp + 12]
        .byte   0x66
        fnstcw  [ebp + 16]
        movzx   eax, word ptr [ebp + 16]
        add     esi, eax
        .byte   0x66
        fldcw   [ebp - 4]
        .byte   0x66
        fnstsw  [ebp + 20]
        and     word ptr [ebp + 20], 0xFDFF     # (C1 after an inexact result: QEMU does not set it)
        movzx   eax, word ptr [ebp + 20]
        add     esi, eax
        fistp   dword ptr [ebp + 24]
        add     edi, [ebp + 24]
        inc     ecx
        cmp     ecx, 8
        jne     round
        mov     word ptr [ebp + 28], 0x0C7F
        mov     ebx, ebp
        .byte   0x66
        fldcw   [ebx + 28]
        fld     dword ptr [vals + 0xF0000 + 4]
        frndint
        fistp   dword ptr [ebp + 8]
        add     edi, [ebp + 8]
        fnstcw  [ebp + 16]
        movzx   eax, word ptr [ebp + 16]
        add     esi, eax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 2
vals:   .float  2.5, -2.5, 3.75, -3.25, 0.5, -0.5, 1234.6, -7.49
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
