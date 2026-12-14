# Core 3 directed tests: wraps a test body in the pm32 prologue / end (as tools/lockstep/directed/c3n_*.S).
# writes core 3 directed tests: the gen_rand.py pm32 header, a body, the end sequence
import sys
HEAD = """        .intel_syntax noprefix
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
"""
TAIL = """        mov     al, 0xEE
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
"""
def write(path, comment, body):
    with open(path, 'w') as f:
        f.write(''.join('# ' + l + '\n' for l in comment.strip().split('\n')))
        f.write(HEAD + body.rstrip() + '\n' + TAIL)
if __name__ == '__main__':
    write(sys.argv[1], sys.argv[2], open(sys.argv[3]).read())
