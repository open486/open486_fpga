# Directed lockstep test (mode switching): code at the very end of a code segment's limit, as DOS/4GW's 16-bit
# kernel runs it (Doom hang on core 3, docs/CORE3_BUILD.md "Fix: Doom / DOS4GW hang"): segment 0090 is 570h bytes,
# its last function ends `pop si; pop di; leave; retf` 9 bytes before the limit. The fetch stops at the limit (the
# limit marker), so fewer than 12 bytes are in D1's ring for the last instructions. Here: 16-bit code segments whose
# limit ends 9 bytes after a RETF (the Doom shape, reached by a far CALL), exactly at a RETF, after a run of one-byte
# instructions, after a near JMP / Jcc into the tail, a 32-bit segment's tail with RETFD, a JMP FAR as the last
# instruction; from 16-bit and 32-bit callers, with the GDT's accessed bits clear. Repeated 3 times. (An instruction
# crossing the limit, or running off its end, is not tested: QEMU does not check the CS limit within a translated
# block - it runs such an instruction - and core 3 raises no #GP for it either.)
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_cslim.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
        .set B, 0xF0000
        .text
_start: cli
        cld
        mov     eax, cr0                        # CD / NW off: QEMU resets CR0 to 60000010h, our cores to 10h
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     word ptr [0x500], 3             # (the round count: BP is used below)
round:  push    cs                              # (the GDT again each round: accessed bits clear)
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET p16
# ---------------- 16-bit protected mode (CS 18: base F0000h)
p16:    mov     ax, 0x20
        mov     ss, ax                          # 16-bit stack
        mov     esp, 0x6F00
        mov     ds, ax
        mov     es, ax
        xor     esi, esi
        mov     edi, 0x1234
        mov     ebp, 0x6F80
        lcall   0x28, 0                         # the Doom shape: RETF 9 bytes before the limit
        mov     ebx, eax
        lcall   0x30, 0                         # RETF as the segment's last byte
        add     ebx, eax
        lcall   0x38, 0                         # one-byte instructions to the end
        add     ebx, eax
        mov     cx, 5
        lcall   0x40, 0                         # a loop (near JMP / Jcc) inside the tail
        add     ebx, eax
        .byte   0x66, 0x9A                      # 32-bit far call into a 32-bit segment's tail (RETFD)
        .long   0
        .word   0x48
        add     ebx, eax
        ljmp    0x50, 0                         # a JMP FAR as the segment's last instruction
p16r:   add     ebx, eax
        .byte   0x66, 0xEA                      # JMP FAR 08:flat1 (32-bit offset)
        .long   B + OFFSET flat1
        .word   0x08
        .code32
flat1:  mov     ax, 0x10
        mov     ss, ax                          # 32-bit stack
        mov     esp, 0x8000
        ljmp    0x58, OFFSET c32                # 32-bit code at base F0000h (the return offsets fit 16 bits)
c32:    .byte   0x66, 0x9A                      # 32-bit code, 16-bit far call (o16): the 16-bit RETF's frame
        .word   0, 0x28
        add     ebx, eax
        .byte   0x66, 0x9A
        .word   0, 0x30
        add     ebx, eax
        lcall   0x48, 0
        add     ebx, eax
        ljmp    0x18, OFFSET torm
        .code16
torm:   mov     ax, 0x20
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rm1
rm1:    xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     sp, 0x7000
        dec     word ptr [0x500]
        jnz     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# ---- a 16-bit helper (CS 18)
help:   add     ax, 0x0101
        retf

# ---- segment 28: DOS/4GW's segment 0090 tail (limit = 9 bytes after the RETF)
seg28:  enter   0x0C, 0
        push    di
        push    si
        mov     word ptr [bp - 4], 0
        mov     word ptr [bp - 2], 0x90
        lea     ax, [bp - 0x0A]
        push    ss
        push    ax
        push    0x10
        lcall   0x18, OFFSET help
        add     sp, 6
        mov     ax, 0
        .byte   0xE9, 0x00, 0x00                # jmp $+3
        pop     si
        pop     di
        leave
        retf
        .fill   9, 1, 0
seg28e:
# ---- segment 30: RETF is the last byte within the limit
seg30:  push    bp
        mov     bp, sp
        mov     ax, [bp + 2]
        add     ax, 0x30
        pop     bp
        retf
seg30e:
# ---- segment 38: one-byte instructions to the end (12 bytes before the limit down to 1)
seg38:  mov     ax, 0x3800
        inc     ax
        inc     ax
        inc     ax
        inc     ax
        dec     di
        inc     di
        push    ax
        pop     ax
        inc     ax
        cld
        nop
        inc     ax
        retf
seg38e:
# ---- segment 40: a loop in the tail (Jcc / JMP to targets within the last 11 bytes)
seg40:  xor     ax, ax
        jmp     2f
        .fill   4, 1, 0x90
2:      add     ax, cx
        dec     cx
        jnz     2b
        jmp     3f
3:      retf
seg40e:
# ---- segment 48: 32-bit code, RETFD at the end (a 16-bit caller's 32-bit frame; a 32-bit caller's)
        .code32
seg48:  mov     eax, 0x48484848
        nop
        add     eax, ecx
        inc     eax
        retf                                    # (RETFD: 32-bit code)
seg48e:
        .code16
# ---- segment 50: JMP FAR back as the last instruction (5 bytes)
seg50:  mov     ax, 0x5050
        inc     ax
        ljmp    0x18, OFFSET p16r
seg50e:

        .p2align 3
        .macro  cdesc base, lim, flags
        .word   (\lim) & 0xFFFF
        .word   (\base) & 0xFFFF
        .byte   ((\base) >> 16) & 0xFF
        .byte   0x9A
        .byte   (((\lim) >> 16) & 0x0F) | (\flags)
        .byte   ((\base) >> 24) & 0xFF
        .endm
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
        cdesc   B+(seg28-_start), seg28e-seg28-1, 0x00     # 28
        cdesc   B+(seg30-_start), seg30e-seg30-1, 0x00     # 30
        cdesc   B+(seg38-_start), seg38e-seg38-1, 0x00     # 38
        cdesc   B+(seg40-_start), seg40e-seg40-1, 0x00     # 40
        cdesc   B+(seg48-_start), seg48e-seg48-1, 0x40     # 48: 32-bit
        cdesc   B+(seg50-_start), seg50e-seg50-1, 0x00     # 50
        .quad   0x00CF9A0F0000FFFF              # 58: 32-bit code, base F0000h
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
