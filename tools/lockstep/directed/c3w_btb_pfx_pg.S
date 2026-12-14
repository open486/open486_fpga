# Core 3 (winfix): Windows 95 "VXDLDR: Windows protection error". A BTB entry (tag = linear bits 22:4) trained by a
# real-mode jz ending at linear 2849h (target 289Dh) marked the 64h PREFIX of the VMM's `mov eax, fs:[esi-0Ch]` at
# C0002849h. D1 took the prefix, the opcode byte came from the predicted target (D1's EIP from the target queue); D2
# saw the bad prediction and restarted at d2_pos - d2_pc = target - 1 (289Ch) instead of the prefix, a restart nothing
# checks: the core ran low memory as VMM code (#PF CR2 2EE80008). Here: jz ending at 2849h -> 289Ch trained, then B at
# 802840h (66 64 8B 46 F8; 66 89 45 28; 64 8B 46 F4; C3) whose prefix at 802849h has the same bits 22:0.
# This variant: paging on, the target page not in the TLB (INVLPG before each call): the fetch stops at a page
# marker right after the marked prefix - D1's C_PFC at the target must not happen (a bad prediction at the prefix).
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
        # page directory 20000h: PDE 0 -> 21000h (0-4 MB), PDE 2 -> 22000h (8-12 MB), identity
        mov     edi, 0x20000
        mov     ecx, 3072
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20008], 0x22003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 1024
3:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     3b
        mov     edi, 0x22000
        mov     eax, 0x800003
        mov     ecx, 1024
4:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     4b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     5f
5:
        # training code at 2845h: 39 C0 (cmp eax, eax); 74 53 (jz 289Ch); 289Ch: EB 02 (jmp 28A0h); 28A0h: C3
        mov     dword ptr [0x2845], 0x7490C039
        mov     byte ptr [0x2849], 0x52
        mov     word ptr [0x289C], 0x02EB
        mov     byte ptr [0x28A0], 0xC3
        # B at 802840h: 66 64 8B 46 F8 (mov ax, fs:[esi-8]); 66 89 45 28 (mov [ebp+28h], ax); B8 11 11 11 11; C3
        mov     dword ptr [0x802840], 0x468B6466
        mov     byte ptr [0x802844], 0xF8
        mov     dword ptr [0x802845], 0x28458966
        mov     dword ptr [0x802849], 0xF4468B64
        mov     byte ptr [0x80284D], 0xC3
        mov     ax, 0x10
        mov     fs, ax
        mov     esi, 0x30000
        mov     ebp, 0x30000
        xor     ebx, ebx
        xor     edi, edi
        mov     ecx, 6
1:      mov     edx, 0x2845
        call    edx
        dec     ecx
        jnz     1b
        # the wrong path changed: 289Ch: B8 02 00 00 00 (mov eax, 2: the trained mark at 289Dh is inside it); C3
        mov     dword ptr [0x289C], 0x000002B8
        mov     word ptr [0x28A0], 0xC300
        mov     ecx, 12
2:      mov     ax, cx
        invlpg  [0x2800]
        mov     edx, 0x802840
        call    edx
        add     edi, eax
        add     edi, [ebp+0x28]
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
