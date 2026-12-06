/* plat_m3.c - Cortex-M3 on QEMU mps2-an385, run with  -icount shift=4
 * (1 instruction = 16 ns of virtual time = a 62.5 MIPS core: an M3 at 62.5 MHz with CPI 1). CMSDK timer0 runs at 25 MHz
 * of virtual time, so instructions = timer ticks * 40 / 16. */
#include "plat.h"
#include <stdint.h>
#define UART0_DATA  (*(volatile uint32_t *)0x40004000u)
#define UART0_STATE (*(volatile uint32_t *)0x40004004u)
#define UART0_CTRL  (*(volatile uint32_t *)0x40004008u)
#define UART0_BDIV  (*(volatile uint32_t *)0x40004010u)
#define T0_CTRL     (*(volatile uint32_t *)0x40000000u)
#define T0_VALUE    (*(volatile uint32_t *)0x40000004u)
#define T0_RELOAD   (*(volatile uint32_t *)0x40000008u)
#define ICOUNT_SHIFT 4

void plat_init(void) {
  UART0_BDIV = 16; UART0_CTRL = 1;
  T0_RELOAD = 0xFFFFFFFFu; T0_VALUE = 0xFFFFFFFFu; T0_CTRL = 1;
}
void plat_putc(int c) { while (UART0_STATE & 1) ; UART0_DATA = (uint32_t)c; }
static uint32_t last, wraps;
uint64_t plat_cycles(void) {
  uint32_t primask; __asm volatile ("mrs %0, primask\n cpsid i" : "=r"(primask));
  uint32_t v = ~T0_VALUE;                         /* count up */
  if (v < last) wraps++;
  last = v;
  uint64_t ticks = ((uint64_t)wraps << 32) | v;
  __asm volatile ("msr primask, %0" :: "r"(primask));
  return ticks * 40u / (1u << ICOUNT_SHIFT);      /* -> instructions */
}
uint32_t plat_hz(void) { return 1000000000u >> ICOUNT_SHIFT; }  /* instructions per virtual second */
const char *plat_unit(void) { return "instr"; }
const char *plat_name(void) { return "Cortex-M3 (QEMU mps2-an385, soft-float, icount 62.5 MIPS = M3 @ 62.5 MHz, CPI 1)"; }
void plat_exit(int code) {
  register uint32_t r0 __asm("r0") = 0x18;                       /* SYS_EXIT */
  register uint32_t r1 __asm("r1") = code ? 0x20024u : 0x20026u; /* RunTimeError / ApplicationExit */
  __asm volatile ("bkpt 0xab" :: "r"(r0), "r"(r1));
  for (;;) ;
}
