# Core 3 (desk1): Windows 95 BSOD "fatal exception 0E at 0028:C0002473" (CR2 780024A3) and the nested VMM #PF at
# C000282C (CR2 780334DB). msvcrt (78000000h) code aliases the VMM's (C0000000h) in the BTB: a ring-3 jump's mark lands
# INSIDE a VMM instruction - on the opcode of `66 8C E1` (mov cx, fs) at C000282C, on the E3 of `jecxz` at C0002473.
# The bytes after the mark are the predicted target's, in a page that is not present: the instruction is incomplete
# (C_PFC) and D2 let the C_PFC out instead of seeing the bad prediction - W walked the target's page: #PF with the
# instruction's EIP and CR2 = the target. Here: jumps ending at 282Dh and 2473h -> 405000h / 405100h trained, the
# target page then not present; B at 802826h has `66 8C E1` at 80282Ch, B2 at 802470h `jecxz` at 802473h.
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
        # training code: at 2829h E9 rel32 (jmp 405000h, ending at 282Dh); at 246Fh E9 rel32 (jmp 405100h, ending at 2473h)
        mov     byte ptr [0x2829], 0xE9
        mov     dword ptr [0x282A], 0x405000 - 0x282E
        mov     byte ptr [0x246F], 0xE9
        mov     dword ptr [0x2470], 0x405100 - 0x2474
        mov     byte ptr [0x405000], 0xC3
        mov     byte ptr [0x405100], 0xC3
        # B at 802826h: 90 90 90; 8B 75 30 (mov esi, [ebp+30h]); 66 8C E1 (mov cx, fs - its 8C at 80282Dh); 03 7D 2C; C3
        mov     dword ptr [0x802826], 0x758B9090
        mov     dword ptr [0x80282A], 0xE18C6630
        mov     dword ptr [0x80282E], 0xC32C7D03
        # B2 at 802470h: 90 90 90; E3 02 (jecxz +2 - its E3 at 802473h); 31 C0; 90; C3
        mov     dword ptr [0x802470], 0xE3909090
        mov     dword ptr [0x802474], 0x90C03102
        mov     byte ptr [0x802478], 0xC3
        mov     ax, 0x10
        mov     fs, ax
        mov     ebp, 0x30000
        mov     dword ptr [0x30030], 0x12345678
        mov     dword ptr [0x3002C], 0x11111111
        xor     ebx, ebx
        xor     edi, edi
        mov     ecx, 6
1:      mov     edx, 0x2829
        call    edx
        mov     edx, 0x246F
        call    edx
        dec     ecx
        jnz     1b
        # the targets' page goes away (not present): only a wrong-path fetch could touch it
        mov     dword ptr [0x22014], 0
        invlpg  [0x405000]
        mov     ecx, 12
2:      invlpg  [0x802000]
        push    ecx
        mov     edx, 0x802826
        call    edx
        add     ebx, ecx
        mov     edx, 0x802470
        call    edx
        add     ebx, eax
        pop     ecx
        mov     eax, ecx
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
