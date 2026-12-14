/* Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE) */
/* System BIOS image: code and tables at F000:0000-DFFF, the fixed-address area at E000-FFFF. */
OUTPUT_FORMAT("elf32-i386")
SECTIONS
{
    . = 0;
    .rom : {
        *(.text)
        *(.rodata) *(.rodata.*)
        ASSERT(. <= 0xE000, "system BIOS code + tables overflow into the fixed area at E000h");
        FILL(0x00);
        . = 0xE000;
        *(.fixed)
    }
    /DISCARD/ : { *(.data) *(.bss) *(.note*) *(.comment) *(.eh_frame) }
    ASSERT(SIZEOF(.rom) == 0x10000, "system BIOS image is not 64 KB")
}
