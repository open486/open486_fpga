# Core 3 (lar4): DIV / IDIV leave OF SF ZF AF PF set and CF clear (EFLAGS 8D6h here, IF 0), as an Intel 486 and core 2
# (docs/CPU_DIFFERENCES.md: the "5/2 test" tells an Intel from a Cyrix by them). Core 3 left the flags unchanged, as
# QEMU does - compare.py accepts any difference there (undefined flags), so `lockstep-expect` checks EFLAGS after each
# DIV / IDIV: 8, 16 and 32 bits, register and memory divisors, from flags all clear and from flags all set.
# tools/lockstep/run.sh tools/lockstep/directed/c3x_divflags.S pm32
# lockstep-expect: eflags 8d6 d1
# lockstep-expect: eflags 8d6 d2
# lockstep-expect: eflags 8d6 d3
# lockstep-expect: eflags 8d6 d4
# lockstep-expect: eflags 8d6 d5
# lockstep-expect: eflags 8d6 d6
# lockstep-expect: eflags 8d6 d7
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
gdtr:   .word   0x17
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     dword ptr [0x8000], 7
        push    0                               # flags all clear (IF 0)
        popfd
        mov     ax, 100
        mov     cl, 7
        div     cl                              # 8 bits
d1:     push    0
        popfd
        xor     edx, edx
        mov     eax, 100000
        mov     ecx, 7
        div     ecx                             # 32 bits
d2:     push    0x8D5                           # OF SF ZF AF PF CF set
        popfd
        mov     dx, 1
        mov     ax, 5
        mov     cx, 2
        div     cx                              # 16 bits (the 5/2 test, 10005h / 2)
d3:     push    0x8D5
        popfd
        mov     eax, -100
        cdq
        mov     ecx, 7
        idiv    ecx                             # signed 32 bits
d4:     push    0
        popfd
        mov     ax, -100
        mov     cl, 9
        idiv    cl                              # signed 8 bits
d5:     push    0x8D5
        popfd
        xor     edx, edx
        mov     eax, 12345
        div     dword ptr [0x8000]              # a memory divisor
d6:     push    0
        popfd
        mov     dx, -1
        mov     ax, -30
        mov     cx, 4
        idiv    cx                              # signed 16 bits
d7:     mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
