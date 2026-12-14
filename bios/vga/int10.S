# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# INT 10h entry and dispatch. Handlers run with DS = 0040h (BDA), BP = the frame of the
# caller's registers (F_xx in bda.inc; results are written there), and the caller's AX, BX,
# CX, DX, DI, ES in the registers (SI is used for the dispatch).

int10_entry:
        sti
        cld
        cmp     ah, 0x4F
        je      1f
        cmp     ah, 0x1D                # (fn_table entries)
        jae     int10_iret
1:      push    es
        push    ds
        pusha
        mov     bp, sp
        mov     si, 0x40
        mov     ds, si
        .if LOG
        call    log_call
        .endif
        cmp     ah, 0x4F
        jne     2f
        call    vbe_entry               # (vbe.S)
        jmp     3f
2:      movzx   si, ah
        shl     si, 1
        call    word ptr cs:[fn_table + si]
3:      popa
        pop     ds
        pop     es
int10_iret:
        iret

fn_none:
        ret

        .if LOG
# LOG=1 builds (simulation only - on the board the debug UART can stall the CPU): every call
# as "I10 AX BX CX DX" on the console port 0x8888.
log_call:
        pusha
        mov     dx, 0x8888
        mov     al, 'I'
        out     dx, al
        mov     al, '1'
        out     dx, al
        mov     al, '0'
        out     dx, al
        mov     si, F_AX
        call    log_word
        mov     si, F_BX
        call    log_word
        mov     si, F_CX
        call    log_word
        mov     si, F_DX
        call    log_word
        mov     al, 10
        out     dx, al
        popa
        ret
log_word:                               # ' ' + the frame word at [BP + SI] in hex
        mov     al, ' '
        out     dx, al
        mov     bx, [bp + si]
        mov     cx, 4
1:      rol     bx, 4
        mov     al, bl
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      out     dx, al
        loop    1b
        ret
        .endif

        .section .rodata
        .p2align 1
fn_table:
        .word   fn_set_mode             # 00h
        .word   fn_cursor_shape         # 01h
        .word   fn_set_cursor           # 02h
        .word   fn_get_cursor           # 03h
        .word   fn_lightpen             # 04h
        .word   fn_set_page             # 05h
        .word   fn_scroll_up            # 06h
        .word   fn_scroll_down          # 07h
        .word   fn_read_char            # 08h
        .word   fn_write_char_attr      # 09h
        .word   fn_write_char           # 0Ah
        .word   fn_cga_palette          # 0Bh
        .word   fn_put_pixel            # 0Ch
        .word   fn_get_pixel            # 0Dh
        .word   fn_teletype             # 0Eh
        .word   fn_get_mode             # 0Fh
        .word   fn_palette              # 10h
        .word   fn_font                 # 11h
        .word   fn_alt_select           # 12h
        .word   fn_write_string         # 13h
        .word   fn_none, fn_none, fn_none, fn_none, fn_none, fn_none    # 14h-19h
        .word   fn_dcc                  # 1Ah
        .word   fn_state_info           # 1Bh
        .word   fn_save_state           # 1Ch
fn_table_end:
        .text
