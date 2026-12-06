ENTRY(Reset_Handler)
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 4M }
SECTIONS {
  .vectors : { KEEP(*(.vectors)) } > RAM
  .text : { *(.text*) *(.rodata*) } > RAM
  .data : { *(.data*) } > RAM
  . = ALIGN(4);
  __bss_start = .;
  .bss : { *(.bss*) *(COMMON) } > RAM
  . = ALIGN(4);
  __bss_end = .;
  .bigbss (NOLOAD) : ALIGN(64) { *(.bigbss*) } > RAM
  .stack (NOLOAD) : ALIGN(8) { . += 0x4000; _stack_top = .; } > RAM
}
