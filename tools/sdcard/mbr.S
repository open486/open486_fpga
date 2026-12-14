# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Master boot record code for cards made by tools/sdcard.py (the first 440 bytes of sector 0).
# The usual job: move itself to 0:0600h, find the active partition, read its first sector to 0:7C00h
# (INT 13h AH=42h when the BIOS has the extensions, else AH=02h with the entry's CHS), check 55AAh
# and jump there with DL = the drive and DS:SI = the partition's entry (in the moved copy), as DOS,
# Windows 9x and NT boot sectors expect. Errors print a line and stop.
#
# Build (sdcard.py carries the bytes; tools/sdcard/test_sdcard.sh checks they match):
#   as --32 -o mbr.o mbr.S && ld -m elf_i386 -Ttext=0x600 --oformat binary -o mbr.bin mbr.o

        .code16
        .intel_syntax noprefix
        .text
        .globl  _start
_start:
        cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7C00
        mov     ds, ax
        mov     es, ax
        sti
        cld
        mov     si, 0x7C00              # (position-independent up to the far jump)
        mov     di, 0x0600
        mov     cx, 256
        rep     movsw
        push    ax
        push    offset moved
        retf

moved:  mov     [drive], dl
        mov     bp, 0x0600 + 446
        mov     cx, 4
1:      cmp     byte ptr [bp], 0x80
        je      found
        add     bp, 16
        loop    1b
        mov     si, offset m_noact
        jmp     fail

found:  mov     di, 3                   # tries
again:  mov     ah, 0x41                # extensions?
        mov     bx, 0x55AA
        mov     dl, [drive]
        int     0x13
        jc      chs
        cmp     bx, 0xAA55
        jne     chs
        test    cl, 1
        jz      chs
        mov     eax, [bp + 8]
        mov     [dap_lba], eax
        mov     word ptr [dap_cnt], 1
        mov     si, offset dap
        mov     ah, 0x42
        mov     dl, [drive]
        int     0x13
        jnc     loaded
        jmp     retry
chs:    mov     dh, [bp + 1]
        mov     cx, [bp + 2]
        mov     bx, 0x7C00
        mov     ax, 0x0201
        mov     dl, [drive]
        int     0x13
        jnc     loaded
retry:  xor     ax, ax                  # reset, try again
        mov     dl, [drive]
        int     0x13
        dec     di
        jnz     again
        mov     si, offset m_read
        jmp     fail

loaded: cmp     word ptr [0x7DFE], 0xAA55
        mov     si, offset m_noos
        jne     fail
        mov     si, bp
        mov     dl, [drive]
        push    0
        push    0x7C00
        retf

fail:   lodsb
        test    al, al
        jz      2f
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     fail
2:      hlt
        jmp     2b

m_noact: .asciz "No active partition"
m_read:  .asciz "Disk read error"
m_noos:  .asciz "Missing operating system"

dap:    .byte   16, 0
dap_cnt: .word  1
        .word   0x7C00, 0
dap_lba: .long  0, 0
drive:  .byte   0x80
