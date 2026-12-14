# Wolf3D's AdLib detection (ID_SD.C: SDL_InitDelay, SDL_Delay, alOut, SDL_DetectAdLib),
# instruction for instruction, on the CPU with our sound card (64 KB test ROM).
# Prints: calibration loop count per 1 ms (max of 3), TimerDelay100, the length of
# SDL_Delay(TimerDelay100) in PIT ticks (0.838 us), status1, status2. Wolf3D finds an
# AdLib when status1 & 0xE0 == 0 and status2 & 0xE0 == 0xC0.
        .intel_syntax noprefix
        .code16
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .set TimerDone, 0x0500
        .set TimerVal,  0x0502
        .set timer,     0x0504
        .set delay100,  0x0506
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        lea     si, msg_start
        call    puts_cs
        # PIC: vectors 08h-0Fh, only IRQ 0
        mov     al, 0x11
        out     0x20, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     word ptr [8*4], offset isr
        mov     word ptr [8*4+2], 0xF000
        # SDL_SetIntsPerSec(1000): 1192030 / 1000 = 1192
        mov     al, 0x36
        out     0x43, al
        mov     al, 0xA8
        out     0x40, al
        mov     al, 0x04
        out     0x40, al
        sti
        mov     word ptr [timer], 0
        mov     si, 3
trial:
        xor     dx, dx
        mov     cx, 0xFFFF
        mov     [TimerDone], cx
startloop:
        or      word ptr [TimerDone], 0
        jnz     startloop
loop1:
        test    word ptr [TimerDone], 1
        jnz     done
        dec     cx
        jnz     loop1
        inc     dx
        jmp     loop1
done:
        mov     ax, 0xFFFF
        sub     ax, [TimerVal]
        cmp     ax, [timer]
        jbe     1f
        mov     [timer], ax
1:      dec     si
        jnz     trial
        cli
        mov     ax, [timer]
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, [timer]             # timer += timer / 2; TimerDelay100 = timer / 10
        mov     bx, ax
        shr     bx, 1
        add     ax, bx
        xor     dx, dx
        mov     bx, 10
        div     bx
        mov     [delay100], ax
        call    hex16
        mov     al, ' '
        call    putc
        # PIT counter 0 free-running (mode 2, 65536) for timing
        mov     al, 0x34
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al

        # ---- SDL_DetectAdLib
        mov     dx, 0x388
        mov     ah, 4
        mov     al, 0x60
        call    alout
        mov     ah, 4
        mov     al, 0x80
        call    alout
        in      al, dx
        mov     bl, al                  # status1
        mov     ah, 2
        mov     al, 0xFF
        call    alout
        mov     ah, 4
        mov     al, 0x21
        call    alout
        call    pit_read
        mov     di, ax
        mov     cx, [delay100]          # SDL_Delay
        jcxz    3f
2:      dec     cx
        jnz     2b
3:      call    pit_read
        mov     dx, 0x388
        in      al, dx
        mov     bh, al                  # status2
        sub     di, ax                  # ticks (the counter counts down)
        mov     ax, di
        call    hex16
        mov     al, ' '
        call    putc
        mov     al, bl
        call    hex8
        mov     al, ' '
        call    putc
        mov     al, bh
        call    hex8
        mov     al, 10
        call    putc
        and     bl, 0xE0
        and     bh, 0xE0
        cmp     bl, 0
        jne     fail
        cmp     bh, 0xC0
        jne     fail
        lea     si, msg_pass
        call    puts_cs
        xor     al, al
        jmp     exit
fail:   lea     si, msg_fail
        call    puts_cs
        mov     al, 1
exit:   mov     dx, SIM_PORT
        out     dx, al
        hlt
        jmp     exit

pit_read:                               # AX = counter 0 (latched)
        push    dx
        xor     al, al
        out     0x43, al
        in      al, 0x40
        mov     ah, al
        in      al, 0x40
        xchg    al, ah
        pop     dx
        ret

alout:                                  # Wolf3D's alOut(n = AH, b = AL), DX = 0x388
        push    cx
        pushf
        cli
        xchg    al, ah
        out     dx, al
        in      al, dx
        in      al, dx
        in      al, dx
        in      al, dx
        in      al, dx
        in      al, dx
        inc     dx
        xchg    al, ah
        out     dx, al
        popf
        dec     dx
        mov     cx, 35
1:      in      al, dx
        loop    1b
        pop     cx
        ret

isr:                                    # SDL_TimingService
        push    ax
        mov     ss:[TimerVal], cx
        inc     word ptr ss:[TimerDone]
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret

hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        shr     al, 4
        call    hex4
        pop     ax
hex4:   push    ax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      call    putc
        pop     ax
        ret
putc:   push    dx
        mov     dx, DBG_PORT
        out     dx, al
        pop     dx
        ret
puts_cs:
        push    ax
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        call    putc
        jmp     1b
2:      pop     ax
        ret

msg_start: .asciz "Wolf3D AdLib detection: timer delay100 ticks status1 status2\n"
msg_pass:  .asciz "PASS\n"
msg_fail:  .asciz "FAIL\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
