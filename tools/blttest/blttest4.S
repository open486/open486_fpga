# BLTTEST4.COM: which IN hangs in a Windows DOS box. Each step prints its name first, then the value read.
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: mov     dx, offset m1
        call    say
        mov     dx, 0x2A0
        in      al, dx
        movzx   eax, al
        call    val
        mov     dx, offset m2
        call    say
        mov     dx, 0x2A0
        in      ax, dx
        movzx   eax, ax
        call    val
        mov     dx, offset m3
        call    say
        mov     dx, 0x2A0
        in      eax, dx
        call    val
        mov     dx, offset m4
        call    say
        mov     dx, 0x2C0
        in      eax, dx
        call    val
        mov     dx, offset m5
        call    say
        mov     dx, 0x2C0
        in      al, dx
        movzx   eax, al
        call    val
        mov     ax, 0x4C00
        int     0x21
say:    mov     ah, 9
        int     0x21
        ret
val:    mov     cx, 8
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
        mov     dx, offset nl
        mov     ah, 9
        int     0x21
        ret
m1:     .ascii  "1 IN AL,  2A0h: $"
m2:     .ascii  "2 IN AX,  2A0h: $"
m3:     .ascii  "3 IN EAX, 2A0h: $"
m4:     .ascii  "4 IN EAX, 2C0h: $"
m5:     .ascii  "5 IN AL,  2C0h: $"
nl:     .ascii  "\r\n$"
