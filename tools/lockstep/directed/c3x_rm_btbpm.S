# Core 3 (C3h6 board: Quake 640x480 after a 320x200 run, real-mode stall at 1B6B:0DFE): a BTB entry trained by 32-bit
# protected-mode code at a linear address whose bits 22:0 equal those of real-mode code (the tag holds 22:4 only: PM
# 1001C4xx and real-mode 0001C4xx share entries). Its target (8Fxxxxh) is past the real-mode CS limit: the fetch
# follows the stale prediction and stops at the limit marker. Every iteration moves PM routine A's jump end by one
# byte across real-mode routine R (Quake's extender: 16-bit pushes, a near CALL, 32-bit loads, PUSH / POP, short
# jumps), trains it, drops to real mode (16-bit PM segment, CR0.PE = 0, far JMP), runs R with IF = 0 and goes back.
# Before: the core stopped for good (the fetch at the stale target past the limit; D1 had taken the marked 66 prefix
# and had no more bytes - nothing restarted it). c3_decode d1_pfz now takes the limit marker after a marked prefix.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c3x_rm_btbpm.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF          # 08: flat code 32
        .quad   0x00CF92000000FFFF          # 10: flat data
        .quad   0x00009A0F0000FFFF          # 18: code 16, base F0000h, limit FFFFh
        .quad   0x000092000000FFFF          # 20: data 16, base 0, limit FFFFh
gdtr:   .word   39
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     dword ptr [0x500], 0x11223344
        mov     dword ptr [0x504], 0x55667788
        mov     dword ptr [0x508], 0x99AABBCC
        mov     dword ptr [0x50C], 0x01020304
        xor     edi, edi
        mov     dword ptr [0x3000], 0             # j: A's jump ends at R + j - 2 .. (bytes)
        mov     dword ptr [0x3004], 0             # checksum
next:   mov     ecx, [0x3000]
        cmp     ecx, 48
        jae     fin
        # A at 800000h + (F0000h + R) + j - 2: EB 20 (jmp +20h), there C3; trained 5 times
        lea     edx, [ecx + 0x800000 + 0xF0000 + R - 2]
        mov     word ptr [edx], 0x20EB
        mov     byte ptr [edx + 0x22], 0xC3
        mov     ebx, 5
1:      call    edx
        dec     ebx
        jnz     1b
        mov     word ptr [edx], 0x9090              # (the bytes go; the BTB entry stays)
        # to real mode
        .byte   0xEA
        .long   pm16
        .word   0x18
        .code16
pm16:   mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, rm
rm:     xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x6E90
        jmp     R
        .p2align 4
        .fill   6, 1, 0x90
R:      push    ax
        push    bx
        push    cx
        push    dx
        mov     [0x0600], sp
        call    R2
        mov     edi, [0x0500]
        mov     esi, [0x0504]
        mov     ebp, [0x0508]
        mov     edx, dword ptr cs:[0x0500]
        push    si
        pop     dx
        mov     bx, [0x0600]
        add     bx, dx
        jmp     short 2f
        nop
2:      mov     eax, [0x050C]
        add     [0x3004], eax
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        jmp     back
R2:     mov     eax, [0x0500]
        xor     eax, [0x0508]
        mov     [0x050C], eax
        ret
back:   lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32b
        .word   0x08
        .code32
pm32b:  mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        add     edi, [0x3004]
        inc     dword ptr [0x3000]
        jmp     next
fin:    mov     eax, [0x3004]
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
