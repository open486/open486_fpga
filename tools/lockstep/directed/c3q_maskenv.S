# Core 3 (quake): Quake's MaskExceptions (fnstenv [60CC4h]; or dword [60CC4h], 3Fh; fldenv [60CC4h]) and
# Sys_SetFPCW (fnstcw [60CF0h]; mov eax, [60CF0h]; three derived control words stored; fldcw of each) right after
# each other, the integer read-modify-write on the x87 environment the FPU is still storing (pending pieces). Rounds
# start from different control words (some exceptions unmasked) and sticky status flags (masked errors raised
# before); the status / control words read back after each step.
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
        xor     edi, edi
        xor     esi, esi
        xor     ecx, ecx
round:  fninit
        fld1
        fld     dword ptr [three + 0xF0000]
        fdivp   st(1), st                       # PE (masked: CW 037Fh after FNINIT)
        fstp    st(0)
        mov     eax, ecx
        imul    eax, eax, 0x0123
        and     ax, 0x0F00
        or      ax, 0x007F
        test    cl, 1
        jz      1f
        and     ax, 0xFFDF                      # odd rounds: PM unmasked before MaskExceptions, the flags cleared
        fnclex                                  # (unmasking a set flag sets ES on Intel and on our FPU, not in QEMU)
1:      mov     [0x5000], ax
        fldcw   [0x5000]
        fnstsw  [0x5004]
        movzx   eax, word ptr [0x5004]
        add     esi, eax
        # MaskExceptions
        fnstenv [0x60CC4]
        and     dword ptr [0x60CC4], 0xFFFF     # (the reserved upper half: FFFFh as Intel, QEMU 0 - cleared)
        or      dword ptr [0x60CC4], 0x3F
        fldenv  [0x60CC4]
        fnstcw  [0x5008]
        movzx   eax, word ptr [0x5008]
        add     edi, eax
        fnstsw  [0x500C]
        and     word ptr [0x500C], 0xFDFF
        movzx   eax, word ptr [0x500C]
        add     esi, eax
        # Sys_SetFPCW
        fnstcw  [0x60CF0]
        mov     eax, [0x60CF0]
        and     ah, 0xF0
        or      ah, 0x03
        mov     [0x60CEC], eax
        and     ah, 0xF0
        or      ah, 0x0C
        mov     [0x60CE8], eax
        and     ah, 0xF0
        or      ah, 0x08
        mov     [0x60CE4], eax
        fldcw   [0x60CE8]
        fld     dword ptr [val + 0xF0000]
        frndint
        fistp   dword ptr [0x5010]
        add     edi, [0x5010]
        fldcw   [0x60CEC]
        fnstcw  [0x5014]
        movzx   eax, word ptr [0x5014]
        add     edi, eax
        fldcw   [0x60CE4]
        fld     dword ptr [val + 0xF0000]
        frndint
        fistp   dword ptr [0x5010]
        add     edi, [0x5010]
        fnstsw  [0x5018]
        and     word ptr [0x5018], 0xFDFF
        movzx   eax, word ptr [0x5018]
        add     esi, eax
        inc     ecx
        cmp     ecx, 12
        jne     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 2
three:  .float  3.0
val:    .float  -2.6
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
