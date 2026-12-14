# Core 3 (85 MHz timing, fix 7a: a prefix flag stored per fetch-ring byte): every prefix byte (26 2E 36 3E 64 65 66
# 67 F0 F2 F3 and 0F) alone and in runs of 2-4, each instruction placed at every offset 0..15 of a line (so prefixes
# and opcodes fall on every ring position, across a line end, and instructions end exactly at a line end), then RET.
# LOCK on an allowed instruction (ADD [mem]) and on disallowed ones (MOV, LOCK 66 MOV: #UD, whose handler drops the
# frame and returns to the caller). The code is written at 100000h + 20h * o + o and called; data at [EBX].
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
        lidtd   cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
idtr:   .word   0x7FF
        .long   0x1000
        .code32
udh:    add     esp, 12                         # #UD: drop the frame, back to the caller of the snippet
        inc     dword ptr [0x5F00]
        ret
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     fs, ax
        mov     gs, ax
        mov     esp, 0x7000
        mov     edi, 0x1000
        mov     ecx, 0x200
        xor     eax, eax
        rep     stosd
        mov     eax, OFFSET udh + B
        mov     word ptr [0x1000 + 6 * 8], ax
        mov     word ptr [0x1000 + 6 * 8 + 2], 0x08
        mov     word ptr [0x1000 + 6 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x1000 + 6 * 8 + 6], ax
        mov     edi, 0x5000                     # data
        mov     ecx, 0x400
        mov     eax, 0x13579BDF
1:      stosd
        add     eax, 0x2468ACE1
        loop    1b
        mov     dword ptr [0x5F00], 0
        mov     dword ptr [0x5F04], 0           # checksum
        mov     dword ptr [0x5F08], 0           # offset o
oloop:  mov     dword ptr [0x5F0C], OFFSET ptab + B
ploop:  mov     esi, [0x5F0C]
        movzx   ecx, byte ptr [esi]
        test    ecx, ecx
        jz      onext
        mov     edi, [0x5F08]                   # the snippet at 100000h + 21h * o (offset o in its line)
        imul    edi, edi, 0x21
        add     edi, 0x100000
        mov     [0x5F10], edi
        inc     esi
        rep     movsb
        mov     byte ptr [edi], 0xC3
        mov     eax, [0x5F04]
        mov     ebx, 0x5000
        mov     ecx, 3
        mov     esi, 0x5100
        mov     edi, 0x5200
        mov     edx, [0x5F04]
        call    dword ptr [0x5F10]
        add     eax, [0x5000]
        xor     eax, edx
        add     eax, [0x5F00]
        rol     eax, 1
        mov     [0x5F04], eax
        add     dword ptr [0x5F0C], 9
        jmp     ploop
onext:  inc     dword ptr [0x5F08]
        cmp     dword ptr [0x5F08], 16
        jne     oloop
        mov     esi, [0x5F04]
        mov     edi, [0x5F00]
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
# the snippets: length, then 8 bytes
        .macro  P n, b:vararg
        .byte   \n, \b
        .fill   8 - \n, 1, 0x90
        .endm
ptab:   P 3, 0x26, 0x8B, 0x03                   # es: mov eax, [ebx]
        P 3, 0x2E, 0x8B, 0x03
        P 3, 0x36, 0x8B, 0x03
        P 3, 0x3E, 0x8B, 0x03
        P 3, 0x64, 0x8B, 0x03
        P 3, 0x65, 0x8B, 0x03
        P 4, 0x66, 0x05, 0x34, 0x12             # add ax, 1234h
        P 3, 0x67, 0x8B, 0x07                   # mov eax, [bx]
        P 3, 0xF0, 0x01, 0x03                   # lock add [ebx], eax
        P 2, 0xF2, 0xAE                         # repne scasb
        P 2, 0xF3, 0xA4                         # rep movsb
        P 3, 0x0F, 0xB6, 0xC3                   # movzx eax, bl
        P 4, 0x66, 0x3E, 0x8B, 0x03             # mov ax, ds:[ebx]
        P 5, 0x2E, 0x66, 0x67, 0x8B, 0x07       # mov ax, cs:[bx]
        P 6, 0x26, 0x36, 0x64, 0x66, 0x8B, 0x03
        P 7, 0x3E, 0x26, 0x66, 0x67, 0x2E, 0x8B, 0x07   # four prefixes and a segment override repeated
        P 4, 0xF0, 0x66, 0x01, 0x03             # lock add [ebx], ax
        P 4, 0x66, 0x0F, 0xB6, 0xC3             # movzx ax, bl
        P 4, 0x3E, 0x0F, 0xB6, 0x03             # movzx eax, byte ptr ds:[ebx]
        P 5, 0x66, 0x67, 0x0F, 0xB7, 0x07       # movzx ax, word ptr [bx]
        P 4, 0xF3, 0x66, 0xA5, 0x90             # rep movsw; nop
        P 4, 0x64, 0xF2, 0xAE, 0x90             # repne scasb fs:? (es: scasb; the override ignored); nop
        P 3, 0xF0, 0x8B, 0x03                   # lock mov: #UD
        P 4, 0xF0, 0x66, 0x8B, 0x03             # lock o16 mov: #UD
        P 5, 0x66, 0xF0, 0x3E, 0x01, 0x03       # o16 lock ds: add [ebx], ax
        .byte   0
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
