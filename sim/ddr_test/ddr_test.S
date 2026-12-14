# DDR3 memory test ROM (64 KB image; the boot loader copies it to 0xF0000).
#
# Everything here already runs out of DDR3. In 32-bit flat protected mode, with the
# L1 caches on (so reads are 4-dword line fills) and WBINVD before every check
# (so the checks read DDR3, not the cache):
#   1. address lines: a marker at 0 and at 2^k (k = 4..26), all distinct addresses
#   2. sub-dword and unaligned writes, including dwords that straddle 16-byte lines
#   3. rep movsd / repe cmpsd: copy the ROM to 0x500000 and compare
#   4. block fill + verify, BLOCK_SIZE bytes from 0x100000 (address-dependent pattern)
# Console: I/O 0x8888. Exit: I/O 0x888C (AL = code: 0 pass, else the failing test).
#
# BLOCK_SIZE defaults to 64 KB (simulation); the board build uses --defsym for 127 MB.

        .intel_syntax noprefix
        .set ROM_BASE, 0xF0000
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .ifndef BLOCK_SIZE
        .set BLOCK_SIZE, 0x10000
        .endif
        .set BLOCK_BASE, 0x00100000
        .set PATTERN, 0xA5C3F00F

        .text
        .code16
        .globl _start
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax

        lea     si, msg_hello
        call    puts16

        lgdt    cs:gdt_ptr
        mov     eax, cr0
        or      al, 1
        and     eax, 0x9FFFFFFF         # CD = NW = 0: caches on, write-through
        mov     cr0, eax
        .byte   0x66, 0xEA              # ljmp 0x08:(ROM_BASE + pm32)
        .long   ROM_BASE + pm32
        .word   0x08

puts16:                                 # DS:SI -> NUL-terminated string
        push    ax
        push    dx
        mov     dx, DBG_PORT
1:      lodsb
        test    al, al
        jz      2f
        out     dx, al
        jmp     1b
2:      pop     dx
        pop     ax
        ret

# ---- 32-bit protected mode ------------------------------------------------------
        .code32
pm32:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x80000

        mov     esi, offset ROM_BASE + msg_pm
        call    puts32

# ---- 1. address lines -------------------------------------------------------------
        mov     dword ptr [0x00000000], 0xBA5EBA5E
        mov     ecx, 4
3:      call    addr_of_bit             # ecx = k -> edi = address
        mov     eax, ecx
        or      eax, 0x5EED0000         # marker: 0x5EED00kk
        mov     [edi], eax
        inc     ecx
        cmp     ecx, 27
        jb      3b

        wbinvd
        mov     bl, 1
        cmp     dword ptr [0x00000000], 0xBA5EBA5E
        jne     fail_at_base
        mov     ecx, 4
4:      call    addr_of_bit
        mov     eax, ecx
        or      eax, 0x5EED0000
        cmp     [edi], eax
        jne     fail_bit
        inc     ecx
        cmp     ecx, 27
        jb      4b
        mov     esi, offset ROM_BASE + msg_addr
        call    puts32

# ---- 2. sub-dword and unaligned writes ------------------------------------------------
        mov     edi, 0x00300000
        xor     eax, eax
        mov     ecx, 16
        rep stosd                               # 64 zero bytes
        mov     edi, 0x00300000
        mov     dword ptr [edi + 0x00], 0x11223344
        mov     byte  ptr [edi + 0x05], 0xAA
        mov     byte  ptr [edi + 0x06], 0xBB
        mov     word  ptr [edi + 0x0A], 0xCCDD
        mov     dword ptr [edi + 0x0E], 0x55667788  # straddles the 0x10 line boundary
        mov     dword ptr [edi + 0x1F], 0x99AABBCC  # straddles 0x20, odd address

        wbinvd
        mov     bl, 2
        lea     esi, [ROM_BASE + expect2]
        xor     ecx, ecx
5:      mov     eax, [edi + ecx * 4]
        cmp     eax, [esi + ecx * 4]
        jne     fail_sub
        inc     ecx
        cmp     ecx, 10
        jb      5b
        wbinvd
        cmp     dword ptr [edi + 0x0E], 0x55667788
        jne     fail
        cmp     dword ptr [edi + 0x1F], 0x99AABBCC
        jne     fail
        cmp     word  ptr [edi + 0x0F], 0x6677
        jne     fail
        mov     esi, offset ROM_BASE + msg_sub
        call    puts32

# ---- 3. rep movsd / repe cmpsd --------------------------------------------------------
        mov     esi, ROM_BASE
        mov     edi, 0x00500000
        mov     ecx, 0x10000 / 4
        rep movsd
        wbinvd
        mov     bl, 3
        mov     esi, ROM_BASE
        mov     edi, 0x00500000
        mov     ecx, 0x10000 / 4
        repe cmpsd
        jne     fail
        mov     esi, offset ROM_BASE + msg_copy
        call    puts32

# ---- 4. block fill + verify -------------------------------------------------------------
        mov     esi, offset ROM_BASE + msg_block
        call    puts32
        mov     eax, BLOCK_SIZE
        call    hex32
        mov     esi, offset ROM_BASE + msg_bytes
        call    puts32

        mov     edi, BLOCK_BASE
6:      mov     eax, edi
        rol     eax, 13
        xor     eax, PATTERN
        mov     [edi], eax
        add     edi, 4
        test    edi, 0x00FFFFFF                 # progress dot every 16 MB
        jnz     7f
        call    dot
7:      cmp     edi, BLOCK_BASE + BLOCK_SIZE
        jb      6b
        mov     esi, offset ROM_BASE + msg_written
        call    puts32

        wbinvd
        mov     bl, 4
        mov     edi, BLOCK_BASE
8:      mov     eax, edi
        rol     eax, 13
        xor     eax, PATTERN
        cmp     [edi], eax
        jne     fail_dump
        add     edi, 4
        test    edi, 0x00FFFFFF
        jnz     9f
        call    dot
9:      cmp     edi, BLOCK_BASE + BLOCK_SIZE
        jb      8b
        mov     esi, offset ROM_BASE + msg_verified
        call    puts32

        mov     esi, offset ROM_BASE + msg_pass
        call    puts32
        xor     al, al
        jmp     sim_exit

# ---- failures -----------------------------------------------------------------------------
# fail_dump: edi = address, eax = expected value, bl = test number
fail_at_base:                           # an address line aliased onto address 0
        mov     esi, offset ROM_BASE + msg_alias
        call    puts32
        xor     edi, edi
        mov     eax, 0xBA5EBA5E
        jmp     fail_dump
fail_bit:
        mov     esi, offset ROM_BASE + msg_bit
        call    puts32
        push    eax
        mov     eax, ecx
        call    hex32
        call    nl
        pop     eax
        jmp     fail_dump
fail_sub:
        lea     edi, [edi + ecx * 4]
        mov     eax, [esi + ecx * 4]
fail_dump:
        mov     esi, offset ROM_BASE + msg_at
        call    puts32
        xchg    eax, edi
        call    hex32
        xchg    eax, edi
        mov     esi, offset ROM_BASE + msg_exp
        call    puts32
        call    hex32
        mov     esi, offset ROM_BASE + msg_got
        call    puts32
        mov     eax, [edi]
        call    hex32
        call    nl
fail:
        mov     esi, offset ROM_BASE + msg_fail
        call    puts32
        mov     al, bl
sim_exit:
        mov     dx, SIM_PORT
        out     dx, al
11:     hlt
        jmp     11b

# ---- helpers ----------------------------------------------------------------------------
addr_of_bit:                            # ecx = k -> edi = 2^k
        mov     edi, 1
        shl     edi, cl
        ret

puts32:                                 # ESI -> NUL-terminated string (flat)
        push    eax
        push    edx
        mov     dx, DBG_PORT
13:     lodsb
        test    al, al
        jz      14f
        out     dx, al
        jmp     13b
14:     pop     edx
        pop     eax
        ret

hex32:                                  # print EAX as 8 hex digits
        push    eax
        push    ebx
        push    ecx
        push    edx
        mov     ebx, eax
        mov     ecx, 8
        mov     dx, DBG_PORT
15:     rol     ebx, 4
        mov     al, bl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     16f
        add     al, 'A' - '9' - 1
16:     out     dx, al
        loop    15b
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        ret

dot:
        push    eax
        push    edx
        mov     dx, DBG_PORT
        mov     al, '.'
        out     dx, al
        pop     edx
        pop     eax
        ret

nl:
        push    eax
        push    edx
        mov     dx, DBG_PORT
        mov     al, 10
        out     dx, al
        pop     edx
        pop     eax
        ret

# ---- data ---------------------------------------------------------------------------------
        .p2align 3
gdt:
        .quad   0                       # null
        .quad   0x00CF9A000000FFFF      # 0x08: code, base 0, 4 GB, 32-bit
        .quad   0x00CF92000000FFFF      # 0x10: data, base 0, 4 GB
gdt_end:
gdt_ptr:
        .word   gdt_end - gdt - 1
        .long   ROM_BASE + gdt

        .p2align 2
expect2:                                # test 2: dwords at 0x300000 + 4*i after the writes
        .long   0x11223344, 0x00BBAA00, 0xCCDD0000, 0x77880000
        .long   0x00005566, 0x00000000, 0x00000000, 0xCC000000
        .long   0x0099AABB, 0x00000000

msg_hello:    .asciz "\nDDR3 test (running from DDR3)\n"
msg_pm:       .asciz "protected mode, caches on\n"
msg_addr:     .asciz "address lines 4..26 ok\n"
msg_sub:      .asciz "byte/word/unaligned writes ok\n"
msg_copy:     .asciz "64 KB rep movsd + repe cmpsd ok\n"
msg_block:    .asciz "block test: 0x"
msg_bytes:    .asciz " bytes from 0x00100000\n"
msg_written:  .asciz " written\n"
msg_verified: .asciz " verified\n"
msg_alias:    .asciz "address line alias: base overwritten\n"
msg_bit:      .asciz "address line bad: bit 0x"
msg_at:       .asciz "at 0x"
msg_exp:      .asciz " expected 0x"
msg_got:      .asciz " got 0x"
msg_pass:     .asciz "PASS\n"
msg_fail:     .asciz "FAIL\n"

        .code16                         # the reset vector runs in real mode
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
