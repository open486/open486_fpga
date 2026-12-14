# Core 3 (winfix): a BTB entry trained by a taken jump marks a byte of an unrelated instruction at a linear address
# with the same bits 22:0 (the tag holds 22:4 only). Windows 95 VMM: `mov [ebp+28h], ax` ending at C0002848 was
# marked by a real-mode `jz` ending at linear 00002848 (target 0000289C) and the core went on at 0000289C.
# Routine A (100847h): jmp short -> 10089Ch: ret, called until the BTB holds it. Routine B (900845h): the marked
# 66-prefixed store, then mov eax, 11111111h; ret (90089Ch: mov ebx, 0BADh; ret - the wrong path). Variants: B's store
# after a load-use chain, B with the store into a fresh line, B right after A, and A / B alternating.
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
        # routine A at 100847h: EB 53 (jmp 10089Ch); 10089Ch: C3
        mov     word ptr [0x100847], 0x53EB
        mov     byte ptr [0x10089C], 0xC3
        # routine B at 900845h: 66 89 45 28 (mov [ebp+28h], ax); B8 11 11 11 11; C3
        mov     dword ptr [0x900845], 0x28458966
        mov     dword ptr [0x900849], 0x111111B8
        mov     word ptr [0x90084D], 0xC311
        # 90089Ch (the wrong path): BB AD 0B 00 00 (mov ebx, 0BADh); C3
        mov     dword ptr [0x90089C], 0x000BADBB
        mov     word ptr [0x9008A0], 0xC300
        mov     ebp, 0x20000
        xor     ebx, ebx
        mov     ecx, 6
1:      mov     edx, 0x100847
        call    edx
        dec     ecx
        jnz     1b
        # B right after the training
        mov     ax, 0x1234
        mov     edx, 0x900845
        call    edx
        mov     esi, [ebp+0x28]
        mov     edi, ebx
        # train again, then B with a load feeding the stored value
        mov     ecx, 4
2:      mov     edx, 0x100847
        call    edx
        dec     ecx
        jnz     2b
        mov     dword ptr [0x21000], 0x5678
        mov     eax, [0x21000]
        mov     edx, 0x900845
        call    edx
        mov     esi, [ebp+0x28]
        add     edi, ebx
        # the store into another line (ebp moved), after training
        mov     ecx, 4
3:      mov     edx, 0x100847
        call    edx
        dec     ecx
        jnz     3b
        mov     ebp, 0x23fc0
        mov     ax, 0x9abc
        mov     edx, 0x900845
        call    edx
        mov     esi, [ebp+0x28]
        add     edi, ebx
        # alternate A and B
        mov     ebp, 0x20000
        mov     ecx, 8
4:      mov     edx, 0x100847
        call    edx
        mov     ax, cx
        mov     edx, 0x900845
        call    edx
        dec     ecx
        jnz     4b
        mov     esi, [ebp+0x28]
        add     edi, ebx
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
