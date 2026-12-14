# BLTTEST3.COM: the blitter from a DOS box under Windows (V86 mode, ports only - the screen is not touched).
# Reads the ID / STATUS, then runs fills into video memory above 1 MB (offscreen in 640x480 / 800x600 modes:
# 100000h-1FFFFFh) and polls until done (at most 4M polls). Prints: the ID read, then per fill the polls (or
# FFFFFFFF = timed out) and the last status.
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: mov     dx, offset msg_id
        mov     ah, 9
        int     0x21
        mov     dx, 0x2A0
        in      eax, dx
        call    hex32
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        mov     si, offset sizes
1:      mov     eax, [si]
        test    eax, eax
        jz      9f
        mov     dx, 0x2A4               # DST 100000h
        push    eax
        mov     eax, 0x100000
        out     dx, eax
        mov     dx, 0x2AC               # PITCH 1280
        mov     eax, 1280
        out     dx, eax
        pop     eax
        mov     dx, 0x2B0               # SIZE
        out     dx, eax
        mov     dx, 0x2B4
        mov     eax, 0x1234
        out     dx, eax
        mov     dx, 0x2A0
        mov     eax, 5
        out     dx, eax
        xor     ecx, ecx
2:      in      eax, dx
        inc     ecx
        test    al, 1
        jz      3f
        cmp     ecx, 0x00400000
        jb      2b
        mov     ecx, 0xFFFFFFFF
3:      push    eax
        mov     eax, [si]
        call    hex32
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        mov     eax, ecx
        call    hex32
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        pop     eax
        call    hex32
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        add     si, 4
        jmp     1b
9:      mov     ax, 0x4C00
        int     0x21
hex32:  mov     cx, 8
1:      rol     eax, 4
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dl, al
        mov     ah, 2
        int     0x21
        pop     eax
        loop    1b
        ret
        .p2align 2
sizes:  .long   0x00010001, 0x00010010, 0x00100100, 0x01000280, 0x02000280, 0
msg_id: .ascii  "BLTTEST3 (Windows DOS box): ID/STATUS $"
msg_nl: .ascii  "\r\n$"
