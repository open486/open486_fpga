/* Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE) */
/* VGA BIOS image layout: header at 0, code, tables, fonts; the last byte is the checksum. */
OUTPUT_FORMAT("elf32-i386")
SECTIONS
{
    . = 0;
    .rom : {
        *(.header)
        *(.text)
        *(.rodata) *(.rodata.*)
        *(.fonts)
    }
    /DISCARD/ : { *(.data) *(.bss) *(.note*) *(.comment) *(.eh_frame) }
    ASSERT(SIZEOF(.rom) <= 0x7FFF, "VGA BIOS larger than 32 KB - 1 (the last byte is the checksum)")
}
