# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Vayner Systems system BIOS (64 KB at F0000h) - top file (docs/SYS_BIOS.md). One assembly
# unit; sysbios.ld puts the code and tables below E000h and the fixed-address area above.

        .intel_syntax noprefix
        .code16
        .arch i486
        .arch .387

        .include "config.inc"
        .include "sys.inc"
        .include "version.inc"

        .text
        .include "post.S"
        .include "print.S"
        .include "kbc.S"
        .include "keyboard.S"
        .include "disk.S"
        .include "cd.S"
        .include "cdcue.S"
        .include "cdboot.S"
        .include "floppy.S"
        .include "boot.S"
        .include "int15.S"
        .include "time.S"
        .include "misc.S"
        .include "nv.S"
        .include "settings.S"
        .include "logo.S"
        .include "setup.S"
        .include "bootmenu.S"
        .include "pos.S"
        .include "qemu.S"

        .section .rodata
        .include "keytab.S"
        .text
        .include "fixed.S"
