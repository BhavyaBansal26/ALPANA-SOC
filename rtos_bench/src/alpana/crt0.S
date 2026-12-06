/* crt0.S - ALPANA RTOS startup: gp/sp, FPU on, .bss clear, FreeRTOS trap vector */
  .section .text.init
  .globl _start
_start:
  .option push
  .option norelax
  la gp, __global_pointer$
  .option pop
  la sp, _stack_top
  csrci mstatus, 8               /* boot ROM leaves MIE=1 with a timer pending */
  csrw mie, zero
  li t0, -1
  li t1, 0x02004004              /* mtimecmp hi = max: no stray timer irq */
  sw t0, 0(t1)
  la t0, freertos_risc_v_trap_handler
  csrw mtvec, t0
#ifdef __riscv_flen
  li t0, 0x2000                  /* mstatus.FS = initial */
  csrs mstatus, t0
  csrwi fcsr, 0
#endif
  la t0, __bss_start
  la t1, __bss_end
1: bgeu t0, t1, 2f
  sw zero, 0(t0)
  addi t0, t0, 4
  j 1b
2:
  call main
3: j 3b
