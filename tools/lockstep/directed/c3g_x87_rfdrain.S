# Core 3 (gate): an x87 store's ABORT while the FPU is far behind - x87_sys seeds 3 / 4 (the lockstep gate). FNSTCW /
# FST / FIST to a page-crossing address whose second page is absent (#PF: the handler maps it, the store runs again)
# right behind a chain of slow operations (FBLD, FSQRT, FDIV, FPREM): the handler and the retry's store commit before
# the FPU has sent the first try's piece. c3_fpu then filled the retry's pending store entry with the first try's piece
# (dropping only up to MARK when nothing was pending), and every later x87 store wrote the piece of the one before it
# (FISTP wrote FNSTCW's control word). The values stored after each faulting store are summed into EDI.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set PD, 0x10000
        .set PT, 0x11000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA                      # ljmp 0x08:(B + pm32), 32-bit offset
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # page directory: entry 0 -> PT; PT: identity, present + writable, except 20000h-23000h
        mov     edi, PD
        xor     eax, eax
        mov     ecx, 1024
        rep stosd
        mov     dword ptr [PD], PT + 3
        mov     edi, PT
        mov     eax, 3
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     ebx, 0x20
0:      and     dword ptr [PT + ebx * 4], ~1
        inc     ebx
        cmp     ebx, 0x28
        jb      0b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      xor     ebp, ebp
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        mov     eax, cr0
        and     eax, ~0x2E                      # NE, TS, EM, MP clear
        mov     cr0, eax
        mov     word ptr [0x30000], 0x0C7F
        mov     dword ptr [0x30004], 0x40400000
        mov     dword ptr [0x30008], 0
        mov     dword ptr [0x3000C], 0x40080000
        mov     dword ptr [0x30040], 0x00012345      # BCD 12345 (tbyte at 30040h)
        mov     dword ptr [0x30044], 0
        mov     word ptr [0x30048], 0
        mov     dword ptr [0x30050], 0x00098765      # BCD 98765
        mov     dword ptr [0x30054], 0
        mov     word ptr [0x30058], 0
        mov     dword ptr [0x30060], 0x40E00000      # 7.0
        xor     ecx, ecx
round:  push    ecx
        mov     ebx, 0x20                       # pages 20000h-27000h absent again
0:      and     dword ptr [PT + ebx * 4], ~1
        mov     eax, ebx
        shl     eax, 12
        invlpg  [eax]
        inc     ebx
        cmp     ebx, 0x28
        jb      0b
        fninit
        fldcw   [0x30000]
        mov     eax, [esp]
        and     eax, 3
        inc     eax
        mov     [0x30070], eax
        fild    dword ptr [0x30070]             # the value the FISTP below must store (1-4)
        call    slow
        fnstcw  [0x22FFF]                       # m16 crossing into 23000h (absent): ABORT, #PF, retry
        fistp   dword ptr [0x30100]
        add     edi, [0x30100]
        movzx   eax, word ptr [0x22FFF]
        add     edi, eax
        fild    dword ptr [0x30070]
        call    slow
        fst     dword ptr [0x20FFE]             # m32 crossing into 21000h
        fist    word ptr [0x30104]
        movzx   eax, word ptr [0x30104]
        add     edi, eax
        add     edi, [0x20FFE]
        call    slow
        fist    dword ptr [0x24FFD]             # m32 integer crossing into 25000h
        fstp    dword ptr [0x30108]
        add     edi, [0x30108]
        add     edi, [0x24FFD]
        call    slow
        fnstsw  [0x25FFF]                       # m16 crossing into 26000h
        fldz
        fistp   dword ptr [0x3010C]
        add     edi, [0x3010C]
        movzx   eax, word ptr [0x25FFF]
        and     eax, 0x7D00
        add     edi, eax
        rol     edi, 1
        pop     ecx
        inc     ecx
        cmp     ecx, 8
        jne     round
        jmp     9f
        # a chain the FPU takes hundreds of cycles for (nothing stored: W does not wait for it); the stack as it was
slow:   fbld    tbyte ptr [0x30040]
        fsqrt
        fbld    tbyte ptr [0x30050]
        fsqrt
        fdivp   st(1), st
        fld     dword ptr [0x30060]
        fxch    st(1)
        fprem
        fsqrt
        fdiv    dword ptr [0x30060]
        fstp    st(0)
        fstp    st(0)
        ret
9:      mov     ebx, edx
        mov     ecx, ebp
        # back to real mode
        mov     eax, cr0
        and     eax, 0x7FFFFFFF
        mov     cr0, eax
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
        ljmp    0xF000, OFFSET 4f
4:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .code32
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF              # 30 code16, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
        .quad   0x00CF92024000FFFF              # 40 data32, base 24000h
gdt_end:
        .org    0x8200                          # the IDT: 08 #DF, 0E #PF
idt:    .org    idt + 8 * 8
        .word   0x9200, 0x08, 0x8E00, 0x000F
        .org    idt + 14 * 8
        .word   0x9000, 0x08, 0x8E00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .org    0x9000                          # #PF: map CR2's page, count, retry
pf:     push    eax
        mov     eax, cr2
        shr     eax, 12
        or      dword ptr [PT + eax * 4], 1
        shl     eax, 12
        invlpg  [eax]
        add     ebp, esi
        add     ebp, edi
        add     ebp, ecx
        add     edx, 0x01000000
        pop     eax
        add     esp, 4                          # the error code
        iretd
        .org    0x9200                          # #DF (wrong): stop here
df:     mov     ecx, 0xDFDFDFDF
        jmp     df
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
