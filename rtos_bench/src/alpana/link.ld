OUTPUT_ARCH("riscv")
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text : { *(.text*) }
  .rodata : { *(.rodata*) *(.srodata*) }
  . = ALIGN(16);
  .data : { *(.data*) }
  .sdata : { __global_pointer$ = . + 0x800; *(.sdata*) }
  . = ALIGN(16);
  __bss_start = .;
  .sbss : { *(.sbss*) }
  .bss : { *(.bss*) *(COMMON) }
  . = ALIGN(16);
  __bss_end = .;
  . += 0x4000; _stack_top = .;               /* main/boot stack (tasks use the FreeRTOS heap) */
  . = ALIGN(64);
  .bigbss (NOLOAD) : { *(.bigbss*) }         /* 1 MB pool + matrices: written before read, not cleared */
  ASSERT(. <= 0x88000000, "does not fit in 128 MB DDR2")
}
