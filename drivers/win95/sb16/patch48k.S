# PATCH48K.COM: lets Windows 95's own Sound Blaster 16 driver play 48 kHz PCM, patched on the PC itself.
# The same change as patch_cspman48k.py (see there and drivers/win95/README.md): in CSPMAN.DLL (Windows 95
# OSR2, 18,576 bytes) the driver's format check
#     cmp dword es:[si+4], 0000AFC8h        ; > 45000 Hz: not supported
# becomes 0000BB80h (48000 Hz). Run it from MS-DOS mode (Windows holds the file open while it runs):
#   PATCH48K [/U] [path]     path default C:\WINDOWS\SYSTEM\CSPMAN.DLL; /U puts the original value back
# Checks the size and the 9 bytes of the instruction before writing; nothing else in the file changes.
# Exit codes (ERRORLEVEL): 0 patched / restored / already so, 1 cannot open, 2 not the expected file, 3 write failed.

        .intel_syntax noprefix
        .code16
        .text
        .globl  _start

        .set    OFF, 0x2974             # the cmp instruction
        .set    SIZE, 18576
        .set    N, 9                    # bytes compared / written: the whole instruction

_start:
        cld
        mov     si, 0x81                # command tail (CR-terminated)
        mov     byte ptr [undo], 0
        mov     word ptr [path], offset defpath
1:      lodsb
        cmp     al, ' '
        je      1b
        cmp     al, 9
        je      1b
        cmp     al, '/'
        jne     2f
        lodsb
        or      al, 0x20
        cmp     al, 'u'
        jne     usage
        mov     byte ptr [undo], 1
        jmp     1b
2:      cmp     al, 13
        je      3f
        dec     si                      # a path: up to the next blank / CR, zero-terminated in place
        mov     [path], si
4:      lodsb
        cmp     al, ' '
        je      5f
        cmp     al, 9
        je      5f
        cmp     al, 13
        jne     4b
5:      mov     byte ptr [si-1], 0
3:
        mov     dx, offset banner
        call    puts
        mov     dx, [path]
        call    putz
        mov     dx, offset crlf
        call    puts

        mov     ax, 0x3D02              # open, read / write
        mov     dx, [path]
        int     0x21
        jnc     6f
        mov     dx, offset e_open
        mov     al, 1
        jmp     fail
6:      mov     [handle], ax

        mov     ax, 0x4202              # size: seek to the end
        mov     bx, [handle]
        xor     cx, cx
        xor     dx, dx
        int     0x21
        jc      bad
        or      dx, dx
        jnz     bad
        cmp     ax, SIZE
        jne     bad

        mov     ax, 0x4200              # the instruction
        mov     bx, [handle]
        xor     cx, cx
        mov     dx, OFF
        int     0x21
        jc      bad
        mov     ah, 0x3F
        mov     bx, [handle]
        mov     cx, N
        mov     dx, offset buf
        int     0x21
        jc      bad
        cmp     ax, N
        jne     bad

        mov     si, offset buf          # want: the value we are going to write; have: the other one
        mov     di, offset new
        cmp     byte ptr [undo], 0
        je      7f
        mov     di, offset old
7:      mov     cx, N
        push    si
        push    di
        repe    cmpsb
        pop     di
        pop     si
        jne     8f
        mov     dx, offset m_already    # already the wanted value
        cmp     byte ptr [undo], 0
        je      done
        mov     dx, offset m_already_u
        jmp     done
8:      mov     bx, offset old          # the other value must be there exactly
        cmp     byte ptr [undo], 0
        je      9f
        mov     bx, offset new
9:      mov     di, bx
        mov     cx, N
        repe    cmpsb
        jne     bad

        mov     ax, 0x4200              # write the wanted value
        mov     bx, [handle]
        xor     cx, cx
        mov     dx, OFF
        int     0x21
        jc      wfail
        mov     si, offset new
        cmp     byte ptr [undo], 0
        je      10f
        mov     si, offset old
10:     mov     ah, 0x40
        mov     bx, [handle]
        mov     cx, N
        mov     dx, si
        int     0x21
        jc      wfail
        cmp     ax, N
        jne     wfail
        mov     dx, offset m_patched
        cmp     byte ptr [undo], 0
        je      done
        mov     dx, offset m_restored

done:   call    puts
        mov     ah, 0x3E
        mov     bx, [handle]
        int     0x21
        mov     ax, 0x4C00
        int     0x21

bad:    mov     dx, offset e_bad
        mov     al, 2
        jmp     closefail
wfail:  mov     dx, offset e_write
        mov     al, 3
closefail:
        push    ax
        call    puts
        mov     ah, 0x3E
        mov     bx, [handle]
        int     0x21
        pop     ax
        mov     ah, 0x4C
        int     0x21
fail:   push    ax
        call    puts
        pop     ax
        mov     ah, 0x4C
        int     0x21

usage:  mov     dx, offset m_usage
        mov     al, 2
        jmp     fail

puts:   mov     ah, 0x09                # '$'-terminated string at dx
        int     0x21
        ret
putz:   mov     si, dx                  # zero-terminated string at dx
11:     lodsb
        or      al, al
        jz      12f
        mov     dl, al
        mov     ah, 0x02
        int     0x21
        jmp     11b
12:     ret

        .data
old:    .byte   0x66, 0x26, 0x81, 0x7C, 0x04, 0xC8, 0xAF, 0x00, 0x00   # cmp dword es:[si+4], 45000
new:    .byte   0x66, 0x26, 0x81, 0x7C, 0x04, 0x80, 0xBB, 0x00, 0x00   # cmp dword es:[si+4], 48000
defpath: .asciz "C:\\WINDOWS\\SYSTEM\\CSPMAN.DLL"
banner: .ascii  "PATCH48K: Sound Blaster 16 at 48 kHz for Windows 95 (open486)\r\n  file: $"
crlf:   .ascii  "\r\n$"
m_patched:   .ascii "  patched: PCM up to 48000 Hz. Restart Windows.\r\n$"
m_restored:  .ascii "  restored: PCM up to 45000 Hz (the original). Restart Windows.\r\n$"
m_already:   .ascii "  already patched (48000 Hz): nothing to do.\r\n$"
m_already_u: .ascii "  already the original (45000 Hz): nothing to do.\r\n$"
e_open:  .ascii "  cannot open the file (wrong path, or Windows is running: use MS-DOS mode).\r\n$"
e_bad:   .ascii "  not the expected CSPMAN.DLL (Windows 95 OSR2, 18576 bytes): nothing changed.\r\n$"
e_write: .ascii "  write failed (read-only file or disk?). Run it again or restore the file.\r\n$"
m_usage: .ascii "usage: PATCH48K [/U] [path to CSPMAN.DLL]\r\n$"

        .bss
undo:   .skip   1
handle: .skip   2
path:   .skip   2
buf:    .skip   N
