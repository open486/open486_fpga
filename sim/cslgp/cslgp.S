# Self-checking ROM test (cslgp): a near transfer to a target past the CS limit - #GP(0), reported at the target as
# core 2 (ao486) does: the fetch finds no byte within the limit. (Not a lockstep test: QEMU checks the limit only at
# a translated block's start and runs on past it here.) Windows 98's VMM sets ring-0 CS's limit to
# FF000FFF and RETs / JMPs to code above it on purpose; its #GP handler takes over. Core 3 had no fault for it: D1
# waited for bytes that never came (the Win98 boot / shutdown hang). Here: 32-bit code segment 60 (base F0000h) whose
# limit ends at seg60e; RET, JMP rel32, JMP reg, Jcc, CALL rel32 and a far RET to targets 0 / 1 / 7 / 40h bytes past it,
# each several times (the BTB learns the targets: the later ones are predicted). The #GP handler (CS 58, base F0000h,
# 4 GB) checks the error code (0), CS (60h) and the faulting EIP against the expected one, and resumes at ESI.
# PASS: every fault as expected, 6 per round, each round's EAX 165h. The old core 3 hangs (cycle limit: FAIL).
# Run: make -C sim/pc_soc_c verilator ROM=cslgp_test   (DEFINES with CORE3)
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
        .set IDT, 0x900
        .set B, 0xF0000
        .text
_start: cli
        cld
        mov     eax, cr0                        # CD / NW off: QEMU resets CR0 to 60000010h, our cores to 10h
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        push    cs
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        mov     di, IDT                         # IDT: 14 gates, only #GP (13) used
        mov     cx, 14 * 4
        xor     ax, ax
        rep stosw
        mov     word ptr [IDT + 13 * 8 + 0], OFFSET gph - _start
        mov     word ptr [IDT + 13 * 8 + 2], 0x58
        mov     word ptr [IDT + 13 * 8 + 4], 0x8E00
        mov     word ptr [IDT + 13 * 8 + 6], 0
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA                      # JMP FAR 58:p32 (32-bit offset)
        .long   OFFSET p32 - _start
        .word   0x58
        .code32
p32:    mov     ax, 0x10
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     esp, 0x8000
        xor     ebx, ebx                        # faults seen
        mov     dword ptr [0x500], 4            # rounds
round:  xor     ebx, ebx
        lcall   0x60, OFFSET t0 - seg60
        cmp     eax, 0x165
        jne     fail
        cmp     ebx, 6
        jne     fail
        dec     dword ptr [0x500]
        jnz     round
        mov     esi, B + OFFSET pass - _start
        jmp     prt
fail:   mov     esi, B + OFFSET failm - _start
prt:    mov     al, [esi]
        test    al, al
        jz      1f
        mov     dx, 0x8888
        out     dx, al
        inc     esi
        jmp     prt
1:      mov     dx, SIM_PORT
        xor     al, al
        out     dx, al
done:   hlt
        jmp     done
pass:   .asciz  "PASS\n"
failm:  .asciz  "FAIL\n"

# ---- #GP handler (CS 58): check error 0, CS 60, EIP = the expected target; resume at ESI (CS 60)
gph:    xchg    edx, [esp]                      # EDX: the error code; the frame: saved EDX, EIP, CS
        test    edx, edx
        jnz     gpbad
        cmp     word ptr [esp + 8], 0x60
        jne     gpbad
        mov     edx, [B + OFFSET exp - _start + ebx * 4]
        cmp     [esp + 4], edx
        jne     gpbad
        inc     ebx
        jmp     gpout
gpbad:  mov     ebx, 0xBAD
gpout:  mov     [esp + 4], esi
        pop     edx
        iretd
        .p2align 2
        .set    L, seg60e - seg60
exp:    .long   L, L + 1, L + 7, L + 0x40, L + 2, L + 3

# ---- segment 60: 32-bit code, base F0000h + seg60, limit seg60e - seg60 - 1
seg60:
t0:     xor     eax, eax
        mov     esi, OFFSET r1 - seg60          # RET to the first byte past the limit
        push    OFFSET seg60e - seg60
        ret
r1:     add     eax, 0x11
        mov     esi, OFFSET r2 - seg60          # JMP rel32 one byte further
        jmp     seg60e + 1
r2:     add     eax, 0x22
        mov     esi, OFFSET r3 - seg60          # JMP reg 7 bytes past
        mov     ecx, OFFSET seg60e - seg60 + 7
        jmp     ecx
r3:     add     eax, 0x33
        mov     esi, OFFSET r4 - seg60          # Jcc taken, 40h past
        cmp     eax, eax
        je      seg60e + 0x40
r4:     add     eax, 0x44
        mov     esi, OFFSET r5 - seg60          # CALL rel32 past the limit (the return address pushed, then #GP)
        call    seg60e + 2
r5:     add     esp, 4                          # (the CALL's return address)
        add     eax, 0x55
        mov     esi, OFFSET r6 - seg60          # a call / RET pair trains the return stack, then a RET past
        call    sub1
r6:     add     eax, 0x66
        retf
sub1:   add     dword ptr [esp], OFFSET seg60e - r6 + 3   # the return address moved past the limit
        ret
seg60e:
        .fill   0x50, 1, 0x90                   # bytes past the limit (in the ROM; must not run)

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0
        .quad   0
        .quad   0
        .quad   0
        .quad   0
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00CF9A0F0000FFFF              # 58: 32-bit code, base F0000h, 4 GB
        .word   (seg60e - seg60 - 1) & 0xFFFF   # 60: 32-bit code, base F0000h + seg60, byte granular
        .word   (B + seg60 - _start) & 0xFFFF
        .byte   ((B + seg60 - _start) >> 16) & 0xFF
        .byte   0x9A
        .byte   0x40
        .byte   0
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
idtr:   .word   14 * 8 - 1
        .long   IDT
        .org    0xFFF0
        .code16
        ljmp    0xF000, _start
        .org    0x10000
