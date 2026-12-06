/* FreeRTOSConfig.h - Cortex-M3, QEMU mps2-an385 (25 MHz SysTick in virtual time) */
#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H
#include <stdint.h>
#define configCPU_CLOCK_HZ                ( 25000000UL )
#ifndef TICK_HZ
#define TICK_HZ 1000
#endif
#define configTICK_RATE_HZ                ( ( TickType_t ) TICK_HZ )
#define configUSE_PREEMPTION              1
#define configUSE_TIME_SLICING            1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configMAX_PRIORITIES              6
#define configMINIMAL_STACK_SIZE          ( 256 )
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
#define configKERNEL_INTERRUPT_PRIORITY         255
#define configMAX_SYSCALL_INTERRUPT_PRIORITY    160   /* 5 << 5 : top 3 priority bits */
#define INCLUDE_vTaskDelay                1
#define INCLUDE_xTaskDelayUntil           1
#define INCLUDE_vTaskSuspend              1
#define INCLUDE_xTaskGetSchedulerState    1
#define configASSERT( x )  if( ( x ) == 0 ) { extern void plat_exit(int); extern int printf(const char *, ...); taskDISABLE_INTERRUPTS(); printf("\nASSERT %s:%d\n", __FILE__, __LINE__); plat_exit( 6 ); }
#define vPortSVCHandler     SVC_Handler
#define xPortPendSVHandler  PendSV_Handler
#define xPortSysTickHandler SysTick_Handler
#endif
