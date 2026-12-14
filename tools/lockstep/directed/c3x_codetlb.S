# Core 3 (85 MHz timing, fix 2: the code fetch's own TLB read port): code page look-ups while E holds stores and the
# TLB changes under the fetch. Paging: 0-4 MB identity (user), linear 400000h + k * 1000h -> 40000h + k * 1000h
# (user; k = 0..7), 408000h -> 48000h supervisor.
#   A: a loop whose body crosses 401000h, storing every few instructions (code look-ups while E holds a store);
#   B: far CALL / RETF through four code pages in four TLB sets (400800h -> 401800h -> 402800h -> 403800h), each
#      storing; run four times;
#   C: INVLPG of the running code page (406000h, the code goes on in it); a PTE change of 407000h (two code versions)
#      with INVLPG, then back with a CR3 reload;
#   D: ring 3 calls 408000h (a supervisor page): #PF (the handler takes the error code and CR2, then ends the test).
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
# copy blob [s, e) to physical d
        .macro  COPY s, e, d
        mov     esi, OFFSET \s + B
        mov     edi, \d
        mov     ecx, \e - \s
        rep     movsb
        .endm
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ax, 0x28
        ltr     ax
        # page tables
        mov     edi, 0x20000
        mov     ecx, 3072
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21007
        mov     dword ptr [0x20004], 0x22007
        mov     edi, 0x21000
        mov     eax, 7
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     edi, 0x22000
        mov     eax, 0x40007
        mov     ecx, 8
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     dword ptr [0x22020], 0x48003    # 408000h: supervisor
        # the code
        mov     edi, 0x40000
        mov     ecx, 0x2800
        mov     eax, 0xCCCCCCCC
        rep     stosd
        COPY    blob_a, blob_a_end, 0x40FE0
        COPY    blob_b0, blob_b0_end, 0x40800
        COPY    blob_b1, blob_b1_end, 0x41800
        COPY    blob_b2, blob_b2_end, 0x42800
        COPY    blob_b3, blob_b3_end, 0x43800
        COPY    blob_c, blob_c_end, 0x46000
        COPY    blob_v1, blob_v1_end, 0x47000
        COPY    blob_v2, blob_v2_end, 0x49000
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     3f
3:      # A
        mov     eax, 0x01234567
        mov     edi, 0x405000
        mov     edx, 0x400FE0
        call    edx
        mov     edx, 0x400FE0
        call    edx
        # B
        xor     esi, esi
        mov     ebp, 0x405800
        mov     ecx, 4
4:      .byte   0x9A                            # lcall 08:400800h
        .long   0x400800
        .word   0x08
        loop    4b
        # C
        mov     edx, 0x406000
        call    edx
        mov     ebx, eax
        mov     edx, 0x407000
        call    edx                             # version 1
        add     ebx, eax
        mov     dword ptr [0x2201C], 0x49007    # 407000h -> 49000h (version 2)
        invlpg  [0x407000]
        call    edx
        add     ebx, eax
        call    edx
        add     ebx, eax
        mov     dword ptr [0x2201C], 0x47007    # back to version 1, CR3 reload
        mov     eax, cr3
        mov     cr3, eax
        call    edx
        add     ebx, eax
        # D: to ring 3, which calls the supervisor page
        push    0x23                            # SS ESP EFLAGS CS EIP
        push    0x6000
        push    0x0002
        push    0x1B
        push    OFFSET r3 + B
        iretd
r3:     mov     ax, 0x23
        mov     ds, ax
        mov     es, ax
        mov     ecx, 0x33333333
        mov     edx, 0x408000
        call    edx                             # #PF
        mov     ecx, 0xBADBAD                   # (not reached)
        jmp     r3

# A: at 400FE0h, the loop body crosses 401000h; stores at EDI
blob_a: mov     ecx, 40
6:      mov     [edi], eax
        add     eax, 0x01010101
        add     edi, 4
        nop
        nop
        xor     ebx, eax
        mov     [edi], ebx
        add     edi, 4
        rol     eax, 1
        mov     [edi - 6], ax
        lea     edx, [eax + ebx]
        nop
        dec     ecx
        jnz     6b
        ret
blob_a_end:
# B: page k: count, store, far call to page k + 1, RETF
blob_b0: inc    esi
        mov     [ebp], esi
        .byte   0x9A
        .long   0x401800
        .word   0x08
        add     esi, esi
        retf
blob_b0_end:
blob_b1: inc    esi
        mov     [ebp + 4], esi
        .byte   0x9A
        .long   0x402800
        .word   0x08
        add     esi, 3
        retf
blob_b1_end:
blob_b2: inc    esi
        mov     [ebp + 8], esi
        .byte   0x9A
        .long   0x403800
        .word   0x08
        xor     esi, 0x55
        retf
blob_b2_end:
blob_b3: inc    esi
        mov     [ebp + 12], esi
        add     esi, 0x77
        retf
blob_b3_end:
# C: INVLPG of its own page while it runs
blob_c: mov     eax, 0x11
        invlpg  [0x406000]
        add     eax, 0x22
        mov     [0x405900], eax
        invlpg  [0x406100]
        add     eax, 0x33
        nop
        nop
        invlpg  [0x406000]
        add     eax, 0x44
        ret
blob_c_end:
blob_v1: mov    eax, 1
        ret
blob_v1_end:
blob_v2: mov    eax, 2
        ret
blob_v2_end:

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 1B code32 ring 3
        .quad   0x00CFF2000000FFFF              # 23 data32 ring 3
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
gdt_end:
        .org    0x8200                          # the IDT: 0E #PF
idt:    .org    idt + 14 * 8
        .word   0x9000, 0x08, 0x8E00, 0x000F                 # (pfh at F9000h)
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .code32
        .org    0x9000
pfh:    pop     edx                             # #PF: the error code, CR2; end
        mov     ebp, cr2
        mov     ax, 0x10
        mov     ds, ax
        mov     eax, cr0
        and     eax, 0x7FFFFFFF
        mov     cr0, eax
        jmp     5f
5:      mov     al, 0xEE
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
