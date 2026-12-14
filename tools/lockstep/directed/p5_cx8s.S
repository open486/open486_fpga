# Self-checking simulation test (CPU586, pentium_spec.md 7.2; not lockstep: QEMU faults on the store, after the read,
# and raises #UD for a 66 prefix): CMPXCHG8B m64 across two pages with paging on (CR0.WP = 1). The operand at every
# offset FF8h-FFFh of page A (linear 400000h), page B (401000h) after it, in these scenarios:
#   CPL 0: 0 A and B present and writable; 1 B not present; 2 B read-only; 3 A not present; 4 A read-only
#   CPL 3 (every page user): 5 B supervisor; 6 A supervisor; 7 both user, writable; 8 B user read-only
# EDX:EAX = the operand (the equal case: it would store ECX:EBX). Where a page is bad the instruction must fault
# before it writes anything: memory and EDX:EAX unchanged, #PF with W/R = 1 (both halves are loaded with write
# intent), P = 1 for a protection fault, U/S = 1 at CPL 3, CR2 = the operand's address (A bad) or B's first byte
# (B bad). Where both pages are readable, they are read first (TLB hits for the CMPXCHG8B). FF8h with B bad: no fault, the store done. Then (CPL 0) the 66 prefix (ignored: still 8 bytes, EA + 4).
# POST: B0 = pass; B1 = a fault where none was expected or none where one was; B2 = memory changed by a faulting
# CMPXCHG8B (or not written when it succeeded); B3 = EDX:EAX changed; B4 = the error code; B5 = CR2; B6 = the 66
# prefix case; BF = an unexpected exception. [0x710] = the case (offset | scenario << 12) that failed.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/p5_cx8s.S WORKDIR (a CPU586 model)
# lockstep-cpu: 586
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set TSS, 0x5000
        .set PD, 0x20000
        .set PT0, 0x21000
        .set PT1, 0x22000
        .set PA, 0x30000                        # page A's frame (B: PA + 1000h)
        .set LA, 0x400000                       # page A's linear address (B: LA + 1000h)
        .set FLT, 0x700                         # #PF count, CR2, error code
        .set CASE, 0x710
        .set RET, 0x720                         # where the #PF handler returns to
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
        mov     edi, IDT                        # the IDT: every vector -> unexp, 14 -> pf, 40h (DPL 3) -> flush
        mov     ecx, 256
1:      mov     eax, OFFSET B + unexp
        mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        shr     eax, 16
        mov     [edi + 6], ax
        add     edi, 8
        loop    1b
        mov     eax, OFFSET B + pf
        mov     [IDT + 14 * 8], ax
        shr     eax, 16
        mov     [IDT + 14 * 8 + 6], ax
        mov     eax, OFFSET B + flush
        mov     [IDT + 0x40 * 8], ax
        shr     eax, 16
        mov     [IDT + 0x40 * 8 + 6], ax
        mov     word ptr [IDT + 0x40 * 8 + 4], 0xEE00
        lidt    [B + idtr]
        mov     edi, TSS                        # the TSS: ESP0 / SS0
        xor     eax, eax
        mov     ecx, 0x68 / 4
        rep stosd
        mov     dword ptr [TSS + 4], 0x7000
        mov     dword ptr [TSS + 8], 0x10
        mov     word ptr [TSS + 0x66], 0x68
        mov     ax, 0x28
        ltr     ax
        # paging: 0-4 MB identity, user (PT0), 400000h-401FFFh -> PA (PT1, by scenario)
        mov     edi, PD
        mov     ecx, 1024 * 3
        xor     eax, eax
        rep stosd
        mov     dword ptr [PD], PT0 + 7
        mov     dword ptr [PD + 4], PT1 + 7
        mov     edi, PT0
        mov     eax, 7
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000                 # PG, WP
        mov     cr0, eax

        xor     ebp, ebp                        # CPL 0: scenarios 0-4
        mov     dword ptr [0x730], 5
        call    run
        mov     ax, 0x23                        # CPL 3 (IOPL 3): scenarios 5-8
        mov     ds, ax
        mov     es, ax
        push    0x23
        push    0x6800
        push    0x3002
        push    0x1B
        push    OFFSET B + r3
        iretd
r3:     mov     dword ptr [0x730], 9
        call    run
        int     0x40                            # (back to CPL 0: the 66 prefix part)
        jmp     unexp

# the scenarios EBP .. [730h] - 1
run:    mov     esi, 0xFF8                      # the offset
off:    mov     eax, [B + tab + ebp * 8]        # the PTEs of A and B (identity frames)
        mov     [PT1], eax
        mov     eax, [B + tab + ebp * 8 + 4]
        mov     [PT1 + 4], eax
        int     0x40                            # (the TLB flushed)
        mov     eax, esi
        mov     edx, ebp
        shl     edx, 12
        or      eax, edx
        mov     [CASE], eax
        # the operand (physical, identity): 8 bytes at PA + off
        mov     dword ptr [PA + esi], 0x89ABCDEF
        mov     dword ptr [PA + esi + 4], 0x01234567
        mov     dword ptr [FLT], 0
        cmp     byte ptr [B + pre + ebp], 0     # both pages readable: in the TLB first, by reads (so the write
        je      9f                              # check must come from the load's write intent, not the walk)
        mov     ecx, [LA]
        mov     ecx, [LA + 0x1000]
9:      mov     eax, 0x89ABCDEF
        mov     edx, 0x01234567
        mov     ebx, 0x11223344
        mov     ecx, 0x55667788
        lea     edi, [LA + esi]
        mov     dword ptr [RET], OFFSET B + 4f
        lock cmpxchg8b qword ptr [edi]
4:      # expected: a fault when A is bad, or B is bad and the operand reaches B (off > FF8h)
        movzx   ebx, byte ptr [B + bad + ebp]   # 0 none, 1 B, 2 A
        cmp     ebx, 1
        jne     6f
        cmp     esi, 0xFF8
        jne     6f
        xor     ebx, ebx
6:      cmp     eax, 0x89ABCDEF                 # EDX:EAX: unchanged either way (equal, or the fault)
        jne     bad3
        cmp     edx, 0x01234567
        jne     bad3
        mov     ecx, [FLT]
        test    ebx, ebx
        setnz   dl
        movzx   edx, dl
        cmp     ecx, edx
        jne     bad1
        test    ebx, ebx
        jz      7f
        # faulted: memory unchanged, the error code, CR2
        cmp     dword ptr [PA + esi], 0x89ABCDEF
        jne     bad2
        cmp     dword ptr [PA + esi + 4], 0x01234567
        jne     bad2
        movzx   ecx, byte ptr [B + err + ebp]
        cmp     [FLT + 8], ecx
        jne     bad4
        lea     ecx, [LA + esi]                 # CR2: A bad -> the operand's address, B bad -> B's first byte
        cmp     ebx, 2
        je      8f
        mov     ecx, LA + 0x1000
8:      cmp     [FLT + 4], ecx
        jne     bad5
        jmp     10f
7:      # done: the store (ECX:EBX)
        cmp     dword ptr [PA + esi], 0x11223344
        jne     bad2
        cmp     dword ptr [PA + esi + 4], 0x55667788
        jne     bad2
10:     inc     esi
        cmp     esi, 0x1000
        jb      off
        inc     ebp
        cmp     ebp, [0x730]
        jb      run
        ret

        # the 66 prefix: ignored (8 bytes at EA and EA + 4), equal then not equal
p66:    mov     dword ptr [CASE], 0x6600
        mov     dword ptr [0x10000], 0x13579BDF
        mov     dword ptr [0x10004], 0x02468ACE
        mov     dword ptr [0x10008], 0xCCCCCCCC
        mov     eax, 0x13579BDF
        mov     edx, 0x02468ACE
        mov     ebx, 0xA1A2A3A4
        mov     ecx, 0xB1B2B3B4
        mov     edi, 0x10000
        .byte   0x66
        cmpxchg8b qword ptr [edi]
        jne     bad6
        cmp     dword ptr [0x10000], 0xA1A2A3A4
        jne     bad6
        cmp     dword ptr [0x10004], 0xB1B2B3B4
        jne     bad6
        cmp     dword ptr [0x10008], 0xCCCCCCCC
        jne     bad6
        .byte   0x66
        cmpxchg8b qword ptr [edi]               # (now not equal: EDX:EAX <- m64)
        je      bad6
        cmp     eax, 0xA1A2A3A4
        jne     bad6
        cmp     edx, 0xB1B2B3B4
        jne     bad6
        mov     al, 0xB0
        jmp     fin
bad1:   mov     al, 0xB1
        jmp     fin
bad2:   mov     al, 0xB2
        jmp     fin
bad3:   mov     al, 0xB3
        jmp     fin
bad4:   mov     al, 0xB4
        jmp     fin
bad5:   mov     al, 0xB5
        jmp     fin
bad6:   mov     al, 0xB6
        jmp     fin
unexp:  mov     al, 0xBF
fin:    out     0x80, al
        mov     ebx, [CASE]
        mov     ecx, [FLT + 4]
        mov     esi, [FLT + 8]
        mov     dx, 0x888C                      # (the testbench's end port)
        xor     al, al
        out     dx, al
done:   hlt
        jmp     done

pf:     push    eax
        inc     dword ptr ss:[FLT]
        mov     eax, cr2
        mov     ss:[FLT + 4], eax
        mov     eax, [esp + 4]                  # the error code
        mov     ss:[FLT + 8], eax
        mov     eax, ss:[RET]
        mov     [esp + 8], eax                  # the return EIP: past the CMPXCHG8B
        pop     eax
        add     esp, 4
        iretd
# INT 40h: flush the TLB; from CPL 3 after the scenarios (CASE = 8xxxh): on to the 66 prefix part at CPL 0
flush:  push    eax
        mov     eax, cr3
        mov     cr3, eax
        pop     eax
        cmp     dword ptr ss:[0x730], 9
        jne     1f
        cmp     ebp, 9
        jne     1f
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     esp, 0x7000
        jmp     p66
1:      iretd

        .p2align 2
# per scenario: PTE of A, PTE of B
tab:    .long   PA + 3, PA + 0x1003             # 0  CPL 0
        .long   PA + 3, PA + 0x1002             # 1  B not present
        .long   PA + 3, PA + 0x1001             # 2  B read-only
        .long   PA + 2, PA + 0x1003             # 3  A not present
        .long   PA + 1, PA + 0x1003             # 4  A read-only
        .long   PA + 7, PA + 0x1003             # 5  CPL 3: B supervisor
        .long   PA + 3, PA + 0x1007             # 6  A supervisor
        .long   PA + 7, PA + 0x1007             # 7  both user
        .long   PA + 7, PA + 0x1005             # 8  B user read-only
bad:    .byte   0, 1, 1, 2, 2, 1, 2, 0, 1       # the bad page: 0 none, 1 B, 2 A
pre:    .byte   1, 0, 1, 0, 1, 0, 0, 1, 1       # both pages readable here: read them first (TLB entries)
err:    .byte   0, 2, 3, 2, 3, 7, 7, 0, 7       # the #PF error code: W/R = 1, P, U/S
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code, ring 0
        .quad   0x00CF93000000FFFF              # 10 data, ring 0
        .quad   0x00CFFB000000FFFF              # 18 code, ring 3
        .quad   0x00CFF3000000FFFF              # 20 data, ring 3
        .word   0x0067, TSS                     # 28 TSS
        .byte   0x00, 0x89, 0x00, 0x00
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
