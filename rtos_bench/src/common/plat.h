/* plat.h - what each platform provides to the portable RTOS workload */
#ifndef PLAT_H
#define PLAT_H
#include <stdint.h>
void        plat_init(void);            /* UART etc., called first in main()            */
void        plat_putc(int c);
uint64_t    plat_cycles(void);          /* core clock cycles (QEMU: estimated instructions) */
uint32_t    plat_hz(void);              /* units of plat_cycles() per second            */
const char *plat_name(void);
const char *plat_unit(void);            /* "cycles" or "instr"                          */
void        plat_exit(int code);        /* never returns                                */
#endif
