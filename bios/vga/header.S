# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Option ROM header (docs/VGA_BIOS_IMPL.md 1.3). Must be the first thing in the image.

        .section .header, "ax"
rom_start:
        .byte   0x55, 0xAA              # signature
        .byte   0x40                    # size: 32 KB in 512-byte blocks
        jmp     vga_post                # C000:0003, far-called by the system BIOS
        .org    rom_start + 0x06
        .ascii  "VSVGA"                 # (06h-17h: free)
        .org    rom_start + 0x18
        .word   0                       # no PCI data structure (ISA)
        .word   0
        .org    rom_start + 0x1E
        .ascii  "IBM"                   # checked by some old detection code
        .byte   0
banner: .ascii  "Vayner Systems VGA BIOS v"
        VERSION_STR
        .byte   13, 10, 0
copyright:
        .asciz  "Copyright 2026 Vayner Systems - Apache License 2.0"
