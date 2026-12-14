/* Link layout for an NE DLL: both NE segments start at offset 0. */
SECTIONS
{
    .text  0 : { *(.text) }
    .data  0 : { *(.data) *(.rodata*) *(.bss) }
    .fixup 0 : { *(.fixup) }
    /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame) }
}
