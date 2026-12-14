# Core 3 (new) step 2: PUSHA / POPA, ENTER (levels 0 / 1 / 3, 16 and 32 bits) / LEAVE, PUSHF / POPF, LAHF / SAHF, PUSH / POP / CALL memory, XCHG, XADD, CMPXCHG, LOCK.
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
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebp, 0x6800
        mov     eax, 0x11111111
        mov     ebx, 0x22222222
        mov     ecx, 0x33333333
        mov     edx, 0x44444444
        mov     esi, 0x55555555
        mov     edi, 0x66666666
        pushad
        add     eax, 1
        xor     ebx, ebx
        popad
        pushaw
        mov     ax, 7
        popaw
        enter   16, 0
        mov     [ebp-4], eax
        leave
        enter   8, 1
        mov     eax, [ebp-4]
        mov     ebx, [ebp-8]
        leave
        push    ebp
        mov     ebp, esp
        enter   12, 3
        mov     eax, [ebp-4]
        mov     ebx, [ebp-8]
        mov     ecx, [ebp-12]
        mov     edx, [ebp-16]
        leave
        pop     ebp
        .byte   0x66
        enter   4, 2
        mov     ax, [ebp-2]
        .byte   0x66
        leave
        # pushf / popf / lahf / sahf
        stc
        pushfd
        pop     eax
        and     eax, 0x8d5
        push    eax
        popfd
        lahf
        mov     ah, 0xd5
        sahf
        pushfw
        popfw
        lahf
        # push / pop memory, call memory
        mov     esi, 0x30000
        mov     dword ptr [esi], 0x12345678
        push    dword ptr [esi]
        pop     dword ptr [esi+4]
        mov     eax, [esi+4]
        push    word ptr [esi+2]
        pop     word ptr [esi+8]
        mov     ebx, [esi+8]
        push    dword ptr [esi]
        pop     ebx
        mov     dword ptr [esi+12], OFFSET 3f + 0xF0000
        call    [esi+12]
        jmp     4f
3:      add     eax, 5
        ret
4:      lea     ecx, 3b + 0xF0000
        call    ecx
        # xchg / xadd / cmpxchg
        mov     eax, 1
        mov     ebx, 2
        xchg    eax, ebx
        xchg    ecx, eax
        xchg    bl, bh
        xchg    ax, dx
        xchg    [esi], edx
        mov     edi, [esi]
        xchg    [esi], cl
        mov     edi, [esi]
        mov     eax, 10
        mov     ebx, 20
        xadd    eax, ebx
        xadd    [esi], eax
        mov     edi, [esi]
        xadd    bl, bh
        mov     eax, 5
        mov     ebx, 5
        mov     ecx, 9
        cmpxchg ebx, ecx
        cmpxchg ebx, ecx
        mov     dword ptr [esi], 9
        mov     eax, 9
        cmpxchg [esi], edx
        mov     edi, [esi]
        cmpxchg [esi], ecx
        mov     edi, [esi]
        cmpxchg bl, cl
        lock add [esi], eax
        mov     edi, [esi]
        # chains through the temporaries
        mov     eax, 3
        xchg    eax, ebx
        add     eax, ebx
        xadd    eax, ebx
        add     ebx, eax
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
