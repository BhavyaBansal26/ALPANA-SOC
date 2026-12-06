/* lib.h shim: CoreMark port for Cortex-M3 on QEMU (counts instructions via icount) */
#ifndef ALPANA_LIB_H
#define ALPANA_LIB_H
#include <stdint.h>
#include <stddef.h>
#include "../../common/plat.h"
#include "../../common/fmt.h"
#define CPU_HZ 31250000u
#define read_csr(r) ((uint32_t)plat_cycles())
static inline uint64_t rdcycle64(void)   { return plat_cycles(); }
static inline uint64_t rdinstret64(void) { return plat_cycles(); }
#define print_fix pfix
static inline void halt(int c) { plat_exit(c); }
#endif
