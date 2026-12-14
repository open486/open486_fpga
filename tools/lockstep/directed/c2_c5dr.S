# Core 2, C5: MOV DRn (store / read back, DR6 / DR7 fixed bits, DR4 / DR5 aliases).
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        mov     eax, 0x12345678
        mov     dr0, eax
        mov     ebx, 0x9abcdef0
        mov     dr1, ebx
        mov     ecx, 0x00000ff0
        mov     dr2, ecx
        mov     edx, 0xffffffff
        mov     dr3, edx
        xor     eax, eax
        mov     dr6, eax
        mov     dr7, eax
        mov     esi, dr0
        mov     edi, dr1
        mov     ebp, dr2
        mov     eax, dr3
        mov     ebx, dr6
        mov     ecx, dr7
        mov     eax, 0x0000000f
        mov     dr6, eax
        mov     edx, dr6
        mov     eax, 0x00000101
        mov     dr7, eax
        mov     esi, dr7
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
