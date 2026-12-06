/* FreeRTOSConfig.h - ALPANA32_L1 (Shakti E-class 4-stage, RV32IMAFC, 80 MHz, CLINT mtime = clk/256) */
#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H
#include <stdint.h>
#ifndef CPU_HZ
#define CPU_HZ 80000000u
#endif
#ifndef MTIME_DIV
#define MTIME_DIV 256u                        /* clint rg_tick: mtime += 1 every 256 core clocks */
#endif
#define configMTIME_BASE_ADDRESS          ( 0x0200BFF8UL )
#define configMTIMECMP_BASE_ADDRESS       ( 0x02004000UL )
#define configCPU_CLOCK_HZ                ( CPU_HZ / MTIME_DIV )   /* RISC-V port: mtime rate */
#ifndef TICK_HZ
#define TICK_HZ 1000
#endif
#define configTICK_RATE_HZ                ( ( TickType_t ) TICK_HZ )
#define configUSE_PREEMPTION              1
#define configUSE_TIME_SLICING            1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configMAX_PRIORITIES              6
#define configMINIMAL_STACK_SIZE          ( 256 )
#define configISR_STACK_SIZE_WORDS        ( 1024 )
#define configTOTAL_HEAP_SIZE             ( 64 * 1024 )
#define configMAX_TASK_NAME_LEN           ( 8 )
#define configTICK_TYPE_WIDTH_IN_BITS     TICK_TYPE_WIDTH_32_BITS
#define configIDLE_SHOULD_YIELD           1
#define configUSE_IDLE_HOOK               0
#define configUSE_TICK_HOOK               0
#define configUSE_MUTEXES                 1
#define configUSE_TASK_NOTIFICATIONS      1
#define configUSE_TRACE_FACILITY          1
#define configCHECK_FOR_STACK_OVERFLOW    2
#define configUSE_MALLOC_FAILED_HOOK      1
#define configSUPPORT_DYNAMIC_ALLOCATION  1
#define configSUPPORT_STATIC_ALLOCATION   0
#define configGENERATE_RUN_TIME_STATS     1
#define configRUN_TIME_COUNTER_TYPE       uint64_t
extern uint64_t plat_cycles(void);
extern uint64_t rt_base;   /* run-time stats start at the scheduler start, not at reset */
#define portCONFIGURE_TIMER_FOR_RUN_TIME_STATS()
#define portGET_RUN_TIME_COUNTER_VALUE()  ( plat_cycles() - rt_base )
/* configENABLE_FPU comes from the Makefile (-D), so portASM.S sees it too:
   1 = save f0-f31 + fcsr on every context switch (hard-float builds) */
#define INCLUDE_vTaskDelay                1
#define INCLUDE_xTaskDelayUntil           1
#define INCLUDE_vTaskSuspend              1
#define INCLUDE_xTaskGetSchedulerState    1
#define configASSERT( x )  if( ( x ) == 0 ) { extern void plat_exit(int); extern int printf(const char *, ...); taskDISABLE_INTERRUPTS(); printf("\nASSERT %s:%d\n", __FILE__, __LINE__); plat_exit( 6 ); }
#endif
