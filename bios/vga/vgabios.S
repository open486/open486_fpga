# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Vayner Systems VGA BIOS - top file (docs/VGA_BIOS_IMPL.md). One assembly unit: every source
# is included here; vgabios.ld puts the header first and checks the 32 KB limit.
# Real mode and V86 mode alike: 16-bit addressing, nothing above i486, the ROM is never
# written (all state is in the BDA or in the hardware).

        .intel_syntax noprefix
        .code16
        .arch i486

        .include "bda.inc"
        .include "version.inc"

        .include "header.S"

        .text
        .include "init.S"
        .include "int10.S"
        .include "regs.S"
        .include "modeset.S"
        .include "text.S"
        .include "gfx.S"
        .include "font.S"
        .include "palette.S"
        .include "info.S"
        .include "vbe.S"

        .section .rodata
        .include "tables/modes.S"
        .include "tables/misc.S"
        .include "tables/vbe.S"

        .section .fonts, "a"
        .p2align 4
font8:  .incbin "font8x8.bin"
font14: .incbin "font8x14.bin"
font16: .incbin "font8x16.bin"
