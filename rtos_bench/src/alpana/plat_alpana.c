/* plat_alpana.c - ALPANA32_L1 board / Verilator-sim platform layer */
#include "plat.h"
#include <stdint.h>
#ifndef CPU_HZ
#define CPU_HZ 80000000u
#endif
#ifndef BAUD_DIV
#define BAUD_DIV 43u                         /* 80 MHz / (16 * 115200) */
#endif
#define UART_BASE 0x00011300u
#define UART8(o)  (*(volatile uint8_t  *)(UART_BASE + (o)))
#define UART16(o) (*(volatile uint16_t *)(UART_BASE + (o)))

void plat_init(void) {
#ifndef SIM
  UART16(0x0) = BAUD_DIV;
#endif
}
void plat_putc(int c) {
#ifdef SIM
  while (!(UART8(0xC) & 0x2)) ;            /* testbench UART: bit1 = tx not full */
#else
  while (UART8(0xC) & 0x2) ;               /* board uart: bit1 = tx full          */
#endif
  UART8(0x4) = (uint8_t)c;
}
uint64_t plat_cycles(void) {
#if __riscv_xlen == 64
  uint64_t v; asm volatile ("csrr %0, mcycle" : "=r"(v)); return v;
#else
  uint32_t hi, lo, hi2;
  do { asm volatile ("csrr %0, mcycleh" : "=r"(hi)); asm volatile ("csrr %0, mcycle" : "=r"(lo));
       asm volatile ("csrr %0, mcycleh" : "=r"(hi2)); } while (hi != hi2);
  return ((uint64_t)hi << 32) | lo;
#endif
}
uint32_t plat_hz(void) { return CPU_HZ; }
const char *plat_unit(void) { return "cycles"; }
#ifndef PLAT_NAME
#ifdef STOCK_E
#define PLAT_NAME "Stock Shakti E-class (3-stage RV32IMAC, soft-float, no cache, DDR2, 50 MHz)"
#else
#define PLAT_NAME "ALPANA32_L1  (Shakti E 4-stage RV32IMAFC + SP FPU, 16K I$ / 8K D$, 80 MHz)"
#endif
#endif
const char *plat_name(void) { return PLAT_NAME; }

void plat_exit(int code) {
  asm volatile ("csrci mstatus, 8");
  while (!(UART8(0xC) & 0x1)) ;             /* tx fifo empty */
  for (volatile int i = 0; i < 4000; i++) ;
#ifdef SIM
  static volatile uint32_t sig[4];
  sig[0] = (uint32_t)code; sig[1] = 0x600d;
  volatile uint32_t *s = (volatile uint32_t *)0x20000;
  s[0] = (uint32_t)(uintptr_t)&sig[0]; s[2] = (uint32_t)(uintptr_t)&sig[4]; s[3] = 0;
#else
  (void)code;
  asm volatile ("csrw mie, zero");
  *(volatile uint32_t *)0x02004004u = 0xFFFFFFFFu;     /* mtimecmp hi */
  volatile uint32_t *park = (volatile uint32_t *)0x2C00; /* park in boot RAM so OpenOCD can halt */
  park[0] = 0x0000006fu;
  asm volatile ("fence; fence.i" ::: "memory");
  ((void (*)(void))0x2C00)();
#endif
  for (;;) asm volatile ("nop");
}
