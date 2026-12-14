# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Register access helpers. AL = index, AH = value; all preserve every register but AL
# (the *_in ones return the value in AL). Byte OUTs only (the VGA bridge takes them one at
# a time anyway). DS = 0040h where the CRTC port is needed.

seq_out:
        push    dx
        mov     dx, P_SEQ
        jmp     idx_out
gc_out:
        push    dx
        mov     dx, P_GC
        jmp     idx_out
crtc_out:
        push    dx
        mov     dx, [B_CRTC]
idx_out:
        out     dx, al
        inc     dx
        xchg    al, ah
        out     dx, al
        xchg    al, ah
        pop     dx
        ret

seq_in:
        push    dx
        mov     dx, P_SEQ
        jmp     idx_in
gc_in:
        push    dx
        mov     dx, P_GC
        jmp     idx_in
crtc_in:
        push    dx
        mov     dx, [B_CRTC]
idx_in:
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        ret

# reset the attribute flip-flop (read input status 1)
attr_reset:
        push    dx
        push    ax
        mov     dx, [B_CRTC]
        add     dx, 6
        in      al, dx
        pop     ax
        pop     dx
        ret

# attribute register AL := AH, video stays on afterwards
attr_out:
        push    dx
        call    attr_reset
        mov     dx, P_ATTR
        and     al, 0x1F
        out     dx, al
        xchg    al, ah
        out     dx, al
        xchg    al, ah
        call    attr_reset
        push    ax
        mov     al, 0x20
        out     dx, al
        pop     ax
        pop     dx
        ret

attr_in:
        push    dx
        call    attr_reset
        mov     dx, P_ATTR
        or      al, 0x20
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        call    attr_reset
        ret

# ASVGA off (also clears its 8-bit DAC bit): a standard mode is being set
asvga_off:
        push    ax
        push    dx
        mov     dx, P_ASVGA_I
        mov     ax, 4
        out     dx, ax
        inc     dx
        xor     ax, ax
        out     dx, ax
        pop     dx
        pop     ax
        ret

# DAC: write CX entries from ES:SI starting at index AL (6-bit values); grey summing if
# 40:89 bit 1 is set. Preserves everything but SI (advanced) and CX (0).
dac_write:
        push    ax
        push    bx
        push    dx
        mov     dx, P_DAC_WI
        out     dx, al
        inc     dx
        jcxz    3f
1:      test    byte ptr [B_FLAGS], 0x02
        jnz     2f
        mov     al, es:[si]
        out     dx, al
        mov     al, es:[si + 1]
        out     dx, al
        mov     al, es:[si + 2]
        out     dx, al
        add     si, 3
        loop    1b
        jmp     3f
2:      call    grey_of                 # AL = grey of es:[si]
        out     dx, al
        out     dx, al
        out     dx, al
        add     si, 3
        loop    1b
3:      pop     dx
        pop     bx
        pop     ax
        ret

# AL = (77 R + 151 G + 28 B + 128) / 256 of the triple at es:[si]
grey_of:
        push    bx
        push    dx
        movzx   ax, byte ptr es:[si]
        imul    bx, ax, 77
        movzx   ax, byte ptr es:[si + 1]
        imul    ax, ax, 151
        add     bx, ax
        movzx   ax, byte ptr es:[si + 2]
        imul    ax, ax, 28
        add     ax, bx
        add     ax, 0x80
        mov     al, ah
        cmp     al, 0x3F
        jbe     1f
        mov     al, 0x3F
1:      pop     dx
        pop     bx
        ret
