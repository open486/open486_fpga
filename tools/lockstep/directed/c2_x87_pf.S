# Directed lockstep test (core 2 board bug, 19 Nov 2026): x87 memory operands on not-present pages.
# CrystalMark's FPU test froze the board: FSTP m32 into a freshly allocated page (Windows maps pages on
# first touch) - core 2 had no fault path for the x87 pieces, so W waited for the write forever. Now a
# faulting piece aborts the instruction (the FPU restores its state, the pop of a store included) and
# raises #PF; the handler maps the page and the instruction runs again.
# Paging on, identity map of the first 4 MB; pages 20000h-23000h start not present; the #PF handler
# sets the present bit of CR2's page and counts the faults in EBP.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_x87_pf.S real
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
        and     dword ptr [PT + 0x20 * 4], ~1
        and     dword ptr [PT + 0x21 * 4], ~1
        and     dword ptr [PT + 0x22 * 4], ~1
        and     dword ptr [PT + 0x23 * 4], ~1
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      xor     ebp, ebp
        fninit
        # 1. FSTP m32 into a not-present page (CrystalMark's case), in a loop like its fill
        fld1
        fld1
        faddp   st(1), st                       # 2.0
        mov     edi, 0x20000
        xor     esi, esi
3:      fld     st(0)
        fmul    dword ptr [B + three]
        fstp    dword ptr [edi + esi * 4]       # first one faults
        inc     esi
        cmp     esi, 4
        jb      3b
        mov     eax, [0x20000]
        mov     ebx, [0x2000C]
        # 2. FLD m64 from a not-present page (whatever is there: zero)
        fld     qword ptr [0x21000]
        fstp    st(0)
        # 3. FSTP m80 across into a not-present page (the second part faults)
        fldpi
        fstp    tbyte ptr [0x22FFC]
        mov     ecx, [0x22FFC]
        mov     edx, [0x23000]
        movzx   esi, word ptr [0x23004]
        # 4. FIST m16 / FNSTSW m16 / FILD m32 to fresh memory in mapped pages, FPU state intact?
        fstp    st(0)                           # the 2.0
        fnstsw  ax
        mov     edi, eax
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
three:  .float  3.0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF              # 30 code16, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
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
        inc     ebp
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
