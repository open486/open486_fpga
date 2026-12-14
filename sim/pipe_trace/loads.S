# pipeline timing probe (core 2, +c2cyc): back-to-back independent loads, then dependent ALU on a load
        .intel_syntax noprefix
        .code16
        .text
_start: cli
        xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     dword ptr ds:[0x2000], 5
        mov     dx, 0x80
        mov     al, 1
        out     dx, al
        mov     eax, ds:[0x2000]
        mov     ebx, ds:[0x2000]
        mov     ecx, ds:[0x2000]
        mov     edx, ds:[0x2000]
        mov     esi, ds:[0x2000]
        mov     edi, ds:[0x2000]
        mov     dx, 0x80
        mov     al, 2
        out     dx, al
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      hlt
        jmp     1b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
