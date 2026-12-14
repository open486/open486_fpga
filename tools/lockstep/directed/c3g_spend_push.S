# Gate: a code line miss held by c3_mem's `spend` while the store queue is backed up with stores into a page code was
# read from (cfilt): before F_FINV, iq (icache invalidations) was not emptied while the fetcher waited, stores were
# refused at iq_n > 4, the store queue never emptied, `spend` never cleared - a deadlock (C3h1 on the board: Win95's
# splash in HMA code with PUSHes into the stack page sharing the code page's spend bit; Quake; TopBench).
# Here: routines of 120 PUSHes (dense: the write buffer cannot keep up) copied to fresh lines of 86000h (the stack's
# page) and of 23000h (another page with the same spend bit), each called once.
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
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
rtn:
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        add     esp, 480
        add     esi, eax
        rol     esi, 1
        ret
rtn_end:
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        xor     ebx, ebx
1:      mov     edi, ebx
        shl     edi, 8
        add     edi, 0x86000
        mov     esi, offset rtn + 0xF0000
        mov     ecx, rtn_end - rtn
        rep movsb
        mov     edi, ebx
        shl     edi, 8
        add     edi, 0x23000
        mov     esi, offset rtn + 0xF0000
        mov     ecx, rtn_end - rtn
        rep movsb
        inc     ebx
        cmp     ebx, 12
        jb      1b
        # one routine from 86000h first (code read from the page: cfilt), the stack in it
        mov     esp, 0x86FF0
        xor     esi, esi
        xor     ebx, ebx
2:      lea     eax, [ebx + 0x11]
        lea     ecx, [ebx + 0x77]
        mov     ebp, ebx
        shl     ebp, 8
        add     ebp, 0x86000
        call    ebp
        mov     ebp, ebx
        shl     ebp, 8
        add     ebp, 0x23000
        call    ebp
        inc     ebx
        cmp     ebx, 12
        jb      2b
        mov     eax, esi
        mov     esp, 0x7000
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
