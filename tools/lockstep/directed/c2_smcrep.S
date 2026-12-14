# Core 2: a REP MOVS that overwrites the code right after itself (DOS relocating itself): the rest of
# the string runs, then the new bytes execute (core 2 used to stop - the board reset - here).
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set RAM, 0x1000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x8000
        push    cs
        pop     ds
        xor     ax, ax
        mov     es, ax
        mov     si, offset blob
        mov     di, RAM
        mov     cx, offset blob_end - blob
        cld
        rep movsb
        xor     ax, ax
        mov     ds, ax
        ljmp    0x0000, RAM
blob:
        mov     si, RAM + new1 - blob
        mov     di, RAM + old1 - blob
        mov     cx, new1_end - new1
        rep movsb
old1:   mov     al, 0x11
        mov     bl, 0x22
        nop
        nop
        mov     esi, RAM + new2 - blob
        mov     edi, RAM + old2 - blob
        mov     ecx, (new2_end - new2) / 4
        .byte   0x67
        rep movsd
old2:   mov     cx, 0x3333
        mov     dx, 0x4444
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
new1:   mov     al, 0x42
        mov     bl, 0x43
        nop
        nop
new1_end:
new2:   mov     cx, 0x5555
        mov     bp, 0x6666
new2_end:
blob_end:
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
