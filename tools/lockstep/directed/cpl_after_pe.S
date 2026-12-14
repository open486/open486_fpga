# Directed lockstep test: CPL is 0 right after setting PE, whatever the low bits of the
# real-mode CS selector (here EFFF): DS/ES/SS loads of DPL-0 data must succeed (found by
# FreeDOS HIMEM on our core). Run: tools/lockstep/run.sh tools/lockstep/directed/cpl_after_pe.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        ljmp    0xEFFF, OFFSET 1f + 0x10        # CS = EFFF (low bits 3), same code
1:      mov     eax, cr0
        or      al, 1
        mov     cr0, eax                        # PE = 1, CS still the real-mode selector: CPL 0
        mov     ax, 0x10
        mov     ds, ax                          # DPL 0 data: needs CPL 0
        mov     es, ax
        mov     ss, ax
        mov     ebx, dword ptr ds:[0x10000]
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     ecx, 0x1234
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
