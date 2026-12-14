# Directed lockstep test (CPU586, the Pentium personality - core3-work/runs/pentium_spec.md, 7.2): the CPU's identity.
# EDX after reset (the signature 052Ch: family 5 model 2 stepping C), CPUID leaves 0 / 1 / 2 / 80000000h (any leaf
# >= 1 returns leaf 1's values: EAX 052Ch, EDX 0131h = FPU TSC MSR CX8, EBX = ECX = 0), and EFLAGS.ID toggling.
# QEMU's reference runs the same CPU (lsrun.sh: 486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de); the
# expect lines pin the values on the RTL side too.
# lockstep-cpu: 586
# tools/lockstep/run.sh tools/lockstep/directed/p5_cpuid.S real
# lockstep-expect: esi 0000052c e0
# lockstep-expect: eax 00000001 e1
# lockstep-expect: ebx 756e6547 e1
# lockstep-expect: edx 49656e69 e1
# lockstep-expect: ecx 6c65746e e1
# lockstep-expect: eax 0000052c e2
# lockstep-expect: edx 00000131 e2
# lockstep-expect: ebx 00000000 e2
# lockstep-expect: ecx 00000000 e2
# lockstep-accept: ebx 0 800          (QEMU: leaf 1 EBX = CLFLUSH line size 8, set for every model; a P54C returns 0)
# lockstep-accept: ecx 0 80000000     (QEMU: leaf 1 ECX bit 31, its hypervisor bit; a P54C returns 0)
        .intel_syntax noprefix
        .code16
        .text
_start: mov     esi, edx                        # EDX after reset
e0:     cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ebx, 0x11111111
        mov     ecx, 0x22222222
        xor     eax, eax
        cpuid                                   # leaf 0: the highest leaf, "GenuineIntel"
e1:     mov     ebx, 0x11111111
        mov     ecx, 0x22222222
        mov     eax, 1
        cpuid                                   # leaf 1: the signature and the feature bits
e2:     mov     edi, eax
        mov     ebp, edx
        mov     eax, 2
        cpuid                                   # leaf 2 (beyond the highest: leaf 1's values)
        mov     eax, 0x80000000
        cpuid                                   # (QEMU: no extended leaves on this model -> also the highest basic leaf)
        mov     eax, 0x1234
        cpuid
        # EFLAGS.ID (bit 21): toggles (a CPU with CPUID)
        pushfd
        pop     eax
        mov     ecx, eax
        xor     eax, 0x00200000
        push    eax
        popfd
        pushfd
        pop     eax
        xor     eax, ecx                        # 00200000h: it toggled
        push    ecx
        popfd
        pushfd
        pop     edx
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
