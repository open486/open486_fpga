# Core 3 (lar4): in V86 mode with IOPL < 3 only INT n (CD) is IOPL-sensitive (#GP(0)); INT3 (CC) and INTO (CE) go
# through the IDT (the gate's DPL checked), as on a 386 / 486, core 2 and QEMU. Core 3 raised #GP(0) for all three.
# V86 code at F000:xxxx (IOPL 0) runs INT3, INTO with OF set, INT3 again, then INT 5 (CD 05: #GP). The vector 3 / 4
# handlers (386 interrupt gates, DPL 3) add to EBX and IRETD back to V86 mode; the #GP handler ends the test.
# tools/lockstep/run.sh tools/lockstep/directed/c3x_v86int3.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        lidtd   cs:[idtr]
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
        mov     ax, 0x18
        ltr     ax
        xor     ebx, ebx
        xor     esi, esi
        push    0                               # to V86 mode: GS FS DS ES SS ESP EFLAGS (VM, IOPL 0) CS EIP
        push    0
        push    0
        push    0
        push    0
        push    0x6000
        push    0x00020002
        push    0xF000
        push    OFFSET v86
        iretd
        .code16
v86:    mov     ax, 0x1234
        int3                                    # CC: vector 3 (DPL 3 gate)
        mov     al, 0x7F
        add     al, 1                           # OF = 1
        into                                    # CE: vector 4
        inc     si
        int3
        mov     cx, 0x5555
        int     5                               # CD 05: IOPL 0 -> #GP(0)
        mov     cx, 0xAAAA                      # (not reached)
        .code32
        .org    0x9000                          # vector 3
h3:     add     ebx, 3
        iretd
        .org    0x9100                          # vector 4
h4:     add     ebx, 0x40
        iretd
        .org    0x9200                          # #GP: the error code, the faulting CS:IP, done
gp:     pop     edx
        mov     edi, [esp]
        add     ebx, 0x1000
        jmp     done
        .org    0x9300                          # #DF (wrong)
df:     mov     ecx, 0xDFDFDFDF
        jmp     df
        .org    0x9400
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done

        .org    0xA000                          # the TSS: ESP0, SS0
tss:    .long   0, 0x7000, 0x10
        .fill   22, 4, 0
        .word   0, 0x68
        .org    0xA100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code32 ring 0
        .quad   0x00CF93000000FFFF              # 10 data32 ring 0
        .word   0x0067, 0xA000                  # 18 TSS (32-bit, available) at FA000, limit 67h
        .byte   0x0F, 0x89, 0x00, 0x00
gdt_end:
        .org    0xA200                          # the IDT: 03 / 04 (DPL 3), 08 #DF, 0D #GP
idt:    .org    idt + 3 * 8
        .word   0x9000, 0x08, 0xEE00, 0x000F
        .word   0x9100, 0x08, 0xEE00, 0x000F
        .org    idt + 8 * 8
        .word   0x9300, 0x08, 0x8E00, 0x000F
        .org    idt + 13 * 8
        .word   0x9200, 0x08, 0x8E00, 0x000F
idt_end:
        .org    0xA400
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0xA100
idtr:   .word   idt_end - idt - 1
        .long   B + 0xA200
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
