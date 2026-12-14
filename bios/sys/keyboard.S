# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# INT 09h (IRQ 1, scan code set 1 from the 8042's translation) and INT 16h.

# ---------------------------------------------------------------- INT 09h
int09:
        push    ds
        push    es
        pusha
        push    0x40
        pop     ds
        in      al, P_KBDATA
        cmp     al, 0xFA                # ACK / resend / overrun / error: not keys
        je      kb_done
        cmp     al, 0xFE
        je      kb_done
        cmp     al, 0xFF
        je      kb_done
        test    al, al
        jz      kb_done
        sti
        mov     ah, 0x4F                # INT 15h AH=4Fh: CF clear = ignore the key
        stc
        int     0x15
        jnc     kb_done
        cli
        cmp     al, 0xE0
        jne     1f
        or      byte ptr ds:[B_KBF3], 0x02
        jmp     kb_done
1:      cmp     al, 0xE1                # Pause: E1 1D 45 E1 9D C5
        jne     1f
        or      byte ptr ds:[B_KBF3], 0x01
        jmp     kb_done
1:      test    byte ptr ds:[B_KBF3], 0x01
        jz      kb_key
        cmp     al, 0x45                # (the 1D / 9D of the sequence are not Ctrl)
        je      1f
        cmp     al, 0xC5
        jne     kb_done
        and     byte ptr ds:[B_KBF3], 0xFE
        jmp     kb_done
1:      and     byte ptr ds:[B_KBF3], 0xFE
        test    byte ptr ds:[B_KBF0], 0x04      # Ctrl+Pause = Ctrl+Break
        jnz     kb_break
        or      byte ptr ds:[B_KBF1], 0x08      # pause: wait here for the next key
        call    kb_eoi
        sti
2:      test    byte ptr ds:[B_KBF1], 0x08
        jnz     2b
        jmp     kb_ret

kb_key: mov     bl, al
        and     bl, 0x7F                # BL = make code
        mov     bh, al                  # BH bit 7 = break
        mov     cl, ds:[B_KBF3]
        and     byte ptr ds:[B_KBF3], 0xFD      # the E0 flag covers one code
        and     cl, 0x02                # CL = E0 prefix seen
        test    byte ptr ds:[B_KBF1], 0x08      # any key ends a pause
        jz      1f
        test    bh, 0x80
        jnz     1f
        and     byte ptr ds:[B_KBF1], 0xF7
        jmp     kb_done
1:      # ---- modifiers
        cmp     bl, 0x2A
        je      kb_lshift
        cmp     bl, 0x36
        je      kb_rshift
        cmp     bl, 0x1D
        je      kb_ctrl
        cmp     bl, 0x38
        je      kb_alt
        cmp     bl, 0x3A
        je      kb_caps
        cmp     bl, 0x45
        je      kb_num
        cmp     bl, 0x46
        je      kb_scroll
        test    bh, 0x80                # other break codes: nothing
        jnz     kb_done
        jmp     kb_make

kb_lshift:
        mov     al, 0x02
        jmp     kb_shift
kb_rshift:
        mov     al, 0x01
kb_shift:
        test    cl, cl                  # E0 2A / E0 36: fake shifts around grey keys
        jnz     kb_done
        test    bh, 0x80
        jnz     1f
        or      ds:[B_KBF0], al
        jmp     kb_done
1:      not     al
        and     ds:[B_KBF0], al
        jmp     kb_done

kb_ctrl:
        mov     al, 0x01                # left: 40:18 bit 0; right: 40:96 bit 2
        lea     si, [B_KBF1]
        test    cl, cl
        jz      1f
        mov     al, 0x04
        lea     si, [B_KBF3]
1:      test    bh, 0x80
        jnz     2f
        or      [si], al
        or      byte ptr ds:[B_KBF0], 0x04
        jmp     kb_done
2:      not     al
        and     [si], al
        call    kb_ctrlalt_state
        jmp     kb_done

kb_alt:
        mov     al, 0x02                # left: 40:18 bit 1; right: 40:96 bit 3
        lea     si, [B_KBF1]
        test    cl, cl
        jz      1f
        mov     al, 0x08
        lea     si, [B_KBF3]
1:      test    bh, 0x80
        jnz     2f
        or      [si], al
        or      byte ptr ds:[B_KBF0], 0x08
        jmp     kb_done
2:      not     al
        and     [si], al
        call    kb_ctrlalt_state
        test    byte ptr ds:[B_KBF0], 0x08      # last Alt up: an Alt+keypad number?
        jnz     kb_done
        mov     al, ds:[B_ALTNUM]
        mov     byte ptr ds:[B_ALTNUM], 0
        test    al, al
        jz      kb_done
        xor     ah, ah
        jmp     kb_store

# 40:17 bits 2 / 3 from the left and right flags
kb_ctrlalt_state:
        and     byte ptr ds:[B_KBF0], 0xF3
        mov     al, ds:[B_KBF1]
        and     al, 0x03
        mov     ah, ds:[B_KBF3]
        shr     ah, 2
        and     ah, 0x03
        or      al, ah                  # bit 0 ctrl, bit 1 alt
        shl     al, 2
        or      ds:[B_KBF0], al
        ret

# lock keys: toggle on make (not while held), held flag in 40:18
kb_caps:
        mov     al, 0x40
        jmp     kb_lock
kb_num:
        test    byte ptr ds:[B_KBF0], 0x04      # Ctrl+NumLock: pause (old keyboards)
        jz      1f
        test    cl, cl
        jnz     1f
        jmp     kb_done
1:      mov     al, 0x20
        jmp     kb_lock
kb_scroll:
        test    cl, cl                  # E0 46 = Ctrl+Break
        jnz     1f
        test    byte ptr ds:[B_KBF0], 0x04
        jz      2f
1:      test    bh, 0x80
        jnz     kb_done
        jmp     kb_break
2:      mov     al, 0x10
kb_lock:
        test    bh, 0x80
        jnz     1f
        test    ds:[B_KBF1], al
        jnz     kb_done
        or      ds:[B_KBF1], al
        xor     ds:[B_KBF0], al
        jmp     kb_done
1:      not     al
        and     ds:[B_KBF1], al
        jmp     kb_done

kb_break:                               # Ctrl+Break: empty the buffer, INT 1Bh, store 0000h
        mov     ax, ds:[B_KBSTART]
        mov     ds:[B_KBHEAD], ax
        mov     ds:[B_KBTAIL], ax
        or      byte ptr ds:[B_BREAK], 0x80
        call    kb_eoi
        sti
        int     0x1B
        cli
        xor     ax, ax
        call    kb_put
        jmp     kb_ret

# ---- a make code that is not a modifier
kb_make:
        mov     al, ds:[B_KBF0]
        # Ctrl+Alt+Del: warm boot (a full hardware reset, post.S)
        cmp     bl, 0x53
        jne     1f
        mov     ah, al
        and     ah, 0x0C
        cmp     ah, 0x0C
        jne     1f
        mov     word ptr ds:[B_RESET], 0x1234
        ljmp    0xF000, 0xE05B
1:      # SysReq (Alt+PrtSc = 54h): INT 15h AH=85h
        cmp     bl, 0x54
        jne     1f
        mov     ax, 0x8500
        int     0x15
        jmp     kb_done
1:      # Print Screen: E0 37 (or 37 with shift on old keyboards)
        cmp     bl, 0x37
        jne     1f
        test    cl, cl
        jz      1f
        test    al, 0x0C
        jnz     1f
        call    kb_eoi
        sti
        int     0x05
        jmp     kb_ret
1:      # Insert toggles 40:17 bit 7 (not with Alt / Ctrl; keypad 0 with NumLock is a digit)
        cmp     bl, 0x52
        jne     1f
        test    al, 0x0C
        jnz     1f
        test    cl, cl
        jnz     2f
        mov     ah, al
        and     ah, 0x23                # num xor shift: digit 0
        test    ah, 0x20
        jz      3f
        test    ah, 0x03
        jz      1f
        jmp     2f
3:      test    ah, 0x03
        jnz     1f
2:      xor     byte ptr ds:[B_KBF0], 0x80
1:      cmp     bl, 0x58
        ja      kb_done
        # ---- E0 grey keys
        test    cl, cl
        jz      kb_plain
        cmp     bl, 0x1C                # keypad Enter
        jne     1f
        mov     ax, 0xE00D
        test    byte ptr ds:[B_KBF0], 0x08
        jz      2f
        mov     ax, 0xA600
        jmp     kb_store
2:      test    byte ptr ds:[B_KBF0], 0x04
        jz      kb_store
        mov     al, 0x0A
        jmp     kb_store
1:      cmp     bl, 0x35                # keypad /
        jne     1f
        mov     ax, 0xE02F
        test    byte ptr ds:[B_KBF0], 0x08
        jz      2f
        mov     ax, 0xA400
        jmp     kb_store
2:      test    byte ptr ds:[B_KBF0], 0x04
        jz      kb_store
        mov     ax, 0x9500
        jmp     kb_store
1:      cmp     bl, 0x47
        jb      kb_done                 # (Windows keys 5Bh-5Dh and others: ignored)
        cmp     bl, 0x53
        ja      kb_done
        movzx   si, bl
        sub     si, 0x47
        shl     si, 2
        test    byte ptr ds:[B_KBF0], 0x08
        jz      2f
        mov     ax, cs:[keytab_e0 + si + 2]
        jmp     kb_store
2:      test    byte ptr ds:[B_KBF0], 0x04
        jz      3f
        mov     ax, cs:[keytab_e0 + si]
        jmp     kb_store
3:      mov     ah, bl
        mov     al, 0xE0
        jmp     kb_store

kb_plain:
        movzx   si, bl
        shl     si, 3                   # 4 words per code
        mov     al, ds:[B_KBF0]
        test    al, 0x08                # Alt
        jz      2f
        # Alt + keypad digit: accumulate a character code
        cmp     bl, 0x47
        jb      1f
        cmp     bl, 0x53
        jae     1f
        movzx   di, bl
        movzx   ax, byte ptr cs:[keypad_digit + di - 0x47]
        cmp     al, 0xFF
        je      1f
        push    ax
        mov     al, ds:[B_ALTNUM]
        mov     ah, 10
        mul     ah
        pop     dx
        add     al, dl
        mov     ds:[B_ALTNUM], al
        jmp     kb_done
1:      mov     ax, cs:[keytab + si + 6]
        jmp     kb_got
2:      test    al, 0x04                # Ctrl
        jz      3f
        mov     ax, cs:[keytab + si + 4]
        jmp     kb_got
3:      mov     ah, al
        and     ah, 0x03                # shift
        jz      4f
        mov     ah, 1
4:      cmp     bl, 0x47                # keypad: NumLock flips shift
        jb      5f
        cmp     bl, 0x53
        ja      5f
        cmp     bl, 0x4A
        je      6f
        cmp     bl, 0x4E
        je      6f
        test    al, 0x20
        jz      6f
        xor     ah, 1
        jmp     6f
5:      test    al, 0x40                # CapsLock flips shift for letters
        jz      6f
        push    ax
        mov     ax, cs:[keytab + si]
        cmp     al, 'a'
        jb      7f
        cmp     al, 'z'
        ja      7f
        pop     ax
        xor     ah, 1
        jmp     6f
7:      pop     ax
6:      test    ah, ah
        jz      8f
        mov     ax, cs:[keytab + si + 2]
        jmp     kb_got
8:      mov     ax, cs:[keytab + si]
kb_got: test    ax, ax
        jz      kb_done
kb_store:
        call    kb_put
kb_done:
        call    kb_eoi
kb_ret: popa
        pop     es
        pop     ds
        iret

# AX -> keyboard buffer (dropped when full)
kb_put:
        mov     si, ds:[B_KBTAIL]
        mov     di, si
        add     di, 2
        cmp     di, ds:[B_KBEND]
        jb      1f
        mov     di, ds:[B_KBSTART]
1:      cmp     di, ds:[B_KBHEAD]
        je      2f
        mov     [si], ax
        mov     ds:[B_KBTAIL], di
2:      ret

kb_eoi:
        cli
        mov     al, 0x20
        out     0x20, al
        ret

        .section .rodata
keypad_digit:                           # 47h-52h: the digit with NumLock, FFh = none
        .byte   7, 8, 9, 0xFF, 4, 5, 6, 0xFF, 1, 2, 3, 0
        .text

# ---------------------------------------------------------------- INT 16h
int16:
        sti
        cld
        INT_ENTER
        push    0x40
        pop     ds
        .if LOG
        push    ax
        mov     al, 0x16
        call    log_call
        pop     ax
        .endif
        call    update_leds
        mov     al, ah
        and     al, 0xEF                # 1xh -> 0xh: same function, extended keys kept
        cmp     al, 0x00
        je      k16_read
        cmp     al, 0x01
        je      k16_peek
        cmp     al, 0x02
        je      k16_shift
        cmp     ah, 0x03
        je      k16_rate
        cmp     ah, 0x05
        je      k16_push
        cmp     ah, 0x09
        je      k16_caps
        cmp     ah, 0x0A
        je      k16_id
k16_out:
        INT_LEAVE

k16_read:
        cli
        mov     si, ds:[B_KBHEAD]
        cmp     si, ds:[B_KBTAIL]
        jne     1f
        sti
        hlt
        jmp     k16_read
1:      mov     ax, [si]
        add     si, 2
        cmp     si, ds:[B_KBEND]
        jb      2f
        mov     si, ds:[B_KBSTART]
2:      mov     ds:[B_KBHEAD], si
        sti
        call    k16_xlat
        jc      k16_read                # (a key the old functions do not report)
        mov     [bp + F_AX], ax
        jmp     k16_out

k16_peek:
        cli
        mov     si, ds:[B_KBHEAD]
        cmp     si, ds:[B_KBTAIL]
        je      3f
        mov     ax, [si]
        call    k16_xlat
        jnc     2f
        add     si, 2                   # drop the key the caller cannot see
        cmp     si, ds:[B_KBEND]
        jb      1f
        mov     si, ds:[B_KBSTART]
1:      mov     ds:[B_KBHEAD], si
        jmp     k16_peek
2:      mov     [bp + F_AX], ax
        and     word ptr [bp + F_FL], 0xFFBF    # ZF = 0: a key is there
        sti
        jmp     k16_out
3:      or      word ptr [bp + F_FL], 0x0040    # ZF = 1
        sti
        jmp     k16_out

# AX = buffered key: for AH = 00h / 01h, translate the 101-key extras or drop them (CF)
k16_xlat:
        test    byte ptr [bp + F_AH], 0x10
        jnz     9f
        cmp     ah, 0xE0                # keypad Enter / slash
        jne     1f
        mov     ah, 0x1C
        cmp     al, 0x2F
        jne     9f
        mov     ah, 0x35
        jmp     9f
1:      cmp     ah, 0x84                # F11 / F12, Alt / Ctrl extras: not on 83-key keyboards
        ja      8f
        cmp     al, 0xE0
        jne     9f
        test    ah, ah
        jz      9f
        xor     al, al                  # grey cursor keys -> 00h
9:      clc
        ret
8:      stc
        ret

k16_shift:
        mov     al, ds:[B_KBF0]
        mov     [bp + F_AL], al
        test    byte ptr [bp + F_AH], 0x10
        jz      k16_out
        mov     al, ds:[B_KBF1]         # 12h: AH = held flags
        and     al, 0x73                # sysreq(2)->7 below; scroll/num/caps held, lctrl, lalt
        mov     ah, ds:[B_KBF1]
        and     ah, 0x04
        shl     ah, 5
        or      al, ah
        mov     ah, ds:[B_KBF3]
        and     ah, 0x0C                # rctrl, ralt -> bits 2, 3
        or      al, ah
        mov     [bp + F_AH], al
        jmp     k16_out

k16_rate:                               # AL = 05h: BH delay, BL rate
        cmp     al, 0x05
        jne     k16_out
        pushf
        cli
        mov     al, 0xF3
        call    kbd_send
        jc      1f
        mov     al, bh
        and     al, 3
        shl     al, 5
        and     bl, 0x1F
        or      al, bl
        call    kbd_send
1:      popf
        jmp     k16_out

k16_push:                               # CX -> buffer; AL = 0 stored, 1 full
        cli
        mov     si, ds:[B_KBTAIL]
        mov     di, si
        add     di, 2
        cmp     di, ds:[B_KBEND]
        jb      1f
        mov     di, ds:[B_KBSTART]
1:      mov     byte ptr [bp + F_AL], 1
        cmp     di, ds:[B_KBHEAD]
        je      2f
        mov     [si], cx
        mov     ds:[B_KBTAIL], di
        mov     byte ptr [bp + F_AL], 0
2:      sti
        jmp     k16_out

k16_caps:                               # AL: 10h-12h supported, 0Ah supported, 03h subfunctions
        mov     byte ptr [bp + F_AL], 0x30
        jmp     k16_out

k16_id:                                 # MF2 keyboard
        mov     word ptr [bp + F_BX], 0x41AB
        jmp     k16_out
