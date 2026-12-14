# Core 2, chunk C3 part 1 (real mode): MUL/IMUL/DIV/IDIV, IMUL 2/3-operand, shifts and rotates,
# SHLD/SHRD, BT/BTS/BTR/BTC, BSF/BSR, BSWAP, BCD, LAHF/SAHF, PUSHF/POPF, PUSHA/POPA, ENTER/LEAVE,
# LOOP/LOOPE/LOOPNE/JCXZ, XLAT, CMPXCHG, XADD, BOUND (in range).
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
        mov     ax, 0x1000
        mov     ds, ax
        mov     bx, 0x100
        mov     dword ptr [bx], 0x87654321
        mov     dword ptr [bx+4], 0x0000ff00
        # multiply / divide
        mov     al, 0x35
        mov     cl, 0x12
        mul     cl
        mov     ax, 0x1234
        mov     cx, 0x5678
        mul     cx
        mov     eax, 0x12345678
        mov     ecx, 0x9abcdef0
        mul     ecx
        mov     al, -5
        mov     cl, 7
        imul    cl
        mov     eax, -100000
        imul    dword ptr [bx]
        mov     ax, 1000
        mov     cl, 7
        div     cl
        mov     dx, 0x0012
        mov     ax, 0x3456
        mov     cx, 0x1000
        div     cx
        mov     edx, 0
        mov     eax, 1000000
        mov     ecx, -7
        mov     edx, -1
        mov     eax, -1000000
        idiv    ecx
        mov     ax, -300
        mov     cl, 7
        idiv    cl
        mov     edx, 0
        mov     eax, 0x80000000
        div     dword ptr [bx+4]
        imul    ax, cx, 300
        imul    ecx, dword ptr [bx], -3
        imul    edx, eax
        imul    si, word ptr [bx+2]
        # shifts / rotates
        mov     eax, 0x81234567
        shl     eax, 1
        shr     eax, 3
        sar     eax, 4
        rol     ax, 5
        ror     al, 3
        rcl     eax, 1
        rcr     ax, 7
        mov     cl, 0
        shl     eax, cl
        mov     cl, 33
        shr     eax, cl
        mov     cl, 9
        rol     word ptr [bx], cl
        sar     byte ptr [bx+1], 1
        shl     dword ptr [bx+4], 4
        mov     edx, 0xf0f0f0f0
        shld    eax, edx, 8
        shrd    ax, dx, 5
        mov     cl, 12
        shld    [bx], edx, cl
        shrd    dword ptr [bx+4], eax, cl
        # bit operations
        mov     eax, 0x00010080
        bt      eax, 7
        bts     eax, 9
        btr     eax, 16
        btc     ax, 3
        mov     ecx, 35
        bt      [bx], ecx
        bts     dword ptr [bx], ecx
        mov     ecx, -3
        btr     dword ptr [bx+4], ecx
        mov     cx, 20
        btc     word ptr [bx], cx
        bsf     edx, eax
        bsr     cx, ax
        xor     esi, esi
        bsf     edi, esi
        bsr     edx, dword ptr [bx]
        bswap   eax
        bswap   edx
        # BCD
        mov     al, 0x38
        add     al, 0x47
        daa
        mov     al, 0x21
        sub     al, 0x35
        das
        mov     ax, 0x0109
        add     al, 0x08
        aaa
        mov     ax, 0x0203
        sub     al, 0x05
        aas
        mov     al, 77
        aam
        mov     ax, 0x0705
        aad
        mov     al, 0x99
        aam     16
        mov     ax, 0x0306
        aad     7
        # flags transfers
        mov     ah, 0xd5
        sahf
        lahf
        pushf
        pushfd
        mov     ax, 0x0cd5
        push    ax
        popf
        lahf
        popfd
        popf
        # PUSHA / POPA
        mov     eax, 1
        mov     ecx, 2
        mov     edx, 3
        mov     esi, 6
        mov     edi, 7
        mov     ebp, 0x6f80
        pusha
        mov     eax, 0x55
        pushad
        xor     eax, eax
        mov     ecx, eax
        popad
        popa
        # ENTER / LEAVE (levels 0-3)
        mov     ebp, 0x6f80
        enter   8, 0
        leave
        enter   4, 1
        leave
        enter   16, 3
        mov     ax, [bp-2]
        mov     dx, [bp-4]
        leave
        enterd  8, 2
        leaved
        # loops
        mov     cx, 5
        xor     ax, ax
1:      add     ax, cx
        loop    1b
        mov     cx, 10
        mov     dx, 0
2:      inc     dx
        cmp     dx, 4
        loopne  2b
        mov     cx, 3
3:      cmp     ax, ax
        loope   3b
        xor     cx, cx
        jcxz    4f
        mov     si, 0xdead
4:      mov     ecx, 0x10000
        jcxz    5f
        mov     si, 0xbeef
5:      # XLAT
        mov     byte ptr [bx+0x25], 0x5a
        mov     al, 0x25
        xlat
        # CMPXCHG / XADD
        mov     eax, 0x87654321
        mov     ecx, 0x11111111
        cmpxchg [bx], ecx
        cmpxchg [bx], ecx
        mov     dl, 0x33
        mov     al, 0x33
        cmpxchg dl, cl
        cmpxchg dl, cl
        mov     eax, 5
        mov     edx, 7
        xadd    eax, edx
        xadd    [bx+4], eax
        xadd    cl, cl
        # BOUND (in range)
        mov     word ptr [bx+0x30], -5
        mov     word ptr [bx+0x32], 100
        mov     ax, 50
        bound   ax, [bx+0x30]
        mov     ax, -5
        bound   ax, [bx+0x30]
        mov     eax, [bx]
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
