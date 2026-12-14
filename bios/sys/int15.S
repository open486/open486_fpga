# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# INT 15h system services and INT 74h (PS/2 mouse, IRQ 12).

int15:
        cmp     ah, 0x4F                # keyboard intercept: keep the key (CF = 1), fast path
        jne     1f
        stc
        retf    2
1:      sti
        cld
        INT_ENTER
        push    0x40
        pop     ds
        EBDA_SEG fs
        .if LOG
        push    ax
        mov     al, 0x15
        call    log_call
        pop     ax
        .endif
        and     word ptr [bp + F_FL], 0xFFFE
        cmp     ah, 0x24
        je      s_a20
        cmp     ah, 0x83
        je      s_event_wait
        cmp     ah, 0x86
        je      s_wait
        cmp     ah, 0x87
        je      s_block_move
        cmp     ah, 0x88
        je      s_ext_mem
        cmp     ah, 0x80                # device open / close / process end
        jb      1f
        cmp     ah, 0x82
        jbe     s_ok
1:      cmp     ah, 0x84                # joystick
        je      s_joy
        cmp     ah, 0x85                # SysReq
        je      s_ok
        cmp     ah, 0x90                # device busy / interrupt complete
        je      s_ok
        cmp     ah, 0x91
        je      s_ok
        cmp     ah, 0xC0
        je      s_config
        cmp     ah, 0xC1
        je      s_ebda
        cmp     ah, 0xC2
        je      s_mouse
        cmp     ax, 0xE801
        je      s_e801
        cmp     ax, 0xE820
        je      s_e820
s_unsupported:
        mov     byte ptr [bp + F_AH], 0x86
s_err:  or      word ptr [bp + F_FL], 1
        jmp     s_out
s_ok:   mov     byte ptr [bp + F_AH], 0
s_out:  INT_LEAVE

# ---------------------------------------------------------------- A20 (port 92h; always on on the board)
s_a20:
        cmp     al, 0x03
        ja      s_unsupported
        je      3f
        cmp     al, 0x02
        je      2f
        in      al, 0x92
        and     al, 0xFE
        and     al, 0xFD
        test    byte ptr [bp + F_AL], 1
        jz      1f
        or      al, 0x02
1:      out     0x92, al
        jmp     s_ok
2:      in      al, 0x92                # status
        shr     al, 1
        and     al, 1
        mov     [bp + F_AL], al
        jmp     s_ok
3:      mov     word ptr [bp + F_BX], 0x0002    # supported through port 92h
        jmp     s_ok

# ---------------------------------------------------------------- memory size
# ---------------------------------------------------------------- 84h: joystick (game port 201h)
# DX = 0: AL bits 4-7 = the four buttons (0 = pressed). DX = 1: AX, BX = joystick A X / Y, CX, DX = joystick
# B X / Y: loop counts until each one-shot ends after a write to 201h, 0 for an absent stick (no end
# within the time-out).
s_joy:
        mov     ax, [bp + F_DX]
        mov     dx, 0x201
        cmp     ax, 1
        ja      s_unsupported
        je      1f
        in      al, dx
        and     al, 0xF0
        mov     [bp + F_AL], al
        jmp     s_out
1:      xor     cx, cx
        mov     [bp + F_AX], cx
        mov     [bp + F_BX], cx
        mov     [bp + F_CX], cx
        mov     [bp + F_DX], cx
        mov     ah, 0x0F                # axes still running
        cli
        out     dx, al
8:      in      al, dx                  # until the write has fired the one-shots (an I/O write can land late)
        test    al, 0x0F
        jnz     2f
        inc     cx
        cmp     cx, 1000
        jb      8b
        jmp     6f                      # no one-shot ever started: report no sticks
2:      inc     cx
        cmp     cx, 20000               # time-out (several ms on the board)
        jae     6f
        in      al, dx
        not     al
        and     al, ah                  # the axes that just ended
        jz      2b
        xor     ah, al
        test    al, 1
        jz      3f
        mov     [bp + F_AX], cx
3:      test    al, 2
        jz      4f
        mov     [bp + F_BX], cx
4:      test    al, 4
        jz      5f
        mov     [bp + F_CX], cx
5:      test    al, 8
        jz      7f
        mov     [bp + F_DX], cx
7:      test    ah, ah
        jnz     2b
6:      sti
        jmp     s_out

s_ext_mem:                              # 88h: AX = KB above 1 MB (up to 63 MB)
        mov     eax, fs:[E_EXTKB]
        cmp     eax, 0xFC00
        jbe     1f
        mov     eax, 0xFC00
1:      mov     [bp + F_AX], ax
        jmp     s_out

s_e801:                                 # AX = CX = KB 1-16 MB, BX = DX = 64 KB blocks above 16 MB
        mov     eax, fs:[E_EXTKB]
        mov     ebx, eax
        cmp     eax, 15 * 1024
        jbe     1f
        mov     eax, 15 * 1024
1:      mov     [bp + F_AX], ax
        mov     [bp + F_CX], ax
        sub     ebx, eax
        shr     ebx, 6
        mov     [bp + F_BX], bx
        mov     [bp + F_DX], bx
        jmp     s_out

# E820h: EBX = continuation, ES:DI = 20-byte buffer, ECX >= 20, EDX = 'SMAP'
s_e820:
        cmp     edx, 0x534D4150
        jne     s_unsupported
        cmp     ebx, 3
        ja      s_err_86
        mov     es, [bp + F_ES]
        mov     di, [bp + F_DI]
        imul    si, bx, 20
        lea     si, [e820_table + si]
        push    ds
        push    cs
        pop     ds
        mov     cx, 10
        rep movsw
        pop     ds
        mov     di, [bp + F_DI]
        cmp     bx, 3                   # the RAM above 1 MB: its length from CMOS
        jne     1f
        mov     eax, fs:[E_EXTKB]
        shl     eax, 10
        mov     es:[di + 8], eax
1:      inc     bx
        cmp     bx, 4
        jb      2f
        xor     bx, bx                  # the last entry: EBX = 0
2:      movzx   ebx, bx
        mov     [bp + F_BX], ebx
        mov     dword ptr [bp + F_AX], 0x534D4150
        mov     dword ptr [bp + F_CX], 20
        jmp     s_out
s_err_86:
        mov     byte ptr [bp + F_AH], 0x86
        jmp     s_err

        .section .rodata
        .p2align 2
e820_table:                             # base, length, type
        .quad   0x00000000, 0x0009FC00
        .long   1
        .quad   0x0009FC00, 0x00000400
        .long   2
        .quad   0x000E0000, 0x00020000
        .long   2
        .quad   0x00100000, 0x00000000  # (length filled in)
        .long   1
        .text

# ---------------------------------------------------------------- C0h / C1h
s_config:                               # ES:BX = configuration table
        mov     word ptr [bp + F_ES], 0xF000
        mov     word ptr [bp + F_BX], offset config_table
        jmp     s_ok
s_ebda:
        push    ax
        mov     ax, ds:[B_EBDA]                 # (the current one: MS-DOS 7 moves it)
        mov     [bp + F_ES], ax
        pop     ax
        jmp     s_ok

# ---------------------------------------------------------------- 83h / 86h: RTC periodic waits
# 86h: wait CX:DX microseconds. 83h AL = 0: set ES:BX flag bit 7 after CX:DX us; AL = 1: cancel.
s_wait:
        test    byte ptr ds:[B_WAITACT], 1
        jnz     s_busy
        mov     word ptr ds:[B_WAITPTR], B_WAITACT
        mov     word ptr ds:[B_WAITPTR + 2], 0x40
        call    wait_start
1:      test    byte ptr ds:[B_WAITACT], 0x80
        jnz     2f
        hlt
        jmp     1b
2:      mov     byte ptr ds:[B_WAITACT], 0
        jmp     s_ok
s_event_wait:
        cmp     al, 1
        je      2f
        test    byte ptr ds:[B_WAITACT], 1
        jnz     s_busy
        mov     ax, [bp + F_BX]
        mov     ds:[B_WAITPTR], ax
        mov     ax, [bp + F_ES]
        mov     ds:[B_WAITPTR + 2], ax
        call    wait_start
        jmp     s_ok
2:      mov     byte ptr ds:[B_WAITACT], 0
        mov     al, 0x0B
        call    cmos_read
        and     al, 0xBF
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
        jmp     s_ok
s_busy: mov     byte ptr [bp + F_AH], 0x83
        jmp     s_err

wait_start:                             # CX:DX = microseconds
        cli
        mov     ds:[B_WAITCNT], dx
        mov     ds:[B_WAITCNT + 2], cx
        mov     byte ptr ds:[B_WAITACT], 1
        mov     al, 0x0B                # periodic interrupt on (1024 Hz)
        call    cmos_read
        or      al, 0x40
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
        in      al, 0xA1                # IRQ 8
        and     al, 0xFE
        out     0xA1, al
        sti
        ret

# ---------------------------------------------------------------- 87h: block move
# ES:SI = GDT (6 descriptors: 0, GDT, source, destination, BIOS CS, BIOS SS), CX = words.
s_block_move:
        cli
        mov     es, [bp + F_ES]
        mov     di, [bp + F_SI]
        mov     cx, [bp + F_CX]
        cmp     cx, 0x8000
        ja      9f
        movzx   eax, word ptr [bp + F_ES]       # descriptor 1: the GDT itself
        shl     eax, 4
        movzx   ebx, di
        add     eax, ebx
        mov     word ptr es:[di + 0x08], 0x2F
        mov     es:[di + 0x0A], eax
        mov     byte ptr es:[di + 0x0D], 0x93
        mov     word ptr es:[di + 0x0E], 0
        mov     word ptr es:[di + 0x20], 0xFFFF         # descriptor 4: CS = F0000h
        mov     dword ptr es:[di + 0x22], 0x9B0F0000
        mov     word ptr es:[di + 0x26], 0
        mov     word ptr es:[di + 0x28], 0xFFFF         # descriptor 5: SS
        mov     bx, ss
        movzx   ebx, bx
        shl     ebx, 4
        mov     es:[di + 0x2A], ebx
        mov     byte ptr es:[di + 0x2D], 0x93
        mov     word ptr es:[di + 0x2E], 0
        in      al, 0x92                # A20 on
        or      al, 0x02
        and     al, 0xFE
        out     0x92, al
        push    ds
        push    es
        push    ss
        sub     sp, 6                   # pseudo descriptor for LGDT
        mov     bx, sp
        mov     word ptr ss:[bx], 0x2F
        movzx   eax, word ptr [bp + F_ES]       # (EAX was used since: GDT base again)
        shl     eax, 4
        movzx   edx, word ptr [bp + F_SI]
        add     eax, edx
        mov     ss:[bx + 2], eax
        lgdt    ss:[bx]
        add     sp, 6
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x20, offset 1f
1:      mov     ax, 0x28
        mov     ss, ax
        mov     ax, 0x10
        mov     ds, ax
        mov     ax, 0x18
        mov     es, ax
        xor     si, si
        xor     di, di
        cld
        rep movsw
        mov     ax, 0x28                # back to real mode (64 KB limits already)
        mov     ds, ax
        mov     es, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, offset 2f
2:      pop     ss
        pop     es
        pop     ds
        sti
        mov     byte ptr [bp + F_AH], 0
        jmp     s_out
9:      sti
        mov     byte ptr [bp + F_AH], 0x01
        jmp     s_err

# ---------------------------------------------------------------- C2h: PS/2 mouse
s_mouse:
        cmp     al, 0x07
        ja      m_bad_fn
        cmp     al, 0x07
        je      m_handler
        cmp     al, 0x05
        je      m_init
        test    word ptr ds:[B_EQUIP], 0x0004
        jz      m_no_dev
        call    m_quiet                 # IRQs of the controller off while we poll
        movzx   si, al
        shl     si, 1
        jmp     word ptr cs:[m_table + si]
m_done: call    m_restore
        jmp     s_ok
m_fail: call    m_restore
        mov     byte ptr [bp + F_AH], 0x03      # interface error
        jmp     s_err
m_bad_fn:
        mov     byte ptr [bp + F_AH], 0x01
        jmp     s_err
m_bad_in:
        mov     byte ptr [bp + F_AH], 0x02
        jmp     s_err
m_no_dev:
        mov     byte ptr [bp + F_AH], 0x05      # no far call installed / no device
        jmp     s_err

m_enable:                               # 00h: BH = 0 disable, 1 enable
        test    bh, bh
        jz      1f
        test    byte ptr fs:[E_MFLAGS], 0x80
        jz      3f
        mov     al, 0xF4
        call    mouse_send
        jc      m_fail
        or      byte ptr fs:[E_MFLAGS], 0x40
        mov     byte ptr fs:[E_MINDEX], 0
        call    m_restore
        in      al, 0xA1                # IRQ 12
        and     al, 0xEF
        out     0xA1, al
        jmp     s_ok
1:      mov     al, 0xF5
        call    mouse_send
        and     byte ptr fs:[E_MFLAGS], 0xBF
        jmp     m_done
3:      call    m_restore
        jmp     m_no_dev

m_reset:                                # 01h: BH = ID, BL = AAh
        mov     al, 0xFF
        call    mouse_send
        jc      m_fail
        call    kbc_read
        jc      m_fail
        mov     [bp + F_BL], al
        call    kbc_read
        mov     [bp + F_BH], al
        and     byte ptr fs:[E_MFLAGS], 0xBF
        mov     byte ptr fs:[E_MINDEX], 0
        jmp     m_done

m_rate:                                 # 02h: BH = 0..6 -> 10..200 samples/s
        cmp     bh, 6
        ja      9f
        movzx   si, bh
        mov     al, 0xF3
        call    mouse_send
        jc      m_fail
        mov     al, cs:[m_rates + si]
        call    mouse_send
        jc      m_fail
        jmp     m_done
9:      call    m_restore
        jmp     m_bad_in

m_res:                                  # 03h: BH = 0..3
        cmp     bh, 3
        ja      9b
        mov     al, 0xE8
        call    mouse_send
        jc      m_fail
        mov     al, bh
        call    mouse_send
        jc      m_fail
        jmp     m_done

m_type:                                 # 04h: BH = device ID
        mov     al, 0xF2
        call    mouse_send
        jc      m_fail
        call    kbc_read
        jc      m_fail
        mov     [bp + F_BH], al
        jmp     m_done

m_init:                                 # 05h: BH = packet size (1-8)
        dec     bh
        cmp     bh, 7
        ja      m_bad_in
        and     byte ptr fs:[E_MFLAGS], 0xB8    # disabled, size
        or      fs:[E_MFLAGS], bh
        mov     byte ptr fs:[E_MINDEX], 0
        test    word ptr ds:[B_EQUIP], 0x0004
        jz      m_no_dev
        jmp     s_ok

m_status:                               # 06h: BH = 0 status, 1 scaling 1:1, 2 scaling 2:1
        cmp     bh, 2
        ja      9b
        mov     al, 0xE6
        cmp     bh, 1
        je      1f
        mov     al, 0xE7
        cmp     bh, 2
        je      1f
        mov     al, 0xE9
        call    mouse_send
        jc      m_fail
        call    kbc_read
        mov     [bp + F_BL], al
        call    kbc_read
        mov     [bp + F_CL], al
        call    kbc_read
        mov     [bp + F_DL], al
        jmp     m_done
1:      call    mouse_send
        jc      m_fail
        jmp     m_done

m_handler:                              # 07h: ES:BX = far handler (0:0 removes it)
        mov     ax, [bp + F_BX]
        mov     fs:[E_MHANDLER], ax
        mov     ax, [bp + F_ES]
        mov     fs:[E_MHANDLER + 2], ax
        or      ax, [bp + F_BX]
        and     byte ptr fs:[E_MFLAGS], 0x7F
        jz      1f
        or      byte ptr fs:[E_MFLAGS], 0x80
1:      jmp     s_ok

# controller: keyboard and mouse IRQs off, mouse port on (polling); m_restore undoes it
m_quiet:
        push    ax
        mov     al, 0x64
        call    kbc_set_cmdbyte
        mov     al, 0xA8
        call    kbc_cmd
        pop     ax
        ret
m_restore:
        push    ax
        call    kbc_flush
        push    bx
        mov     bl, 0x65                # keyboard IRQ on
        test    byte ptr fs:[E_MFLAGS], 0x40
        jz      1f
        mov     bl, 0x47                # + mouse IRQ, mouse port on
1:      mov     al, bl
        call    kbc_set_cmdbyte
        test    bl, 0x02
        pop     bx
        jnz     2f
        mov     al, 0xA7
        call    kbc_cmd
2:      pop     ax
        ret

        .section .rodata
m_table:
        .word   m_enable, m_reset, m_rate, m_res, m_type, m_init, m_status
m_rates:
        .byte   10, 20, 40, 60, 80, 100, 200
        .text

# ---------------------------------------------------------------- INT 74h (IRQ 12)
int74:
        push    ds
        push    es                      # (the driver's handler may change ES: Wolf3D's writes went astray)
        pushad                          # (and 32-bit registers - the callback is the mouse driver's code)
        EBDA_SEG ds
        in      al, P_KBDATA
        movzx   bx, byte ptr ds:[E_MINDEX]
        test    bx, bx                  # the first byte has bit 3 set: resynchronize
        jnz     1f
        test    al, 0x08
        jz      9f
1:      mov     ds:[E_MDATA + bx], al
        inc     bx
        mov     ds:[E_MINDEX], bl
        mov     cl, ds:[E_MFLAGS]
        and     cl, 0x07
        inc     cl
        cmp     bl, cl
        jb      9f
        mov     byte ptr ds:[E_MINDEX], 0
        mov     al, ds:[E_MFLAGS]
        and     al, 0xC0
        cmp     al, 0xC0                # installed and enabled
        jne     9f
        movzx   ax, byte ptr ds:[E_MDATA]       # status, X, Y, 0 (pushed in this order)
        push    ax
        movzx   ax, byte ptr ds:[E_MDATA + 1]
        push    ax
        movzx   ax, byte ptr ds:[E_MDATA + 2]
        push    ax
        push    0
        sti
        call    dword ptr ds:[E_MHANDLER]
        cli
        add     sp, 8
9:      mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        popad
        pop     es
        pop     ds
        iret
