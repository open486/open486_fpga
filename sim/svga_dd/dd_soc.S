# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# dd_soc.S: the DirectDraw registers (D3, docs/DIRECTDRAW.md section 7) in the whole SoC, as ARTYDD32.DLL uses them:
#   make -C sim/pc_soc_c verilator ROM=cpu_smoke ROM_SRC=../svga_dd/dd_soc.S DEFINES="CORE3 ..."
#   1. ASVGA: index 28h bit 3 (the registers are there), index 10 = VRAM (255 on core 3: 16 MB less 64 KB)
#   2. 640x480x8 with the LFB; then in 32-bit protected mode, the status at E0FFF064h:
#      - signature D3h in bits 31-24
#      - the scan line counts up by one from line to line (480-524 in blanking, then 0)
#      - vertical blank (bit 16) begins at line 480 and ends at line 0
#   3. a flip: one store of a display start to E0FFF060h; flip pending (bit 17) reads 1 within 1000 reads (core 3
#      may order the first loads before the store) and clears at the
#      end of the FIFO-reset window after the next vertical sync (line 500 in 640x480), within 2 frames
# Console: I/O 0x8888. Exit: I/O 0x888C (AL = 0 pass). POST (port 80h) = the step.
        .intel_syntax noprefix
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .set ROM_BASE, 0xF0000
        .set DDREG,    0xE0FFF060      # write: display start
        .set DDST,     0xE0FFF064      # read: status (not at 060h: the CPU may hand a load from the address it
                                        # just stored to the stored value, without reading the register)
        .set IDX,      0x01CE
        .set DAT,      0x01CF
        .ifndef VRAM
        .set VRAM, 255
        .endif
        .set ST_PEND,  0x20000
        .set ST_VB,    0x10000

        .text
        .code16
        .globl _start
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax
        lea     si, msg_hello
        call    puts16
        mov     al, 0xD1
        out     0x80, al
        xor     bx, bx                  # ID
        call    rd_reg
        cmp     ax, 0xB0C5
        jne     fail
        mov     bx, 0x28                # features: bit 3
        call    rd_reg
        test    al, 8
        jz      fail
        mov     bx, 10                  # VIDEO_MEMORY_64K
        call    rd_reg
        cmp     ax, VRAM
        jne     fail
        mov     bx, 4
        xor     ax, ax
        call    wr_reg
        mov     bx, 1
        mov     ax, 640
        call    wr_reg
        mov     bx, 2
        mov     ax, 480
        call    wr_reg
        mov     bx, 3
        mov     ax, 8
        call    wr_reg
        mov     bx, 6
        mov     ax, 640
        call    wr_reg
        mov     bx, 4
        mov     ax, 0x41
        call    wr_reg
        lea     si, msg_mode
        call    puts16
        lgdt    cs:gdt_ptr
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   ROM_BASE + pm32
        .word   0x08

fail:
        lea     si, msg_fail
        call    puts16
        mov     al, 1
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

wr_reg:                                 # bx = index, ax = value
        push    dx
        push    ax
        mov     dx, IDX
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, DAT
        out     dx, ax
        pop     dx
        ret
rd_reg:                                 # bx = index -> ax
        push    dx
        mov     dx, IDX
        mov     ax, bx
        out     dx, ax
        mov     dx, DAT
        in      ax, dx
        pop     dx
        ret
puts16:
        push    ax
        push    dx
        mov     dx, DBG_PORT
6:      lodsb
        test    al, al
        jz      7f
        out     dx, al
        jmp     6b
7:      pop     dx
        pop     ax
        ret

        .code32
# eax = the status; fails unless the signature is there
        .macro  STATUS
        mov     eax, [DDST]
        mov     edx, eax
        shr     edx, 24
        cmp     dl, 0xD3
        jne     fail32
        .endm
        .set POLL, 4000000              # status reads before a wait gives up (~2.5 frames)

pm32:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     al, 0xD2
        out     0x80, al
        STATUS
        lea     esi, [ROM_BASE + msg_sig]
        call    puts32

        # the line counts up by one: 600 changes in a row (through blanking and the wrap)
        mov     al, 0xD3
        out     0x80, al
        STATUS
        and     eax, 0xFFF
        mov     ebx, eax                # the last line
        mov     edi, 600
1:      mov     ecx, POLL
2:      STATUS
        and     eax, 0xFFF
        cmp     eax, ebx
        jne     3f
        loop    2b
        jmp     fail32                  # stuck
3:      lea     edx, [ebx + 1]
        cmp     ebx, 524
        jne     4f
        xor     edx, edx
4:      cmp     eax, edx
        jne     fail32
        mov     ebx, eax
        dec     edi
        jnz     1b
        lea     esi, [ROM_BASE + msg_line]
        call    puts32

        # vertical blank: begins at 480, ends at 0
        mov     al, 0xD4
        out     0x80, al
        call    wait_vb_end
        call    wait_vb_begin
        and     eax, 0xFFF
        cmp     eax, 480
        jne     fail32
        call    wait_vb_end
        and     eax, 0xFFF
        jnz     fail32
        lea     esi, [ROM_BASE + msg_vb]
        call    puts32

        # a flip, written in the middle of the picture
        mov     al, 0xD5
        out     0x80, al
        mov     ecx, POLL
1:      STATUS
        and     eax, 0xFFF
        cmp     eax, 240
        je      2f
        loop    1b
        jmp     ff1
2:      mov     dword ptr [DDREG], 640 * 480    # frame 1
        mov     ecx, 1000               # pending within 1000 reads (a load may pass the store: ARTYDD32's 2 ms)
5:      STATUS
        test    eax, ST_PEND
        jnz     6f
        loop    5b
        jmp     ff2
6:
        mov     ecx, POLL
3:      STATUS
        test    eax, ST_PEND
        jz      4f
        loop    3b
        jmp     ff3                  # never cleared
4:      and     eax, 0xFFF              # cleared at the window's end: line 500 (499-501: the line and the flag cross
                                        # clock domains by different paths)
        cmp     eax, 499
        jb      ff4
        cmp     eax, 501
        ja      ff5
        lea     esi, [ROM_BASE + msg_flip]
        call    puts32
        # and back to frame 0, written during vertical blank before the sync (pending until the same frame's
        # window end)
        mov     al, 0xD6
        out     0x80, al
        call    wait_vb_end
        call    wait_vb_begin
        mov     dword ptr [DDREG], 0
        mov     ecx, 1000
5:      STATUS
        test    eax, ST_PEND
        jnz     6f
        loop    5b
        mov     bl, 'p'
        jmp     failx
6:      mov     ecx, POLL
3:      STATUS
        test    eax, ST_PEND
        jz      4f
        loop    3b
        jmp     ff6
4:      and     eax, 0xFFF
        cmp     eax, 499
        jb      ff7
        cmp     eax, 501
        ja      ff8
        lea     esi, [ROM_BASE + msg_pass]
        call    puts32
        xor     al, al
        jmp     exit32
ff1:    mov     bl, 'a'
        jmp     failx
ff2:    mov     bl, 'b'
        jmp     failx
ff3:    mov     bl, 'c'
        jmp     failx
ff4:    mov     bl, 'd'
        jmp     failx
ff5:    mov     bl, 'e'
        jmp     failx
ff6:    mov     bl, 'f'
        jmp     failx
ff7:    mov     bl, 'g'
        jmp     failx
ff8:    mov     bl, 'h'
        jmp     failx
failx:  push    eax                     # the check (a letter) and the last status, then FAIL
        mov     dx, DBG_PORT
        mov     al, bl
        out     dx, al
        mov     al, ' '
        out     dx, al
        pop     eax
        mov     ecx, 8
1:      rol     eax, 4
        push    eax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      out     dx, al
        pop     eax
        loop    1b
        mov     al, ' '
        out     dx, al
        jmp     fail32
fail32:
        lea     esi, [ROM_BASE + msg_fail]
        call    puts32
        mov     al, 1
exit32:
        mov     dx, SIM_PORT
        out     dx, al
8:      hlt
        jmp     8b

wait_vb_begin:                          # -> eax = the first status in vertical blank
        mov     ecx, POLL
1:      STATUS
        test    eax, ST_VB
        jnz     2f
        loop    1b
        jmp     fail32
2:      ret
wait_vb_end:                            # -> eax = the first status after it
        mov     ecx, POLL
1:      STATUS
        test    eax, ST_VB
        jz      2f
        loop    1b
        jmp     fail32
2:      ret

puts32:
        push    eax
        push    edx
        mov     dx, DBG_PORT
6:      lodsb
        test    al, al
        jz      7f
        out     dx, al
        jmp     6b
7:      pop     edx
        pop     eax
        ret

        .p2align 3
gdt:
        .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdt_end:
gdt_ptr:
        .word   gdt_end - gdt - 1
        .long   ROM_BASE + gdt

msg_hello: .asciz "\nDirectDraw registers (D3) test\n"
msg_mode:  .asciz "ASVGA features, VRAM ok; 640x480x8\n"
msg_sig:   .asciz "status signature ok\n"
msg_line:  .asciz "scan line counts 600 lines in order\n"
msg_vb:    .asciz "vertical blank 480..0\n"
msg_flip:  .asciz "flip: pending at once, cleared at line 500\n"
msg_pass:  .asciz "PASS\n"
msg_fail:  .asciz "FAIL\n"

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
