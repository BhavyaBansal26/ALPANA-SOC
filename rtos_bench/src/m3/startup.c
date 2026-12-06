/* startup.c - minimal Cortex-M3 vector table + reset for QEMU mps2-an385 (all in SSRAM1 @ 0) */
#include <stdint.h>
extern uint32_t _stack_top, __bss_start, __bss_end;
extern int main(void);
void SVC_Handler(void); void PendSV_Handler(void); void SysTick_Handler(void);
extern void plat_exit(int);
void Reset_Handler(void) {
  for (uint32_t *p = &__bss_start; p < &__bss_end; ) *p++ = 0;
  main();
  for (;;) ;
}
void Fault_Handler(void) {
  extern int printf(const char *, ...);
  uint32_t cfsr = *(volatile uint32_t *)0xE000ED28u;
  printf("\n*** HardFault CFSR=%x\n", (unsigned)cfsr);
  plat_exit(7);
}
__attribute__((section(".vectors"), used)) void (*const vectors[48])(void) = {
  (void (*)(void))&_stack_top, Reset_Handler, Fault_Handler, Fault_Handler, Fault_Handler, Fault_Handler,
  Fault_Handler, 0, 0, 0, 0, SVC_Handler, Fault_Handler, 0, PendSV_Handler, SysTick_Handler,
};
