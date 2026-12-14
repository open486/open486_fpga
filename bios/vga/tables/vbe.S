# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# VBE tables (docs/VGA_BIOS_IMPL.md 2.8): the modes svga_scanout shows, the strings of 4F00h.

# mode entries, 8 bytes: mode, XRES, YRES, bits per pixel, bytes per pixel
        .p2align 1
vbe_modes:
        .word   0x101, 640, 480
        .byte   8, 1
        .word   0x103, 800, 600
        .byte   8, 1
        .word   0x105, 1024, 768
        .byte   8, 1
        .word   0x111, 640, 480
        .byte   16, 2
        .word   0x114, 800, 600
        .byte   16, 2
        .word   0x117, 1024, 768
        .byte   16, 2
        .word   0xFFFF
        .set VBE_NMODES, 6

# the list 4F00h points at (VideoModePtr), in ROM for a VBE 1.x caller
vbe_modelist:
        .word   0x101, 0x103, 0x105, 0x111, 0x114, 0x117, 0xFFFF
vbe_modelist_end:

vbe_s_oem:      .asciz  "Vayner Systems VGA BIOS"
vbe_s_vendor:   .asciz  "Vayner Systems"
vbe_s_product:  .asciz  "Arty SVGA"
vbe_s_rev:      VERSION_STR
                .byte   0
vbe_s_end:
