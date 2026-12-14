# Core 3 (lar4): LAR returns the descriptor's high dword AND 00FFFF00h on a 486 (and core 2): bits 19:16 are the
# limit's 19:16 (a gate's offset 19:16). Core 3 masked them with 00F0FF00h, as QEMU does, so the QEMU lockstep could
# not see it (compare.py accepts the difference: lar-undefined-bits); Windows 95's VMM uses them (the w95diff
# record / replay diverged at VMM c003b80d, LAR EDX, DI on selector 7Bh: core 2 008FF100, core 3 0080F100).
# The `lockstep-expect` lines check the RTL against the 486 value after each LAR: r32 from a register and from
# memory, r16 (bits 31:16 kept), data / code / TSS / LDT / call gate descriptors, RPL != 0.
# tools/lockstep/run.sh tools/lockstep/directed/c3x_lar486.S pm32
# lockstep-expect: eax 00cf9300 k1
# lockstep-expect: edx 0003f200 k2
# lockstep-expect: ebx 00c89e00 k3
# lockstep-expect: esi 00058100 k4
# lockstep-expect: edi 001ae200 k5
# lockstep-expect: eax 00078900 k6
# lockstep-expect: ecx 000d8c00 k7
# lockstep-expect: edx 0003f200 k8
# lockstep-expect: ebx 5555f200 k9
# lockstep-expect: eax 00cf9300 k10
        .intel_syntax noprefix
        .code16
        .text
_start: cli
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
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0x00CF93000000FFFF              # 18 data, limit FFFFF (G): 00CF9300
        .quad   0xAB03F2121234FFFF              # 20 data DPL3, limit 3FFFF, byte granular: 0003F200
        .quad   0x00C89E000000FFFF              # 28 conforming code, limit 8FFFF (G): 00C89E00
        .quad   0x0005810000000067              # 30 16-bit TSS (available), limit 50067: 00058100
        .quad   0x001AE20000000FFF              # 38 LDT DPL3, limit A0FFF, AVL: 001AE200
        .quad   0x0007890000000067              # 40 32-bit TSS (available), limit 70067: 00078900
        .quad   0xF00D8C0300081234              # 48 call gate (3 parameters), offset F00D1234: 000D8C00
gdtr:   .word   0x4F
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     word ptr [0x8000], 0x23         # selector 20h, RPL 3
        mov     ecx, 0x18
        mov     eax, 0x11111111
        lar     eax, ecx
k1:     mov     edx, 0x22222222
        lar     edx, [0x8000]
k2:     mov     cx, 0x28
        lar     ebx, ecx
k3:     mov     ax, 0x30
        lar     esi, eax
k4:     mov     bx, 0x3B                        # LDT selector, RPL 3
        lar     edi, ebx
k5:     mov     dx, 0x40
        lar     eax, edx
k6:     mov     si, 0x48
        lar     ecx, esi
k7:     mov     edx, 0x33333333
        lar     edx, [0x8000]
k8:     mov     ebx, 0x55555555
        lar     bx, [0x8000]                    # r16: 0000F200 in BX, 5555 kept
k9:     mov     di, 0x18
        mov     eax, 0x44444444
        lar     eax, edi
k10:    lsl     edx, edi
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
