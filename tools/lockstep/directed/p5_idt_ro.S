# Directed lockstep test (pentium_spec.md 7.2: Windows NT's F00F fix-up layout; not CPU586-only): the IDT on a
# read-only page (CR0.WP = 1, the page's PTE R/W = 0). Delivering exceptions only reads the IDT, so vectors 0 (#DE:
# DIV by 0), 1 (#DB: TF single step), 3 (#BP: INT3), 4 (#OF: INTO), 5 (#BR: BOUND) and 6 (#UD: UD2) are delivered as
# usual. A write to the IDT raises #PF (error code 3, CR2). Each handler stub leaves EAX = the vector, EBP = the error
# code, and goes on at the recovery address; ESI collects the vectors (4 bits each).
# tools/lockstep/run.sh tools/lockstep/directed/p5_idt_ro.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set RECOVER, 0x6F0
        .set PD, 0x20000
        .set PT0, 0x21000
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
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, IDT                        # the IDT: a stub per vector
        mov     ecx, 256
        mov     eax, OFFSET B + stubs
1:      mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        mov     edx, eax
        shr     edx, 16
        mov     [edi + 6], dx
        add     eax, 16
        add     edi, 8
        dec     ecx
        jnz     1b
        lidt    [B + idtr]
        mov     dword ptr [RECOVER], 0
        # paging: 0-4 MB identity, the IDT's page (3000h) read-only; WP
        mov     edi, PD
        mov     ecx, 2048
        xor     eax, eax
        rep stosd
        mov     dword ptr [PD], PT0 + 3
        mov     edi, PT0
        mov     eax, 3
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     dword ptr [PT0 + 3 * 4], IDT + 1
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000
        mov     cr0, eax

        xor     esi, esi
        # 0: #DE
        mov     dword ptr [RECOVER], OFFSET B + 3f
        xor     ecx, ecx
        mov     eax, 5
        xor     edx, edx
        div     ecx
3:      call    rec
        # 1: #DB (TF: a trap after the next instruction)
        mov     dword ptr [RECOVER], OFFSET B + 3f
        pushfd
        or      dword ptr [esp], 0x100
        popfd
        nop
        nop
3:      call    rec
        # 3: #BP
        mov     dword ptr [RECOVER], OFFSET B + 3f
        int3
3:      call    rec
        # 4: #OF
        mov     dword ptr [RECOVER], OFFSET B + 3f
        mov     al, 0x7F
        add     al, 1
        into
3:      call    rec
        # 5: #BR
        mov     dword ptr [RECOVER], OFFSET B + 3f
        mov     dword ptr [0x600], 10
        mov     dword ptr [0x604], 20
        mov     ecx, 30
        bound   ecx, [0x600]
3:      call    rec
        # 6: #UD
        mov     dword ptr [RECOVER], OFFSET B + 3f
        ud2
3:      call    rec
        # a write to the IDT: #PF, error code 3 (present, write), CR2
        mov     dword ptr [RECOVER], OFFSET B + 3f
        mov     dword ptr [IDT + 0x80], 0
3:      call    rec
        mov     edx, cr2
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done
rec:    shl     esi, 4
        or      esi, eax
        ret

# the exception stubs (16 bytes each): EAX = the vector, EBP = the error code, back to the recovery address (TF off)
        .p2align 4
stubs:
        .irp    v, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        .if     (\v == 8) || ((\v >= 10) && (\v <= 14)) || (\v == 17)
        .else
        push    0
        .endif
        push    \v
        jmp     xh
        .p2align 4
        .endr
        .rept   224
        push    0
        push    0xFF
        jmp     xh
        .p2align 4
        .endr
xh:     pop     eax                             # the vector
        pop     ebp                             # the error code
        mov     ecx, ss:[RECOVER]
        test    ecx, ecx
        jz      unexp
        mov     dword ptr ss:[RECOVER], 0
        mov     [esp], ecx
        and     dword ptr [esp + 8], ~0x100
        iretd
unexp:  mov     al, 0xBF
        out     0x80, al
4:      hlt
        jmp     4b

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
