# Core 3: VGA planar ordering with paging on, the window reached through another linear address (c3_mem's `ucw`
# path: c3_dmem cannot tell from the linear address). Not a lockstep test. Assemble with --defsym VB=0x400000 (the
# window through PT1: linear 400000h + n * 1000h -> A0000h + n * 1000h) or VB=0xA0000 (identity, what c3_dmem holds
# itself); both must end with the same hashes (EAX..EDX: planes 0-3 of 0000-07FF and 8000-80FF, ESI: store-then-read).
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .ifndef VB
        .set VB, 0x400000
        .endif
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     dx, 0x3C4
        mov     ax, 0x0604
        out     dx, ax
        mov     ax, 0x0F02
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0506
        out     dx, ax
        mov     ax, 0x0005
        out     dx, ax
        mov     ax, 0xFF08
        out     dx, ax
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # page directory 20000h: 0 -> PT0 (identity 0-4 MB), 1 -> PT1 (400000h + n * 1000h -> A0000h + n * 1000h)
        mov     edi, 0x20000
        mov     ecx, 3072
        xor     eax, eax
        rep stosd
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20004], 0x22003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     edi, 0x22000
        mov     eax, 0xA0003
        mov     ecx, 16
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     3f
3:      # background EEh, then the source pattern at VB + 8000h (plane p byte i = i * 3 + p * 47h, map mask per plane)
        mov     edi, VB
        mov     ecx, 0x800
        mov     al, 0xEE
        rep stosb
        xor     ebx, ebx
p1:     xor     ecx, ecx
p1p:    mov     dx, 0x3C4
        mov     ah, 1
        shl     ah, cl
        mov     al, 2
        out     dx, ax
        mov     al, cl
        mov     ah, 0x47
        mul     ah
        lea     edx, [ebx + ebx * 2]
        add     al, dl
        mov     byte ptr [ebx + VB + 0x8000], al
        inc     ecx
        cmp     ecx, 4
        jb      p1p
        inc     ebx
        cmp     ebx, 0x100
        jb      p1
        mov     dx, 0x3C4
        mov     ax, 0x0F02
        out     dx, ax
        # latch copies, write mode 1
        mov     dx, 0x3CE
        mov     ax, 0x0105
        out     dx, ax
        mov     esi, VB + 0x8000
        mov     edi, VB
        mov     ecx, 0x100
        rep movsb
        mov     esi, VB + 0x8000
        mov     edi, VB + 0x400
        mov     ecx, 0x100
lc1:    mov     al, [esi]
        mov     [edi], al
        inc     esi
        inc     edi
        loop    lc1
        # store then read, write mode 0: plane p + 1 written, plane p read (forwarding would give the stored byte)
        mov     ax, 0x0005
        out     dx, ax
        xor     ebx, ebx
s3a:    mov     dx, 0x3CE
        mov     ah, bl
        mov     al, 4
        out     dx, ax
        mov     dx, 0x3C4
        lea     ecx, [ebx + 1]
        and     ecx, 3
        mov     ah, 1
        shl     ah, cl
        mov     al, 2
        out     dx, ax
        mov     al, bl
        add     al, 0xA5
        mov     [ebx + VB + 0x700], al
        mov     al, [ebx + VB + 0x700]
        mov     [ebx + 0x6000], al
        inc     ebx
        cmp     ebx, 4
        jb      s3a
        mov     ax, 0x0F02
        out     dx, ax
        # read back through the identity window
        xor     ebx, ebx
rb:     mov     dx, 0x3CE
        mov     ah, bl
        mov     al, 4
        out     dx, ax
        xor     edx, edx
        mov     esi, 0xA0000
        mov     ecx, 0x800
rb1:    rol     edx, 5
        movzx   eax, byte ptr [esi]
        add     edx, eax
        inc     esi
        loop    rb1
        mov     esi, 0xA8000
        mov     ecx, 0x100
rb2:    rol     edx, 5
        movzx   eax, byte ptr [esi]
        add     edx, eax
        inc     esi
        loop    rb2
        mov     [ebx * 4 + 0x6100], edx
        inc     ebx
        cmp     ebx, 4
        jb      rb
        mov     eax, [0x6100]
        mov     ebx, [0x6104]
        mov     ecx, [0x6108]
        mov     esi, [0x6000]
        mov     dx, SIM_PORT
        push    eax
        xor     al, al
        out     dx, al
        pop     eax
        mov     edx, [0x610C]
done:   hlt
        jmp     done
        .org    0xFFF0
        .code16
        ljmp    0xF000, _start
        .org    0x10000
