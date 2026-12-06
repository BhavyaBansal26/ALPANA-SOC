/* app.c - FreeRTOS mixed workload, identical on every platform
 *
 * Phase 1 (bare, before the scheduler): cost of one job of each kernel.
 * Phase 2 (FreeRTOS, preemptive, 1 kHz tick, time slicing):
 *   A  prio 4  ctrl    every tick (1 ms)    FPU-heavy hard real-time loop: deadline misses, jitter
 *   D  prio 3  telem   every 250 ticks      UART status line (also uses the FPU to format)
 *   B  prio 1  dsp     background, sliced   FFT + matmul (FPU + 48 KB working set)
 *   C  prio 1  mem     background, sliced   256 KB copy + CRC + compare (memory system)
 *   R  prio 5  report  wakes when A has run RUN_TICKS jobs, prints the results
 * B and C share a priority, so the kernel time-slices them every tick: this keeps
 * FPU-context save/restore and cache thrashing between the two in the measurement. */
#include "FreeRTOS.h"
#include "task.h"
#include "plat.h"
#include "fmt.h"
#include "kernels.h"
#include "golden.h"

#ifndef RUN_TICKS
#define RUN_TICKS 2000
#endif
#ifndef CTRL_PERIOD
#define CTRL_PERIOD 1          /* control period in ticks: 1 = 1 kHz, 4 = 250 Hz */
#endif
#ifndef PH1_CTRL
#define PH1_CTRL 200           /* phase-1 repetitions (reduced for slow RTL simulation) */
#endif
#ifndef PH1_DSP
#define PH1_DSP 2
#endif
#ifndef PH1_MEM
#define PH1_MEM 2
#endif
#if RUN_TICKS > G_CHK_EVERY * G_CHK_N
#error RUN_TICKS beyond the golden table
#endif

static ctrl_t ctrl;
uint64_t rt_base;
static int fails;
static TaskHandle_t hA, hB, hC, hD, hR;

/* ---- task A statistics ---- */
static volatile uint32_t a_jobs, a_miss, a_hashbad;
static uint64_t a_prev, a_pmin = ~0ull, a_pmax, a_t0;
static uint64_t a_emax, a_esum, a_emin = ~0ull;
/* ---- background ---- */
static volatile uint32_t b_jobs, b_bad, c_jobs, c_bad, d_lines;
static uint64_t b_best = ~0ull, c_best = ~0ull;

/* ------------------------------------------------------------------ */
static void taskA(void *arg) {
  (void)arg;
  TickType_t last = xTaskGetTickCount();
  for (;;) {
    BaseType_t on_time = xTaskDelayUntil(&last, CTRL_PERIOD);
    uint64_t w = plat_cycles();
    if (!on_time && a_jobs) a_miss++;
    if (a_jobs) { uint64_t p = w - a_prev; if (p < a_pmin) a_pmin = p; if (p > a_pmax) a_pmax = p; }
    else a_t0 = w;
    a_prev = w;
#ifdef SMOKE
    uint32_t h = a_jobs < 10 ? g_ctrl_first[0] : 0;          /* scheduler smoke test: no real work */
#else
    uint32_t h = ctrl_step(&ctrl);
#endif
    uint64_t e = plat_cycles() - w;
    a_esum += e; if (e > a_emax) a_emax = e; if (e < a_emin) a_emin = e;
    a_jobs++;
#ifndef SMOKE
    if (a_jobs % G_CHK_EVERY == 0 && h != g_ctrl_hash[a_jobs / G_CHK_EVERY - 1]) a_hashbad++;
#endif
    if (a_jobs == RUN_TICKS) { xTaskNotifyGive(hR); vTaskSuspend(NULL); }
  }
}

static void taskB(void *arg) {
  (void)arg;
  for (;;) {
    uint64_t t = plat_cycles();
#ifdef SMOKE
    uint32_t h = G_DSP_HASH; for (volatile int i = 0; i < 2000; i++) ;
#else
    uint32_t h = dsp_job();
#endif
    t = plat_cycles() - t; if (t < b_best) b_best = t;
    if (h != G_DSP_HASH) b_bad++;
    b_jobs++;
  }
}

static void taskC(void *arg) {
  (void)arg;
  for (;;) {
    uint64_t t = plat_cycles();
#ifdef SMOKE
    uint32_t crc = G_MEM_CRC; for (volatile int i = 0; i < 2000; i++) ;
#else
    uint32_t crc = mem_job(c_jobs);
#endif
    t = plat_cycles() - t; if (t < c_best) c_best = t;
    if (crc != G_MEM_CRC) c_bad++;
    c_jobs++;
  }
}

static void taskD(void *arg) {
  (void)arg;
  TickType_t last = xTaskGetTickCount();
  for (;;) {
    xTaskDelayUntil(&last, 250);
    printf("  [t=%5u ms] A %5u jobs %u miss | B %u | C %u | motor ", (unsigned)(xTaskGetTickCount()),
           (unsigned)a_jobs, (unsigned)a_miss, (unsigned)b_jobs, (unsigned)c_jobs);
    pflt(ctrl.motor[0], 3); printf(" roll "); pflt(ctrl.x[0], 4); printf("\n");
    d_lines++;
  }
}

static void us(uint64_t cyc) { pfix(cyc * 1000000ull, plat_hz(), 1); printf(" us"); }

static void taskR(void *arg) {
  (void)arg;
  ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
  uint64_t wall = plat_cycles() - a_t0;
  vTaskSuspend(hB); vTaskSuspend(hC); vTaskSuspend(hD);
  TaskStatus_t st[8]; configRUN_TIME_COUNTER_TYPE total = 0;
  UBaseType_t n = uxTaskGetSystemState(st, 8, &total);

  printf("\n--- Phase 2: FreeRTOS run, %u control periods at %u Hz (", (unsigned)RUN_TICKS, (unsigned)(configTICK_RATE_HZ / CTRL_PERIOD)); us(wall); printf(" wall) ---\n");
  uint64_t per = (uint64_t)plat_hz() * CTRL_PERIOD / configTICK_RATE_HZ;
  printf("  A ctrl  : jobs %u, deadline misses %u, hash errors %u\n", (unsigned)a_jobs, (unsigned)a_miss, (unsigned)a_hashbad);
  printf("            exec  min "); us(a_emin); printf("  avg "); us(a_esum / a_jobs); printf("  max "); us(a_emax); printf("\n");
  printf("            period min "); us(a_pmin); printf("  max "); us(a_pmax);
  printf("  (nominal ~"); us(per); printf(")\n");
  uint64_t jit = (a_pmax > per ? a_pmax - per : 0); uint64_t jit2 = (per > a_pmin ? per - a_pmin : 0);
  if (jit2 > jit) jit = jit2;
  printf("            jitter (max |period-nominal|) "); us(jit); printf("\n");
  printf("            CPU load of A = "); pfix(a_esum * 100, wall, 1); printf(" %%\n");
  printf("  B dsp   : jobs %u (", (unsigned)b_jobs); pfix((uint64_t)b_jobs * plat_hz(), wall, 2);
  printf(" /s), errors %u, best job ", (unsigned)b_bad); us(b_best == ~0ull ? 0 : b_best); printf("\n");
  printf("  C mem   : jobs %u (", (unsigned)c_jobs); pfix((uint64_t)c_jobs * plat_hz(), wall, 2);
  printf(" /s = "); pfix((uint64_t)c_jobs * (MEM_BYTES / 1024) * plat_hz(), wall * 1024, 2);
  printf(" MB/s copied+CRC'd), errors %u\n", (unsigned)c_bad);
  printf("  D telem : %u lines\n", (unsigned)d_lines);
  printf("  run-time share:");
  for (UBaseType_t i = 0; i < n; i++) { printf(" %s ", st[i].pcTaskName); pfix((uint64_t)st[i].ulRunTimeCounter * 100, total, 1); printf("%%"); }
  printf("\n");
  fails += (int)a_hashbad + (int)b_bad + (int)c_bad;
  if (a_jobs < RUN_TICKS) fails++;
  printf("\n RESULT: %s  (functional %s, %u deadline misses)\n", fails ? "FAIL" : "PASS",
         fails ? "errors" : "all checksums match IEEE-754 reference", (unsigned)a_miss);
  plat_exit(fails);
}

/* ------------------------------------------------------------------ */
static void phase1(void) {
  printf("\n--- Phase 1: one job of each kernel, no RTOS (%s) ---\n", plat_unit());
  static ctrl_t c; ctrl_init(&c);
  uint64_t best = ~0ull, sum = 0; uint32_t h = 0;
  int skip = PH1_CTRL > 20 ? 10 : 1, cnt = 0;
  for (int i = 0; i < PH1_CTRL; i++) {
    uint64_t t = plat_cycles(); h = ctrl_step(&c); t = plat_cycles() - t;
    if (i < 10 && h != g_ctrl_first[i]) { fails++; printf("  ctrl hash mismatch at step %d\n", i + 1); }
    if (i >= skip) { sum += t; cnt++; if (t < best) best = t; }
    if ((i + 1) % G_CHK_EVERY == 0 && h != g_ctrl_hash[i / G_CHK_EVERY]) { fails++; printf("  ctrl hash mismatch at step %d\n", i + 1); }
  }
  if (cnt) {
    printf("  ctrl step (Kalman+AHRS+PID) : %8u %s  = ", (unsigned)(sum / cnt), plat_unit()); us(sum / cnt);
    printf("  -> max loop rate "); pfix((uint64_t)plat_hz() * cnt, sum, 0); printf(" Hz\n");
  }
#ifndef SMOKE
  dsp_init(); mem_init();
#endif
  best = ~0ull;
  for (int i = 0; i < PH1_DSP; i++) {
    uint64_t t = plat_cycles(); h = dsp_job(); t = plat_cycles() - t; if (t < best) best = t;
    if (h != G_DSP_HASH) { fails++; printf("  dsp hash %08x != %08x\n", (unsigned)h, (unsigned)G_DSP_HASH); }
  }
  if (PH1_DSP) { printf("  dsp job (FFT1024 + mm64)    : %8u %s  = ", (unsigned)best, plat_unit()); us(best); printf("\n"); }
  best = ~0ull;
  for (int i = 0; i < PH1_MEM; i++) {
    uint64_t t = plat_cycles(); h = mem_job((uint32_t)i); t = plat_cycles() - t; if (t < best) best = t;
    if (h != G_MEM_CRC) { fails++; printf("  mem crc %08x != %08x\n", (unsigned)h, (unsigned)G_MEM_CRC); }
  }
  if (PH1_MEM) { printf("  mem job (256 KB copy+CRC)   : %8u %s  = ", (unsigned)best, plat_unit()); us(best);
    printf(" -> "); pfix((uint64_t)(MEM_BYTES / 1024) * plat_hz(), best * 1024, 2); printf(" MB/s\n"); }
  printf("  phase 1 checks: %s\n", fails ? "FAIL" : "all match IEEE-754 reference");
}

int main(void) {
  plat_init();
  printf("\n==========================================================\n");
  printf(" RTOS mixed workload: %s\n", plat_name());
  printf(" FreeRTOS %s, tick %u Hz, control loop %u Hz, %u control periods\n", tskKERNEL_VERSION_NUMBER,
         (unsigned)configTICK_RATE_HZ, (unsigned)(configTICK_RATE_HZ / CTRL_PERIOD), (unsigned)RUN_TICKS);
  printf("==========================================================\n");
  phase1();
  ctrl_init(&ctrl);
  xTaskCreate(taskA, "ctrl",  1024, NULL, 4, &hA);
  xTaskCreate(taskB, "dsp",   1024, NULL, 1, &hB);
  xTaskCreate(taskC, "mem",   1024, NULL, 1, &hC);
  xTaskCreate(taskD, "telem", 1024, NULL, 3, &hD);
  xTaskCreate(taskR, "report",1024, NULL, 5, &hR);
  printf("\n--- Phase 2: starting scheduler ---\n");
  rt_base = plat_cycles();
  vTaskStartScheduler();
  printf("scheduler failed to start\n");
  plat_exit(3);
  return 0;
}

/* ---- hooks ---- */
void vApplicationStackOverflowHook(TaskHandle_t t, char *name) { (void)t; printf("\n*** stack overflow in %s\n", name); plat_exit(4); }
void vApplicationMallocFailedHook(void) { printf("\n*** malloc failed\n"); plat_exit(5); }
