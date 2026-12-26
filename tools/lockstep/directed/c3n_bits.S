# Core 3 (new) step 2: BT / BTS / BTR / BTC (register, immediate, memory with register offset), BSF / BSR, BSWAP, SETcc, RCL / RCR, SHLD / SHRD, CBW..CDQ, MOVZX / MOVSX, XLAT, LOOP / LOOPcc / JCXZ, BOUND, CPUID, IN / OUT, prefixes.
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
        mov     fs, ax                          # (fs: / gs: at 30000h below: over the real-mode limit)
        mov     gs, ax
        mov     esp, 0x7000
        mov     esi, 0x30000
        mov     dword ptr [esi], 0x80000001
        mov     dword ptr [esi+4], 0x00f00000
        mov     dword ptr [esi-4], 0x12345678
        mov     eax, 0x12345678
        bt      eax, 3
        bts     eax, 0
        btr     eax, 4
        btc     eax, 31
        mov     ecx, 35
        bt      eax, ecx
        bts     ax, cx
        bt      dword ptr [esi], 31
        btc     dword ptr [esi], 1
        mov     ecx, 52
        bt      [esi], ecx
        bts     [esi], ecx
        mov     ebx, [esi+4]
        mov     ecx, -3
        bt      [esi], ecx
        btr     [esi], ecx
        mov     ebx, [esi-4]
        mov     cx, 20
        btc     word ptr [esi], cx
        mov     ebx, [esi]
        bsf     eax, ebx
        bsr     edx, ebx
        mov     ecx, 0
        bsf     eax, ecx
        bsr     ax, word ptr [esi+4]
        bsf     eax, dword ptr [esi+4]
        bswap   ebx
        bswap   eax
        # setcc
        cmp     eax, ebx
        setb    cl
        setg    ch
        setz    dl
        setnz   dh
        setbe   byte ptr [esi]
        mov     ebx, [esi]
        # shifts / rotates through the slow unit
        mov     eax, 0x81234567
        stc
        rcl     eax, 1
        rcr     eax, 3
        mov     cl, 9
        rcl     ax, cl
        rcr     al, cl
        rcl     dword ptr [esi], 5
        mov     ebx, [esi]
        mov     edx, 0xfedcba98
        shld    eax, edx, 8
        shrd    eax, edx, 12
        mov     cl, 10
        shld    ax, dx, cl
        mov     cl, 20
        shrd    [esi], edx, cl
        mov     ebx, [esi]
        shld    [esi], edx, 4
        mov     ebx, [esi]
        # extends
        mov     eax, 0x8081
        cbw
        cwde
        cdq
        mov     ax, 0x7fff
        cwd
        movzx   ebx, al
        movsx   ebx, ah
        movsx   ecx, word ptr [esi]
        movzx   cx, byte ptr [esi+3]
        movsx   dx, dl
        # xlat
        mov     ebx, 0x30000
        mov     dword ptr [ebx], 0x44332211
        mov     eax, 0x1234502
        xlatb
        mov     al, 1
        xlat    byte ptr fs:[ebx]
        # loops
        mov     ecx, 5
        xor     eax, eax
1:      inc     eax
        loop    1b
        mov     ecx, 10
2:      inc     eax
        cmp     eax, 8
        loopne  2b
        mov     ecx, 10
3:      cmp     eax, 8
        loope   3b
        xor     ecx, ecx
        jecxz   4f
        inc     eax
4:      mov     ecx, 0x10000
        .byte   0x67
        jcxz    5f
        inc     eax
5:      mov     ecx, 0x10003
6:      inc     edx
        .byte   0x67
        loop    6b
        mov     edx, ecx
        # bound (in range), cpuid, in / out
        mov     dword ptr [esi], -5
        mov     dword ptr [esi+4], 100
        mov     eax, 50
        bound   eax, [esi]
        mov     eax, -5
        bound   eax, [esi]
        xor     eax, eax
        cpuid
        # (leaf 1: core 2's values, 486DX4 with FPU; QEMU reports its own feature bits)
        mov     dx, 0x100
        in      al, dx
        in      ax, dx
        in      eax, dx
        add     eax, ebx
        mov     al, 0x33
        out     0x80, al
        # prefixes
        mov     eax, 0x12345678
        add     ax, 0x1111
        lock or dword ptr [esi], 3
        mov     ebx, fs:[esi]
        mov     ebx, gs:[esi+4]
        mov     ebx, ss:[esi+4]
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
