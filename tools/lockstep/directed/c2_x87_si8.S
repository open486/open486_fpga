# Norton SI 8 FPU detection (SYSINFO.EXE, unpacked image offset 0x139d7): FNINIT/FNSTSW/FNSTCW
# presence, FDISI (8087), +inf vs -inf FCOMPP (affine = 387+), then FLDPI; F2XM1; FSTP m32 and
# the high word must be 0x3E46, 0x404A or 0x4049 or SI reports "Non-Intel" (and, without CPUID,
# keeps a 486 as "80486SX"). Real hardware leaves an out-of-range (|x| > 1) F2XM1 operand
# unchanged (pi -> 0x40490FDB); QEMU returns the default NaN (0xFFC00000), so the F2XM1 step is
# expected to differ from QEMU.
# lockstep-accept: esi 3820 3801            (status after F2XM1(pi): we set PE only; QEMU IE, the NaN)
# lockstep-accept: edi 40490fdb ffc00000    (F2XM1(pi) stored: pi unchanged, as Intel; QEMU the default NaN)
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000

        fninit
        mov     word ptr [0x5000], 0x5A5A
        fnstsw  [0x5000]
        movzx   ebx, word ptr [0x5000]          # expect 0x0000
        fnstcw  [0x5000]
        movzx   ecx, word ptr [0x5000]          # expect 0x037F
        fninit
        fld1
        fldz
        fdivp   st(1), st                       # +inf (ZE masked)
        fld     st(0)
        fchs
        fcompp
        fnstsw  [0x5000]
        movzx   edx, word ptr [0x5000]          # affine: C3 = 0 (not equal)
        fninit
        fldpi
        f2xm1
        fnstsw  [0x5000]
        movzx   esi, word ptr [0x5000]          # status after F2XM1(pi)
        fstp    dword ptr [0x5004]
        mov     edi, [0x5004]                   # SI checks the high word: 0x4049 on Intel
        fninit
        fld1
        f2xm1                                   # x = +1 exactly: 1.0
        fstp    dword ptr [0x5004]
        mov     eax, [0x5004]
        fninit
        fld1
        fchs
        f2xm1                                   # x = -1 exactly: -0.5
        fstp    dword ptr [0x5004]
        mov     ebp, [0x5004]
        fninit
        .byte   0xEA
        .long   rm16
        .word   0x30
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .org    0xE100
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF
        .quad   0x000092000000FFFF
gdt_end:
        .org    0xE500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0xE100
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
