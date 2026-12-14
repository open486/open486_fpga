/* Link layout for a VxD (tools/mkle.py): code and data in one section at address 0,
   which becomes the VxD's single (locked) LE object. Link with -q to keep relocations. */
SECTIONS
{
    .text 0 : { *(.text) *(.data) *(.rodata*) *(.bss) *(COMMON) }
    /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame) }
}
