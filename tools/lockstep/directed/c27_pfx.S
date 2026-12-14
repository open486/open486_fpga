# Directed lockstep test: 32-bit operand / segment-override prefixes in 16-bit code, in tight loops with backward
# branches - the shape of the loop in Windows 95's GDI.EXE where CrystalMark's 2D test took a #GP with EIP one byte
# into "66 81 EB 00 00 01 00" (sub ebx, 10000h) on the board (F1, 5 Dec 2026):
#   sub ebx, 10000h / jge back / sub gs:[bx], ebx / movsx ax, byte [di-14h]
# with stores and loads to the same words just before (store forwarding), and a count in EBX's high word.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c27_pfx.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     ax, 0x0080
        mov     gs, ax                  # GS:0 = linear 0x800
        mov     fs, ax
        mov     cx, 40                  # outer passes
outer:  mov     ebx, 0x000A0001         # count 10 in the high word, offset 1 in the low word
        mov     di, 0x0614
        mov     byte ptr [di - 0x14], 0x85
inner:  mov     dword ptr gs:[bx], 0x11223344
        mov     eax, dword ptr gs:[bx]  # forwarding from the store just before
        add     eax, ebx
        sub     dword ptr gs:[bx], ebx  # 66 65 29 1F: RMW through GS
        movsx   ax, byte ptr [di - 0x14]
        movsx   edx, word ptr gs:[bx]
        add     esi, edx
        sub     ebx, 0x10000            # 66 81 EB 00 00 01 00
        jge     inner                   # backward, taken 10 times
        inc     bx
        push    ebx
        push    gs
        pop     es
        pop     edx
        add     esi, edx
        lea     bx, [bx + 3]
        and     bx, 0x3F
        or      ebx, 0x000A0000
        dec     cx
        jnz     outer
        # a near CALL / RET through a prefixed instruction at the return address
        mov     cx, 20
2:      call    sub1
        loop    2b
        mov     eax, esi
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

sub1:   add     esi, 0x01000000
        sub     ebx, 0x10000
        jge     3f
        mov     ebx, 0x00050002
3:      sub     dword ptr gs:[bx], ebx
        ret

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
