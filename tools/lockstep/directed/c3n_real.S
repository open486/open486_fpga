# Core 3 (new) step 2, real mode: INT n / INT3 / IRET (real-mode vector table), far CALL / JMP / RETF (direct, memory, 16 / 32), LDS / LES / LSS, POP / MOV Sreg, 16-bit strings and address wrap, LEA with 16-bit addresses, ENTER / LEAVE, PUSHA / POPA, XLAT.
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
        mov     ds, ax
        # IVT: vectors 0x40 -> h40, 0x41 -> h41, 3 -> h03
        mov     word ptr ds:[0x100], OFFSET h40
        mov     word ptr ds:[0x102], 0xF000
        mov     word ptr ds:[0x104], OFFSET h41
        mov     word ptr ds:[0x106], 0xF000
        mov     word ptr ds:[0x0c], OFFSET h03
        mov     word ptr ds:[0x0e], 0xF000
        mov     ax, 0x1000
        mov     ds, ax
        mov     es, ax
        mov     ax, 5
        int     0x40
        int     0x41
        int3
        stc
        int     0x40
        pushf
        pop     bx
        # far call / jmp / ret
        call    0xF000:fr1
        call    dword ptr cs:[fptr]
        lcall   cs:[fptr]
        ljmp    0xF000:1f
        hlt
1:      ljmp    cs:[fptr2]
        hlt
2:      .byte   0x66, 0x9a
        .long   fr32
        .word   0xF000
        # segment loads
        mov     word ptr ds:[0x10], 0x1234
        mov     word ptr ds:[0x12], 0x2000
        lds     si, ds:[0x10]
        mov     ax, ds
        mov     bx, 0x1000
        mov     ds, bx
        les     di, ds:[0x10]
        mov     cx, es
        lss     sp, cs:[stkp]
        push    ax
        pop     dx
        push    ds
        pop     es
        mov     ax, 0
        push    ax
        pop     ss
        mov     sp, 0x7000
        mov     ax, 0x1000
        push    ax
        pop     fs
        mov     ax, fs
        mov     word ptr ds:[0x20], 0x3000
        mov     gs, ds:[0x20]
        mov     ax, gs
        # 16-bit strings and addressing
        mov     ax, 0x1000
        mov     es, ax
        mov     si, 0x0
        mov     di, 0x200
        mov     word ptr ds:[0], 0x1111
        mov     word ptr ds:[2], 0x2222
        mov     cx, 4
        rep movsw
        mov     ax, es:[0x202]
        mov     di, 0xfffe
        mov     cx, 3
        mov     ax, 0xabcd
        rep stosw
        mov     bx, es:[0]
        mov     bp, 0x6000
        mov     word ptr [bp+si], 0x55
        mov     ax, [bp+si]
        mov     bx, 0xffff
        mov     si, 2
        mov     ax, [bx+si]
        lea     ax, [bx+si+0x10]
        lea     eax, [bx+si+0x10]
        .byte 0x67
        lea     eax, [ebx+esi*2]
        # enter / leave 16-bit, pusha
        mov     bp, 0x6800
        enter   6, 2
        mov     ax, [bp-2]
        leave
        pusha
        popa
        pushad
        popad
        xlatb
        mov     al, 0x34
        out     0x80, al
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
h40:    add     ax, 0x1111
        iret
h41:    push    bp
        mov     bp, sp
        or      word ptr [bp+6], 1
        pop     bp
        iret
h03:    xor     ax, 0x2222
        iret
fr1:    inc     ax
        retf
fr2:    add     ax, 2
        retf    0
fr32:   add     ax, 3
        .byte   0x66
        retf
        .p2align 2
fptr:   .word   OFFSET fr2, 0xF000
fptr2:  .word   OFFSET 2b, 0xF000
stkp:   .word   0x6f00, 0
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
