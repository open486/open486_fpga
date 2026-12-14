# Macros for building a 16-bit Windows NE DLL with GNU as (see tools/mkne.py).
# Code goes in .text (NE segment 2), data in .data (segment 1, DGROUP). Each macro leaves
# 0xFFFF in the location to be fixed up and records the fixup in .fixup.

        .macro  FIXUP kind, loc, a=0, b=0
        .pushsection .fixup, "a"
        .word   \kind, \loc, \a, \b
        .popsection
        .endm

# Far call to an imported function: module index (1-based, order of --import), ordinal.
        .macro  CALLIMP mod, ord
        .byte   0x9A
.Lci\@: .word   0xFFFF, 0
        FIXUP   2, .Lci\@, \mod, \ord
        .endm

# Far jump to an imported function (for forwarding an export unchanged).
        .macro  JMPIMP mod, ord
        .byte   0xEA
.Lji\@: .word   0xFFFF, 0
        FIXUP   2, .Lji\@, \mod, \ord
        .endm

# mov ax, <selector of our data segment>
        .macro  MOV_AX_DGROUP
        .byte   0xB8
.Lmd\@: .word   0xFFFF
        FIXUP   1, .Lmd\@
        .endm

# In .data: a far pointer to a code label.
        .macro  FARPTR_CODE label
.Lfp\@: .word   0xFFFF, 0
        FIXUP   3, .Lfp\@, 0, \label
        .endm

# In .data: a far pointer to an imported function.
        .macro  FARPTR_IMP mod, ord
.Lfi\@: .word   0xFFFF, 0
        FIXUP   6, .Lfi\@, \mod, \ord
        .endm
