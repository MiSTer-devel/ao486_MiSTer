/* Everything in one block from address 0, which mkvxd.py makes the only object of the VxD */
ENTRY(MFSLFN_DDB)
SECTIONS
{
	. = 0;
	.vxd : { *(.text .text.*) . = ALIGN(16); *(.rodata .rodata.*) . = ALIGN(16); *(.data .data.*) . = ALIGN(16); *(.bss .bss.* COMMON) . = ALIGN(4); }
	/DISCARD/ : { *(.comment) *(.note.*) *(.eh_frame) }
}
