# Core 3 (Win95 normal mode: Win16 frames read back shifted - KRNL386 `mov es,[bp+4]` ES = 0, GDI `retf 4` bad CS):
# faults partway through a multi-step control transfer or segment load, fixed by the handler and restarted. Nothing
# of the faulting instruction may stay behind (SP, pushes, CS / Sreg). Win16 takes #NP on discarded segments and #PF
# on stack pages all the time.
# Ring 3, 16-bit code, a 16-bit stack (SS 43: base 60000h, B = 0) with ESP's high half nonzero (5A5Ah), paging on
# (identity, 4 MB). Ring 0's stack is at ESP 5A5A7000 (SS 18, base A5A60000): an IRET to a 16-bit SS keeps the high
# half of ring 0's ESP (QEMU too), so the RTL-only IRQ 0 leaves ESP as it was. Each case arms a fault through
# INT 40h (AL = 1: clear P of selector BX; AL = 2: clear P of the page at EBX), runs the instruction; the handler
# (#NP / #SS: set P of the error code's descriptor; #PF: map CR2's page) IRETs to restart it. The targets read the stack back into registers (all compared).
#  - CALL ptr16:16 / ptr16:32, CALL FAR m16:16 / m16:32: target CS not present; stack #PF on the 1st push, on the
#    2nd, a push crossing a page, the push wrapping at SP 0; the far pointer crossing into / inside a missing page.
#  - JMP ptr16:16, JMP FAR m16:16: CS not present, the pointer's page missing.
#  - RETF, RETF 6, IRET (o16 and o32): CS not present; the frame's page missing (1st pop, 2nd pop, crossing, wrap).
#  - MOV / POP / LDS / LES / LFS / LGS DS ES FS GS with a not-present selector (#NP), the pointer's page missing, POP
#    from a missing stack page; MOV / POP / LSS SS not present (#SS).
#  - INT 42h / 43h through a 16-bit / 32-bit interrupt gate to ring 3 (no stack switch: the frame goes on the
#    16-bit stack): target CS not present, the frame's 1st / 2nd / 3rd push, crossing, wrap.
#  - protection faults (P = 1, AL = 3 / 4: U or W off): a far CALL's / an INT's frame on a supervisor or
#    read-only page, the far pointer on a supervisor page, RETF / IRET from a supervisor page, PUSH, ENTER.
#  - PUSH m16 / m32 (source page or stack page missing), ENTER n,0/1/2 (stack #PF, level 2's display read #PF), LEAVE
#    (its pop from a missing page, crossing).
# The PIT's IRQ 0 interrupts it on the RTL (QEMU: none; the handler is skipped). POST at the end: EE, then the fault
# count (2 bytes).
#   tools/core3/lsrun.sh pm32 tools/lockstep/directed/c3x_fault_restart.S
# lockstep-skip: fe000 ff000
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set GDTR, 0x10000                      # the GDT (RAM: INT 40h and the handlers change P)
        .set PD, 0x20000
        .set PT, 0x21000
        .set NFLT, 0x30000
        .set SBASE, 0x60000                     # the 16-bit stack (43)
        .set DBASE, 0x40000                     # DS (4B) and the not-present data selector 53
        .set CONT, 0x10                         # DS: tback's way back (m16:16, selector 33)
        .set HI, 0x5A5A0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        lidtd   cs:[idtr]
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
        mov     esi, OFFSET B + gdt             # the GDT to RAM
        mov     edi, GDTR
        mov     ecx, (gdt_end - gdt) / 4
        rep     movsd
        lgdt    [B + gdtr2]
        mov     ax, 0x28
        ltr     ax
        mov     edi, PD                         # paging: the first 4 MB identity, user, writable
        xor     eax, eax
        mov     ecx, 1024
        rep     stosd
        mov     dword ptr [PD], PT + 7
        mov     edi, PT
        mov     eax, 7
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      mov     dword ptr [NFLT], 0
        mov     edi, DBASE                      # DS zeroed
        xor     eax, eax
        mov     ecx, 0x1000
        rep     stosd
        call    irqon
        xor     eax, eax
        xor     ebx, ebx
        xor     ecx, ecx
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        xor     ebp, ebp
        mov     ax, 0x18                        # (ESP's high half 5A5A at ring 0 too: an IRET to a 16-bit SS
        mov     ss, ax                          # keeps the high half of ring 0's ESP - as Win95's VMM stack)
        mov     esp, HI + 0x7000
        push    0x43                            # to ring 3: SS 43 (16-bit), ESP 5A5A8000, IF
        push    HI + 0x8000
        push    0x0202
        push    0x33
        push    OFFSET app
        iretd
fin:    mov     ax, 0x10                        # INT 41h from ring 3 lands here (DS: still ring 3's)
        mov     ds, ax
        mov     al, 0xEE
        out     0x80, al
        mov     eax, [NFLT]
        out     0x80, al
        mov     al, ah
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# ---- ring 0 handlers (32-bit interrupt gates) ----
int40:  push    ds                              # AL = 1: P of selector BX off; the page at EBX: AL = 2 P off, 3 U off,
                                                #  4 W off (BTR / BTS on descriptors and PTEs: their A / D bits differ)
        push    0x10                            # (the handlers: DS flat; ring 3's DS is 4B)
        pop     ds
        push    ebx
        cmp     al, 1
        jne     1f
        and     ebx, 0xFFF8
        btr     dword ptr [GDTR + ebx + 4], 15  # (BTR / BTS: the A bit differs - QEMU sets fewer - no flags from it)
        pop     ebx
        pop     ds
        iretd
1:      push    ebx
        shr     ebx, 12
        and     ebx, 0x3FF
        cmp     al, 2
        jne     2f
        btr     dword ptr [PT + ebx * 4], 0
        jmp     3f
2:      cmp     al, 3
        jne     4f
        btr     dword ptr [PT + ebx * 4], 2
        jmp     3f
4:      btr     dword ptr [PT + ebx * 4], 1
3:      pop     ebx
        invlpg  [ebx]
        pop     ebx
        pop     ds
        iretd
h_np:   xchg    eax, [esp]                      # #NP / #SS: the error code's descriptor present again
        push    ds
        push    0x10
        pop     ds
        push    ebx
        movzx   ebx, ax
        and     ebx, 0xFFF8
        jz      unexp
        bts     dword ptr [GDTR + ebx + 4], 15
        inc     dword ptr [NFLT]
        pop     ebx
        pop     ds
        pop     eax
        iretd
h_pf:   xchg    eax, [esp]                      # #PF: CR2's page mapped, user, writable
        push    ds
        push    0x10
        pop     ds
        push    ebx
        mov     ebx, cr2
        shr     ebx, 12
        and     ebx, 0x3FF
        bts     dword ptr [PT + ebx * 4], 0
        bts     dword ptr [PT + ebx * 4], 1
        bts     dword ptr [PT + ebx * 4], 2
        mov     ebx, cr2
        invlpg  [ebx]
        inc     dword ptr [NFLT]
        pop     ebx
        pop     ds
        pop     eax
        iretd

        .code16
# ---- the cases (ring 3, selector 33) ----
.macro  SETSP v                                 # mov esp, 5A5Ah:v
        .byte   0x66, 0xBC
        .long   HI + ((\v) & 0xFFFF)
.endm
.macro  PUSHD v                                 # push imm32 (o32)
        .byte   0x66, 0x68
        .long   \v
.endm
.macro  RSSS                                    # SS back (43, ESP 5A5A8000)
        mov     bx, 0x43
        mov     ss, bx
        .byte   0x66, 0xBC
        .long   HI + 0x8000
.endm
.macro  ARM k, a
        .if \k == 1
        mov     bx, \a
        mov     al, 1
        int     0x40
        .elseif \k >= 2
        .byte   0x66, 0xBB
        .long   \a
        mov     al, \k
        int     0x40
        .endif
.endm
.macro  CALLP k, a, s                           # CALL 3B:tcall (ptr16:16)
        SETSP   \s
        ARM     \k, \a
        .byte   0x9A
        .word   tcall, 0x3B
.endm
.macro  CALLP32 k, a, s                         # CALL 3B:tcall32 (ptr16:32)
        SETSP   \s
        ARM     \k, \a
        .byte   0x66, 0x9A
        .long   tcall32
        .word   0x3B
.endm
.macro  CALLM k, a, s, p                        # CALL FAR [p] (m16:16 -> 3B:tcall)
        SETSP   \s
        ARM     \k, \a
        .byte   0xFF, 0x1E
        .word   \p
.endm
.macro  CALLM32 k, a, s, p                      # CALL FAR [p] (m16:32 -> 3B:tcall32)
        SETSP   \s
        ARM     \k, \a
        .byte   0x66, 0xFF, 0x1E
        .word   \p
.endm
.macro  INTN k, a, s, v                         # INT v: a ring 3 gate (no stack switch)
        SETSP   \s
        ARM     \k, \a
        int     \v
.endm
.macro  JMPP k, a
        SETSP   0x8000
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        .byte   0xEA
        .word   tback, 0x3B
c\@:
.endm
.macro  JMPM k, a, p
        SETSP   0x8000
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        .byte   0xFF, 0x2E
        .word   \p
c\@:
.endm
.macro  RETF16 k, a, s, n                       # the frame (n bytes of parameters) built at SP = s, RETF / RETF n
        SETSP   (\s)+4+(\n)
        .rept   (\n) / 2
        push    0x1111
        .endr
        push    0x3B
        push    OFFSET tback
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        .if \n == 0
        retf
        .else
        retf    \n
        .endif
c\@:
.endm
.macro  RETF32 k, a, s, n
        SETSP   (\s)+8+(\n)
        .rept   (\n) / 4
        PUSHD   0x22222222
        .endr
        PUSHD   0x3B
        PUSHD   tback
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        .if \n == 0
        .byte   0x66, 0xCB
        .else
        .byte   0x66, 0xCA
        .word   \n
        .endif
c\@:
.endm
.macro  IRET16 k, a, s
        SETSP   (\s)+6
        push    0x0A13
        push    0x3B
        push    OFFSET tback
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        iret
c\@:
.endm
.macro  IRET32 k, a, s
        SETSP   (\s)+12
        PUSHD   0x00000A13
        PUSHD   0x3B
        PUSHD   tback
        mov     word ptr ds:[CONT], OFFSET c\@
        ARM     \k, \a
        .byte   0x66, 0xCF
c\@:
.endm

app:    mov     ax, 0x4B                        # DS: the far pointers
        mov     ds, ax
        mov     es, ax
        mov     word ptr ds:[CONT + 2], 0x33
        mov     word ptr ds:[0x100], OFFSET tcall       # m16:16 -> tcall
        mov     word ptr ds:[0x102], 0x3B
        mov     word ptr ds:[0x1FFE], OFFSET tcall      # (crossing into page 42000h)
        mov     word ptr ds:[0x2000], 0x3B
        mov     word ptr ds:[0x2100], OFFSET tcall      # (inside page 42000h)
        mov     word ptr ds:[0x2102], 0x3B
        mov     dword ptr ds:[0x110], OFFSET tcall32    # m16:32 -> tcall32
        mov     word ptr ds:[0x114], 0x3B
        mov     dword ptr ds:[0x2FFC], OFFSET tcall32   # (crossing into page 43000h)
        mov     word ptr ds:[0x3000], 0x3B
        mov     dword ptr ds:[0x3100], OFFSET tcall32   # (inside page 43000h)
        mov     word ptr ds:[0x3104], 0x3B
        mov     word ptr ds:[0x120], OFFSET tback       # JMP m16:16
        mov     word ptr ds:[0x122], 0x3B
        mov     word ptr ds:[0x2120], OFFSET tback
        mov     word ptr ds:[0x2122], 0x3B
        mov     dword ptr ds:[0x140], 0x56781234        # LDS etc: 53:1234
        mov     word ptr ds:[0x142], 0x53
        mov     dword ptr ds:[0x150], 0x12345678        # m16:32: 53:12345678
        mov     word ptr ds:[0x154], 0x53
        mov     word ptr ds:[0x160], 0x8000             # LSS: 5B:8000
        mov     word ptr ds:[0x162], 0x5B
        mov     word ptr ds:[0x2140], 0x4321            # (inside page 42000h)
        mov     word ptr ds:[0x2142], 0x53
        mov     dword ptr ds:[0x180], 0xA5A5C3C3        # PUSH m
        mov     dword ptr ds:[0x2200], 0x96966969
        mov     eax, 0x11110000                 # (registers that must not change at a fault)
        mov     ecx, 0x22220000
        mov     edx, 0x33330000
        mov     esi, 0x77777777
        mov     edi, 0x88888888

        # ---- far CALL: CS not present, the stack's 1st / 2nd push, a crossing push, wrap at 0 ----
        CALLP   1, 0x3B, 0x8000
        CALLP   2, SBASE, 0x1000
        CALLP   2, SBASE, 0x1002
        CALLP   2, SBASE, 0x1001
        CALLP   2, SBASE + 0xF000, 0x0000
        CALLP   2, SBASE + 0xF000, 0x0002
        CALLP   0, 0, 0x8001
        CALLP32 1, 0x3B, 0x8000
        CALLP32 2, SBASE, 0x1000
        CALLP32 2, SBASE, 0x1004
        CALLP32 2, SBASE, 0x1002
        CALLP32 2, SBASE + 0xF000, 0x0000
        CALLP32 2, SBASE + 0xF000, 0x0004
        CALLM   1, 0x3B, 0x8000, 0x100
        CALLM   2, SBASE, 0x1000, 0x100
        CALLM   2, SBASE, 0x1002, 0x100
        CALLM   2, SBASE, 0x1001, 0x100
        CALLM   2, SBASE + 0xF000, 0x0000, 0x100
        CALLM   2, SBASE + 0xF000, 0x0002, 0x100
        CALLM   2, DBASE + 0x2000, 0x8000, 0x1FFE
        CALLM   2, DBASE + 0x2000, 0x8000, 0x2100
        CALLM32 1, 0x3B, 0x8000, 0x110
        CALLM32 2, SBASE, 0x1000, 0x110
        CALLM32 2, SBASE, 0x1004, 0x110
        CALLM32 2, SBASE, 0x1002, 0x110
        CALLM32 2, SBASE + 0xF000, 0x0000, 0x110
        CALLM32 2, SBASE + 0xF000, 0x0004, 0x110
        CALLM32 2, DBASE + 0x3000, 0x8000, 0x2FFC
        CALLM32 2, DBASE + 0x3000, 0x8000, 0x3100
        # (both: CS not present and the 2nd push faulting)
        SETSP   0x1002
        ARM     2, SBASE
        ARM     1, 0x3B
        .byte   0x9A
        .word   tcall, 0x3B
        # ---- INT through a ring 3 gate: the frame on the 16-bit stack ----
        INTN    1, 0x3B, 0x8000, 0x42
        INTN    2, SBASE, 0x1000, 0x42
        INTN    2, SBASE, 0x1002, 0x42
        INTN    2, SBASE, 0x1004, 0x42
        INTN    2, SBASE, 0x1001, 0x42
        INTN    2, SBASE + 0xF000, 0x0000, 0x42
        INTN    2, SBASE + 0xF000, 0x0004, 0x42
        INTN    1, 0x3B, 0x8000, 0x43
        INTN    2, SBASE, 0x1000, 0x43
        INTN    2, SBASE, 0x1004, 0x43
        INTN    2, SBASE, 0x1008, 0x43
        INTN    2, SBASE, 0x1006, 0x43
        INTN    2, SBASE + 0xF000, 0x0000, 0x43
        INTN    2, SBASE + 0xF000, 0x0008, 0x43
        # ---- protection (P = 1): the frame's page supervisor (U = 0) or read-only, the far pointer's supervisor ----
        CALLP   3, SBASE, 0x1000
        CALLP   4, SBASE, 0x1002
        CALLP32 4, SBASE, 0x1004
        CALLM   3, DBASE + 0x2000, 0x8000, 0x2100
        CALLM32 4, SBASE, 0x1000, 0x110
        INTN    3, SBASE, 0x1000, 0x42
        INTN    4, SBASE, 0x1004, 0x43
        RETF16  3, SBASE, 0x0FFC, 0
        IRET16  3, SBASE + 0x1000, 0x0FFE
        SETSP   0x1000
        ARM     4, SBASE
        push    word ptr ds:[0x180]
        SETSP   0x1000
        ARM     3, SBASE
        enter   4, 0
        # ---- JMP far ----
        JMPP    1, 0x3B
        JMPM    1, 0x3B, 0x120
        JMPM    2, DBASE + 0x2000, 0x2120
        # ---- RETF / RETF 6 / IRET: CS not present, the frame's page (1st pop, 2nd pop, crossing, wrap) ----
        RETF16  1, 0x3B, 0x8000, 0
        RETF16  2, SBASE, 0x0FFC, 0
        RETF16  2, SBASE + 0x1000, 0x0FFE, 0
        RETF16  2, SBASE + 0x1000, 0x0FFF, 0
        RETF16  2, SBASE, 0xFFFE, 0
        RETF16  1, 0x3B, 0x8000, 6
        RETF16  2, SBASE, 0x0FF6, 6
        RETF16  2, SBASE + 0x1000, 0x0FFE, 6
        RETF16  2, SBASE + 0x1000, 0x0FFF, 6
        RETF16  2, SBASE, 0xFFFE, 6
        RETF16  2, SBASE, 0xFFFC, 6
        RETF32  1, 0x3B, 0x8000, 0
        RETF32  2, SBASE, 0x0FF8, 0
        RETF32  2, SBASE + 0x1000, 0x0FFC, 0
        RETF32  2, SBASE + 0x1000, 0x0FFE, 0
        RETF32  2, SBASE, 0xFFFC, 0
        RETF32  1, 0x3B, 0x8000, 8
        RETF32  2, SBASE + 0x1000, 0x0FFC, 8
        RETF32  2, SBASE + 0x1000, 0x0FF6, 8
        RETF32  2, SBASE, 0xFFF8, 8
        IRET16  1, 0x3B, 0x8000
        IRET16  2, SBASE, 0x0FFA
        IRET16  2, SBASE + 0x1000, 0x0FFE
        IRET16  2, SBASE + 0x1000, 0x0FFC
        IRET16  2, SBASE + 0x1000, 0x0FFF
        IRET16  2, SBASE, 0xFFFC
        IRET32  1, 0x3B, 0x8000
        IRET32  2, SBASE + 0x1000, 0x0FFC
        IRET32  2, SBASE + 0x1000, 0x0FF8
        IRET32  2, SBASE + 0x1000, 0x0FFE
        IRET32  2, SBASE, 0xFFF8

        # ---- segment loads: #NP (53), #SS (5B), the pointer's / stack's page missing ----
        SETSP   0x8000
        mov     bp, 0x53
        ARM     1, 0x53
        mov     ds, bp
        ARM     1, 0x53
        mov     es, bp
        ARM     1, 0x53
        mov     fs, bp
        ARM     1, 0x53
        mov     gs, bp
        call    rsto
        push    0x53
        push    0x53
        push    0x53
        push    0x53
        ARM     1, 0x53
        pop     ds
        ARM     1, 0x53
        pop     es
        ARM     1, 0x53
        pop     fs
        ARM     1, 0x53
        pop     gs
        call    rsto
        SETSP   0x0FFE                          # POP DS / ES from a missing stack page
        mov     word ptr ss:[0x0FFE], 0x53
        ARM     2, SBASE
        pop     es
        SETSP   0x0FFF
        mov     word ptr ss:[0x0FFF], 0x53
        ARM     2, SBASE + 0x1000
        pop     ds
        call    rsto
        SETSP   0x8000
        ARM     1, 0x53
        lds     si, ds:[0x140]
        call    rsto
        ARM     1, 0x53
        les     di, ds:[0x140]
        ARM     1, 0x53
        lfs     cx, ds:[0x140]
        ARM     1, 0x53
        lgs     dx, ds:[0x140]
        call    rsto
        ARM     1, 0x53
        lds     esi, ds:[0x150]
        call    rsto
        ARM     1, 0x53
        les     edi, ds:[0x150]
        call    rsto
        ARM     2, DBASE + 0x2000
        les     bx, ds:[0x2140]
        ARM     2, DBASE + 0x2000
        lds     ax, ds:[0x1FFE]
        call    rsto
        mov     bp, 0x5B                        # SS
        ARM     1, 0x5B
        mov     ss, bp
        SETSP   0x7000
        mov     ax, ss
        RSSS
        push    0x5B
        ARM     1, 0x5B
        pop     ss
        SETSP   0x7002
        RSSS
        ARM     1, 0x5B
        lss     sp, ds:[0x160]
        mov     cx, sp
        RSSS
        SETSP   0x0FFE                          # POP SS from a missing stack page
        mov     word ptr ss:[0x0FFE], 0x5B
        ARM     2, SBASE
        pop     ss
        RSSS

        # ---- PUSH m16 / m32, ENTER, LEAVE ----
        SETSP   0x8000
        ARM     2, DBASE + 0x2000
        push    word ptr ds:[0x2200]
        ARM     2, DBASE + 0x2000
        push    dword ptr ds:[0x2200]
        SETSP   0x1000
        ARM     2, SBASE
        push    word ptr ds:[0x180]
        SETSP   0x1002
        ARM     2, SBASE
        push    dword ptr ds:[0x180]
        SETSP   0x0004                          # (was 1: a push across the 64 KB limit is #SS on a 486; QEMU does not check)
        ARM     2, SBASE
        push    dword ptr ds:[0x180]
        mov     bp, 0x3000                      # ENTER
        SETSP   0x1000
        ARM     2, SBASE
        enter   8, 0
        mov     bp, 0x3000
        SETSP   0x1002
        ARM     2, SBASE
        enter   8, 1
        mov     bp, 0x3000
        SETSP   0x1004
        ARM     2, SBASE
        enter   8, 2
        mov     bp, 0x3000
        SETSP   0x1003
        ARM     2, SBASE
        enter   6, 2
        mov     bp, 0x2002                      # level 2's display read from a missing page
        SETSP   0x5000
        ARM     2, SBASE + 0x2000
        enter   4, 2
        mov     bp, 0x2002
        SETSP   0x1006
        ARM     2, SBASE
        .byte   0x66
        enter   4, 2
        mov     bp, 0x0FFE                      # LEAVE: the pop from a missing page, crossing
        SETSP   0x8000
        mov     word ptr ss:[0x0FFE], 0x1234
        ARM     2, SBASE
        leave
        mov     bp, 0x0FFF
        SETSP   0x8000
        mov     word ptr ss:[0x0FFF], 0x4321
        ARM     2, SBASE + 0x1000
        leave
        mov     bp, 0x0FFE
        SETSP   0x8000
        mov     dword ptr ss:[0x0FFE], 0x89ABCDEF
        ARM     2, SBASE + 0x1000
        .byte   0x66
        leave
        int     0x41

rsto:   mov     bx, 0x4B                        # DS ES FS GS back, the stack read
        mov     ds, bx
        mov     es, bx
        mov     fs, bx
        mov     gs, bx
        mov     bx, sp
        mov     bx, ss:[bx]
        ret

# ---- the targets (selector 3B) ----
tcall:  mov     bp, sp                          # the return address and what is above it
        mov     bx, [bp]
        mov     bp, [bp + 2]
        retf
tcall32:
        mov     bp, sp
        mov     ebx, [bp]
        mov     ebp, [bp + 4]
        .byte   0x66, 0xCB
tint16: mov     bp, sp                          # INT 42h (16-bit gate): IP CS FLAGS
        mov     bx, [bp]
        mov     bp, [bp + 4]
        iret
tint32: mov     bp, sp                          # INT 43h (32-bit gate): EIP CS EFLAGS
        mov     ebx, [bp]
        and     word ptr [bp + 10], 0           # (QEMU pushes RF set after a fault's IRET: no trace of it left)
        mov     ebp, [bp + 8]
        .byte   0x66, 0xCF
tback:  mov     bp, sp
        mov     bx, sp
        mov     bp, [bp]                        # (the word at SP: below it, old frames hold QEMU's RF)
        .byte   0xFF, 0x2E                      # jmp far ds:[CONT]
        .word   CONT

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, HI + 0x7000, 0x18
        .fill   23, 4, 0
        .org    0x8100                          # the GDT (copied to GDTR)
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0xA5CF92A60000FFFF              # 18 data32 ring 0, base A5A60000: the ring 0 stack at ESP 5A5A7000
        .quad   0
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x0000FA0F0000FFFF              # 30 (33) code16 ring 3, base F0000: the cases
        .quad   0x0000FA0F0000FFFF              # 38 (3B) code16 ring 3, base F0000: the targets
        .word   0xFFFF, SBASE & 0xFFFF          # 40 (43) data16 ring 3: the stack, B = 0
        .byte   SBASE >> 16, 0xF2, 0x00, 0x00
        .word   0xFFFF, DBASE & 0xFFFF          # 48 (4B) data16 ring 3: DS
        .byte   DBASE >> 16, 0xF2, 0x00, 0x00
        .word   0xFFFF, DBASE & 0xFFFF          # 50 (53) data16 ring 3 (made not present)
        .byte   DBASE >> 16, 0xF2, 0x00, 0x00
        .word   0xFFFF, 0x0000                  # 58 (5B) data16 ring 3: a second stack (made not present)
        .byte   0x07, 0xF2, 0x00, 0x00
gdt_end:
        .org    0x8400                          # the IDT
idt:    .rept   0x0B
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   h_np, 0x08, 0x8E00, 0x000F      # 0B #NP
        .word   h_np, 0x08, 0x8E00, 0x000F      # 0C #SS
        .word   unexp, 0x08, 0x8E00, 0x000F     # 0D #GP
        .word   h_pf, 0x08, 0x8E00, 0x000F      # 0E #PF
        .rept   0x11
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   irq0, 0x08, 0x8E00, 0x000F      # 20: IRQ 0
        .rept   0x1F
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   int40, 0x08, 0xEE00, 0x000F     # 40 (DPL 3)
        .word   fin, 0x08, 0xEE00, 0x000F       # 41 (DPL 3)
        .word   tint16, 0x3B, 0xE600, 0x0000    # 42: 16-bit interrupt gate, DPL 3, to ring 3
        .word   tint32, 0x3B, 0xEE00, 0x0000    # 43: 32-bit interrupt gate, DPL 3, to ring 3
idt_end:
        .org    0x8800
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
gdtr2:  .word   gdt_end - gdt - 1
        .long   GDTR
idtr:   .word   idt_end - idt - 1
        .long   B + idt
        .code32
        .org    0xE000                          # IRQ 0 (skipped in the comparison)
irq0:   push    eax
        mov     al, 0x20
        out     0x20, al
        pop     eax
        iretd
irqon:  pushfd                                  # the 8259s and the PIT (mode 2, count 47) - RTL only (QEMU: CD / NW)
        push    eax
        mov     eax, cr0
        test    eax, 0x60000000
        jnz     1f
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x28
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFF
        out     0xA1, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0x34
        out     0x43, al
        mov     al, 47
        out     0x40, al
        xor     al, al
        out     0x40, al
1:      pop     eax
        popfd
        ret

        .org    0xE200
unexp:  mov     al, 0xBD                        # (an unexpected fault: POST BD, its vector unknown - stop)
        out     0x80, al
        hlt
        jmp     unexp

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
