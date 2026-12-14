# Core 3 (desk1): Windows 95 BSOD "fatal exception 0E at 0028:C0002473" and the nested VMM #PF at C000282C (CR2
# 780334DB). msvcrt (78000000h) code aliases the VMM's (C0000000h) in the BTB (tag = linear bits 22:4): a ring-3 jump
# ending at 7800282Bh -> 780334DBh marks the last byte of the VMM's `mov esi, [ebp+30h]` at C0002829h. The front end
# follows the prediction into a page that is not present (C_PFC); E finds the non-jump PT and restarts - the code
# walk at the predicted target must not fault. Here: jmp ending at 282Bh -> 405000h trained, the target's page then
# not present; B at 802826h ends `mov esi, [ebp+30h]` at 80282Bh (bits 22:0 the same).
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
        # page directory 20000h: PDE 0 -> 21000h (0-4 MB), PDE 1 -> 22000h (4-8 MB), PDE 2 -> 23000h (8-12 MB), identity
        mov     edi, 0x20000
        mov     ecx, 4096
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20004], 0x22003
        mov     dword ptr [0x20008], 0x23003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 3072
3:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     3b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     5f
5:
        # training code at 2827h: E9 rel32 (jmp 405000h, ending at 282Bh); 405000h: C3
        mov     byte ptr [0x2827], 0xE9
        mov     dword ptr [0x2828], 0x405000 - 0x282C
        mov     byte ptr [0x405000], 0xC3
        # B at 802826h: 90; 90; 90; 8B 75 30 (mov esi, [ebp+30h], ending at 80282Bh); 66 8C E1 (mov cx, fs);
        # E3 02 (jecxz +2); 31 C0; 03 7D 2C (add edi, [ebp+2Ch]); C3
        mov     dword ptr [0x802826], 0x758B9090
        mov     dword ptr [0x80282A], 0xE18C6630
        mov     dword ptr [0x80282E], 0xC03102E3
        mov     dword ptr [0x802832], 0xC32C7D03
        mov     ax, 0x10
        mov     fs, ax
        mov     ebp, 0x30000
        mov     dword ptr [0x30030], 0x12345678
        mov     dword ptr [0x3002C], 0x11111111
        xor     ebx, ebx
        xor     edi, edi
        mov     ecx, 6
1:      mov     edx, 0x2827
        call    edx
        dec     ecx
        jnz     1b
        # the target page goes away (not present): only a wrong-path fetch could touch it
        mov     dword ptr [0x22014], 0
        invlpg  [0x405000]
        mov     ecx, 12
2:      invlpg  [0x802000]
        push    ecx
        mov     edx, 0x802826
        call    edx
        add     ebx, esi
        add     ebx, ecx
        pop     ecx
        dec     ecx
        jnz     2b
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
