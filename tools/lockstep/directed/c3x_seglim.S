# Self-checking simulation test (not lockstep: QEMU does not check data-segment limits or types). Regression: yes
# Segment limit and type checks
# of data accesses, by the i486 manual's rules: expand-up (last byte > limit), expand-down (first byte <= limit, last byte past
# FFFFFFFFh / FFFFh by the B bit), writes to read-only data or code, null segments; #SS for SS, else #GP, error code 0; EIP and the
# registers as before the instruction (a string: as after the last good element); no walk or #PF first.
# Each case checks the vector (0 = no fault), the error code and the EIP. Real mode first, then ring 3 (a fault on the stack
# itself must be delivered on another stack), then with paging. Windows 95's KERNEL32 loop (es:[0], limit FFFFh, expand-down) is
# case 20h / 80h. POST: B0 = pass; B1, then the case number, the vector taken: a case failed.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/c3x_seglim.S WORKDIR
        .intel_syntax noprefix
        .code16
        .set GDT, 0x800
        .set IDT, 0x1000
        .set TSS, 0x1900
        .set B, 0xF0000
        .set NO,   0x700
        .set GOT,  0x704
        .set GERR, 0x708
        .set GEIP, 0x70C
        .set RES,  0x710
        .set XEIP, 0x714
        .set XVEC, 0x718
        .set XESP, 0x71C
        .set PD,   0x30000
        .set PT,   0x31000
        .text
# real mode: instruction, expected vector
.macro R n, vec, ins:vararg
        mov     dword ptr gs:[NO], \n
        mov     dword ptr gs:[GOT], 0
        mov     word ptr gs:[RES], OFFSET r\@
f\@:    \ins
r\@:    mov     word ptr gs:[XEIP], OFFSET f\@
        mov     dword ptr gs:[XVEC], \vec
        call    rchk
.endm
# protected mode, ring 3
.macro P n, vec, ins:vararg
        mov     dword ptr gs:[NO], \n
        mov     dword ptr gs:[GOT], 0
        mov     dword ptr gs:[RES], B + OFFSET r\@
f\@:    \ins
r\@:    mov     dword ptr gs:[XEIP], B + OFFSET f\@
        mov     dword ptr gs:[XVEC], \vec
        mov     gs:[XESP], esp
        mov     ss, word ptr gs:[0x720]
        mov     esp, 0x8000
        call    pchk
.endm
# a condition after a case (else that case failed)
.macro EQ a:req, b:req
        cmp     \a, \b
        jne     pbad
.endm
.macro SPQ v:req
        cmp     dword ptr gs:[XESP], \v
        jne     pbad
.endm
.macro SEG s, v
        mov     ax, \v
        mov     \s, ax
.endm
.macro STK v, sp
        mov     ax, \v
        mov     ss, ax
        mov     esp, \sp
.endm
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     gs, ax
        mov     fs, ax
        push    cs
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        mov     word ptr [12 * 4], OFFSET rh12
        mov     word ptr [12 * 4 + 2], 0xF000
        mov     word ptr [13 * 4], OFFSET rh13
        mov     word ptr [13 * 4 + 2], 0xF000
# ---- real mode: limit FFFFh
        mov     ax, 0x1000
        mov     ds, ax
        mov     ecx, 0x10000
        mov     bp, 0xFFFF
        R 0x01, 0,  mov al, [0xFFFF]
        R 0x02, 13, mov ax, [0xFFFF]
        R 0x03, 0,  mov ax, [0xFFFE]
        R 0x04, 13, mov eax, [0xFFFD]
        R 0x05, 0,  mov eax, [0xFFFC]
        R 0x06, 13, mov [0xFFFF], ax
        R 0x07, 12, mov ax, [bp]
        R 0x08, 13, mov ax, ds:[bp]
        R 0x09, 13, mov al, [ecx]
        R 0x0A, 0,  mov al, [ecx - 1]
        R 0x0B, 13, inc word ptr [0xFFFF]
# ---- the IDT, the TSS, protected mode, ring 3
        xor     ax, ax
        mov     ds, ax
        mov     di, IDT
        xor     cx, cx
1:      mov     eax, B + OFFSET stub
        movzx   ebx, cx
        lea     eax, [eax + ebx * 8]
        mov     [di], ax
        mov     word ptr [di + 2], 0x08
        mov     word ptr [di + 4], 0x8E00
        shr     eax, 16
        mov     [di + 6], ax
        add     di, 8
        inc     cx
        cmp     cx, 20
        jb      1b
        mov     byte ptr [IDT + 3 * 8 + 5], 0xEE  # (INT3 from ring 3)
        mov     di, TSS
        mov     cx, 0x68 / 2
        xor     ax, ax
        rep stosw
        mov     dword ptr [TSS + 4], 0x9000
        mov     word ptr [TSS + 8], 0x10
        mov     word ptr [TSS + 0x66], 0x68
        # page tables: 4 MB identity, user, writable; 5000h not present
        mov     ax, PD >> 4
        mov     es, ax
        xor     di, di
        mov     cx, 0x800
        xor     eax, eax
        rep stosd
        mov     dword ptr es:[0], PT + 7
        mov     di, 0x1000
        mov     eax, 7
1:      stosd
        add     eax, 0x1000
        cmp     eax, 0x400007
        jb      1b
        mov     dword ptr es:[0x1000 + 5 * 4], 0x5006
        # the test area 10000h - 20FFFh: byte i = i ^ (i >> 8)
        mov     ax, 0x1000
        mov     es, ax
        xor     di, di
1:      mov     ax, di
        xor     al, ah
        stosb
        test    di, di
        jnz     1b
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        and     eax, 0xFFFFFFF3
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET kern
        .word   0x08

rchk:   push    eax
        mov     eax, gs:[GOT]
        cmp     eax, gs:[XVEC]
        jne     rbad
        test    eax, eax
        jz      1f
        mov     ax, gs:[GEIP]
        cmp     ax, gs:[XEIP]
        jne     rbad
1:      pop     eax
        ret
rbad:   mov     al, 0xB1
        out     0x80, al
        mov     al, gs:[NO]
        out     0x80, al
        mov     al, gs:[GOT]
        out     0x80, al
        jmp     rend
rend:   mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      hlt
        jmp     1b
rh12:   mov     dword ptr gs:[GOT], 12
        jmp     1f
rh13:   mov     dword ptr gs:[GOT], 13
1:      pop     word ptr gs:[GEIP]
        push    word ptr gs:[RES]
        iret

        .code32
kern:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x9000
        mov     ax, 0x28
        ltr     ax
        fninit
        mov     dword ptr [0x720], 0x23
        push    0x23
        push    0x8000
        push    0x3002                          # IOPL 3
        push    0x1B
        push    B + OFFSET user
        iretd
user:   mov     ax, 0x23
        mov     gs, ax
# ---- expand-up, limit FFFh
        SEG     ds, 0x33
        mov     ebx, 0x1000
        P 0x10, 0,  mov al, [0xFFF]
        P 0x11, 13, mov al, [0x1000]
        P 0x12, 13, mov ax, [0xFFF]
        P 0x13, 0,  mov ax, [0xFFE]
        P 0x14, 0,  mov ecx, [0xFFC]
        EQ      ecx, 0xF0F1F2F3
        P 0x15, 13, mov eax, [0xFFD]
        P 0x16, 13, mov [0xFFD], ebx
        P 0x17, 13, add [0xFFE], ebx
        P 0x18, 13, mov eax, [ebx - 1]
        P 0x19, 13, mov al, [0xFFFFFFFF]
        P 0x1A, 13, mov eax, [0xFFFFFFFE]
        P 0x1B, 0,  mov ecx, [0xFFC]
        EQ      ecx, 0xF0F1F2F3                 # (nothing was written)
        SEG     ds, 0x6B                        # page granular, limit 0: FFFh
        P 0x1C, 0,  mov eax, [0xFFC]
        P 0x1D, 13, mov eax, [0xFFD]
        SEG     ds, 0x83                        # one byte
        P 0x1E, 0,  mov al, [0]
        P 0x1F, 13, mov ax, [0]
# ---- expand-down
        SEG     es, 0x53                        # Windows 95's: base 0, limit FFFFh, B = 1
        P 0x20, 13, mov eax, es:[0]
        P 0x21, 13, mov al, es:[0xFFFF]
        P 0x22, 0,  mov al, es:[0x10000]
        P 0x23, 13, mov eax, es:[0xFFFF]
        SEG     es, 0x43                        # base 10000h, limit 7FFh, B = 1
        P 0x24, 13, mov al, es:[0x7FF]
        P 0x25, 0,  mov eax, es:[0x800]
        P 0x26, 13, mov eax, es:[0x7FE]
        P 0x27, 0,  mov eax, es:[0xFFFFFFFC]
        P 0x28, 13, mov eax, es:[0xFFFFFFFD]
        P 0x29, 0,  mov eax, es:[0xFFFE]
        P 0x2A, 13, mov es:[0], eax
        SEG     es, 0x4B                        # the same, B = 0
        P 0x2B, 0,  mov eax, es:[0xFFFC]
        P 0x2C, 13, mov eax, es:[0xFFFD]
        P 0x2D, 13, mov al, es:[0x10000]
        P 0x2E, 13, mov al, es:[0x7FF]
        P 0x2F, 0,  mov al, es:[0x800]
# ---- types
        SEG     ds, 0x3B                        # read-only
        P 0x30, 0,  mov eax, [0]
        P 0x31, 13, mov [0], eax
        P 0x32, 13, inc dword ptr [0]
        P 0x33, 0,  cmp dword ptr [0], 0
        SEG     ds, 0x63                        # code, readable
        P 0x34, 0,  mov eax, [0]
        P 0x35, 13, mov [0], eax
        P 0x36, 0,  mov eax, cs:[0x10000]
        P 0x37, 13, mov cs:[0x10000], eax
        SEG     ds, 0                           # null
        P 0x38, 13, mov eax, [0x10000]
        P 0x39, 13, mov [0x10000], eax
        P 0x3A, 0,  lea eax, [0x10000]
        SEG     ds, 0x7B                        # base 10000h, limit FFFFFFFFh: may wrap
        P 0x3B, 0,  mov eax, [0xFFFFFFF0]
        P 0x3C, 0,  mov eax, [0xFFFFFFFE]
# ---- the stack: #SS, ESP unchanged
        SEG     ds, 0x23
        STK     0x33, 0x1000
        P 0x40, 0,  push eax
        SPQ     0xFFC
        STK     0x33, 0x1004
        P 0x41, 12, push eax
        SPQ     0x1004
        STK     0x33, 2
        P 0x42, 12, push eax
        SPQ     2
        STK     0x33, 0xFFC
        P 0x43, 0,  pop ecx
        SPQ     0x1000
        STK     0x33, 0xFFE
        P 0x44, 12, pop ecx
        SPQ     0xFFE
        STK     0x33, 0x1004
        P 0x45, 12, call rend32
        SPQ     0x1004
        STK     0x33, 0xFFE
        P 0x46, 12, ret
        SPQ     0xFFE
        STK     0x33, 0x10
        P 0x47, 12, pushad
        SPQ     0x10
        STK     0x33, 0xFF8
        mov     ebx, 0x12345678
        P 0x48, 12, popad
        SPQ     0xFF8
        EQ      ebx, 0x12345678
        STK     0x33, 2
        P 0x49, 12, enter 8, 0
        SPQ     2
        STK     0x33, 0x800
        mov     ebp, 0x1000
        P 0x4A, 12, mov eax, [ebp]
        P 0x4B, 0,  mov eax, ds:[ebp + 0x10000]
        STK     0x33, 0x800
        P 0x4C, 12, leave
        EQ      ebp, 0x1000
        SPQ     0x800
        STK     0x43, 0x804                     # an expand-down stack
        P 0x4D, 0,  push eax
        STK     0x43, 0x802
        P 0x4E, 12, push eax
        STK     0x33, 0xFFE
        P 0x4F, 12, iretd
# ---- memory operands of longer instructions
        SEG     ds, 0x33
        SEG     es, 0x23
        mov     esi, 0xFF0
        mov     edi, 0x18000
        mov     ecx, 8
        P 0x50, 13, rep movsd
        EQ      ecx, 4
        EQ      esi, 0x1000
        EQ      edi, 0x18010
        SEG     es, 0x33
        mov     edi, 0xFFE
        mov     ecx, 4
        mov     al, 0xFE
        P 0x51, 13, rep stosb
        EQ      ecx, 2
        EQ      edi, 0x1000
        SEG     es, 0x3B
        xor     esi, esi
        xor     edi, edi
        P 0x52, 13, movsd
        EQ      esi, 0
        EQ      edi, 0
        P 0x53, 0,  cmpsd
        mov     esi, 0x1000
        P 0x54, 13, lodsb
        EQ      esi, 0x1000
        STK     0x23, 0x7800
        P 0x55, 13, push dword ptr [0xFFE]
        SPQ     0x7800
        STK     0x23, 0x7800
        P 0x56, 13, pop dword ptr [0xFFE]
        SPQ     0x7800
        P 0x57, 13, jmp dword ptr [0xFFE]
        P 0x58, 13, call dword ptr [0xFFE]
        P 0x59, 13, lfs eax, [0xFFC]            # (the offset is inside, the selector not)
        mov     eax, 0x8000
        P 0x5A, 13, bt dword ptr [0], eax       # (dword 400h: 1000h)
        mov     eax, 0x7FFF
        P 0x5B, 0,  bt dword ptr [0], eax
        P 0x5C, 13, xchg [0xFFD], eax
        EQ      eax, 0x7FFF
        P 0x5D, 13, cmpxchg [0xFFD], ecx
        mov     ebx, 0xFFF
        mov     al, 1
        P 0x5E, 13, xlatb
        P 0x5F, 13, bound eax, [0xFFC]
        P 0x60, 13, div dword ptr [0xFFFFF]
        P 0x61, 13, movzx eax, word ptr [0xFFF]
        P 0x62, 13, setz [0x1000]
        P 0x63, 13, mov [0xFFF], ds
# ---- x87: pieces (the second dword outside), the stack of the FPU unchanged
        fninit
        fld1
        P 0x68, 13, fld qword ptr [0xFFC]
        P 0x69, 13, fstp qword ptr [0xFFC]
        P 0x6A, 13, fstp tbyte ptr [0x1000]
        P 0x6B, 13, fstp dword ptr [0xFFE]
        fnstsw  ax
        and     eax, 0x3800
        EQ      eax, 0x3800                     # (one value still there)
        P 0x6C, 0,  fstp qword ptr [0x10]
        P 0x6D, 13, fnstsw word ptr [0xFFF]
        P 0x6E, 0,  fld qword ptr [0x10]
        P 0x6F, 13, fnstenv [0xFF0]
        fstp    st(0)
# ---- paging on: the segment check comes first
        mov     dword ptr gs:[0x724], 1
        int     3                               # (ring 0 sets CR3 / PG)
        SEG     es, 0x53
        P 0x80, 13, mov eax, es:[0]
        P 0x81, 13, mov eax, es:[0x5000]        # (page not present)
        P 0x82, 13, mov es:[0x5000], eax
        P 0x83, 14, mov eax, gs:[0x5000]
        P 0x84, 0,  mov eax, es:[0x10000]
        mov     al, 0xB0
        jmp     fin
rend32: mov     al, 0xB2
fin:    out     0x80, al
end32:  mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      jmp     1b

pchk:   push    eax
        pushfd
        mov     eax, gs:[GOT]
        cmp     eax, gs:[XVEC]
        jne     pbad
        test    eax, eax
        jz      1f
        mov     eax, gs:[GEIP]
        cmp     eax, gs:[XEIP]
        jne     pbad
        cmp     dword ptr gs:[GOT], 14
        je      1f
        cmp     dword ptr gs:[GERR], 0
        jne     pbad
1:      popfd
        pop     eax
        ret
pbad:   mov     al, 0xB1
        out     0x80, al
        mov     al, gs:[NO]
        out     0x80, al
        mov     al, gs:[GOT]
        out     0x80, al
        jmp     end32

        .p2align 3
stub:   .set    v, 0
        .rept   20
        push    v
        jmp     hnd
        .p2align 3
        .set    v, v + 1
        .endr
hnd:    cmp     dword ptr [esp], 3
        je      pgon
        pop     dword ptr gs:[GOT]
        pop     dword ptr gs:[GERR]             # (every fault here has an error code)
        pop     dword ptr gs:[GEIP]
        push    dword ptr gs:[RES]
        iretd
pgon:   add     esp, 4
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     1f
1:      iretd

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: ring 0 code
        .quad   0x00CF92000000FFFF              # 10: ring 0 data
        .quad   0x00CFFA000000FFFF              # 18: ring 3 code
        .quad   0x00CFF2000000FFFF              # 20: ring 3 data
        .quad   0x0000890000000067 | (TSS << 16)
        .quad   0x0040F20100000FFF              # 30: base 10000h, limit FFFh
        .quad   0x0040F00100000FFF              # 38: ... read-only
        .quad   0x0040F601000007FF              # 40: expand-down, base 10000h, limit 7FFh, B = 1
        .quad   0x0000F601000007FF              # 48: ... B = 0
        .quad   0x0040F6000000FFFF              # 50: expand-down, base 0, limit FFFFh, B = 1 (Windows 95)
        .quad   0x0040F80100000FFF              # 58: execute-only code (unused: it can only be CS)
        .quad   0x0040FA0100000FFF              # 60: readable code
        .quad   0x00C0F20100000000              # 68: page granular, limit 0
        .quad   0x0040F2010000FFFF              # 70
        .quad   0x00CFF2010000FFFF              # 78: base 10000h, 4 GB
        .quad   0x0040F20100000000              # 80: one byte
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
idtr:   .word   0x9F
        .long   IDT
        .org    0xFFF0
        .code16
        ljmp    0xF000, _start
        .org    0x10000
