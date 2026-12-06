/* =============================================================================
 * l1test.c - ALPANA32 L1 cache test (16 KB I$ + 8 KB D$)
 *   [1] I$ coherence: self-modifying code in DDR2 and in boot RAM (+ fence.i)
 *   [2] D$ data integrity: mixed byte/half/word stores, set aliasing, evictions
 *   [3] write-combining: scattered byte stores, evict, re-read from DDR2
 *   [4] AMO / LR/SC on cached lines
 *   [5] latency / bandwidth: hit vs miss (pointer chase, sequential read/write)
 * ============================================================================= */
#include "lib.h"



#define DSZ   (8 * 1024)          /* D$ size: addresses DSZ apart share a set   */
#define ISZ   (16 * 1024)         /* I$ size                                     */

static uint32_t lfsr = 0xACE1u;
static uint32_t rnd(void) { lfsr ^= lfsr << 13; lfsr ^= lfsr >> 17; lfsr ^= lfsr << 5; return lfsr; }

extern char _heap_start[];

/* ---------------- [1] I$ coherence ---------------- */
static uint32_t code_ddr[16] __attribute__((aligned(64)));
typedef int (*fn_t)(void);

static void put_fn(volatile uint32_t *p, int k) {
  p[0] = 0x00000513u | ((uint32_t)(k & 0x7ff) << 20);   /* addi a0, x0, k */
  p[1] = 0x00008067u;                                    /* ret            */
  asm volatile ("fence; fence.i" ::: "memory");
}

static void test_icache(void) {
  int bad = 0;
  volatile uint32_t *boot = (volatile uint32_t *)0x2FC0;  /* free tail of boot RAM */
  for (int i = 0; i < 200; i++) {
    int k = (int)(rnd() & 0x3ff);
    put_fn(code_ddr, k);
    if (((fn_t)code_ddr)() != k) bad++;
    if (((fn_t)code_ddr)() != k) bad++;                   /* second call: I$ hit  */
    put_fn(boot, k ^ 0x155);
    if (((fn_t)(uintptr_t)0x2FC0)() != (k ^ 0x155)) bad++;
    if (((fn_t)(uintptr_t)0x2FC0)() != (k ^ 0x155)) bad++;
  }
  printf("  self-modifying code (DDR2 + boot RAM, 800 calls): %d errors\n", bad);
  g_fail += bad;
}

/* ---------------- [2] D$ data integrity ---------------- */
static uint8_t pat(uint32_t a) { return (uint8_t)((a * 2654435761u) >> 13); }

static void test_dcache(volatile uint8_t *base) {
  int bad = 0;
  const uint32_t N = 64 * 1024;                           /* 8 x the D$ */
  /* (a) random-order byte writes, word reads */
  for (uint32_t i = 0; i < N; i++) base[i] = 0;
  for (uint32_t n = 0; n < N; n++) { uint32_t a = (n * 40503u) & (N - 1); base[a] = pat(a); }
  for (uint32_t a = 0; a < N; a += 4) {
    uint32_t w = *(volatile uint32_t *)(base + a);
    uint32_t e = pat(a) | pat(a+1) << 8 | pat(a+2) << 16 | (uint32_t)pat(a+3) << 24;
    if (w != e) bad++;
  }
  /* (b) halfword writes backwards, byte reads (with sign/zero extension check) */
  for (int32_t a = N - 2; a >= 0; a -= 2) *(volatile uint16_t *)(base + a) = (uint16_t)(a ^ 0xA5A5);
  for (uint32_t a = 0; a < N; a += 2) {
    uint16_t e = (uint16_t)(a ^ 0xA5A5);
    if (base[a] != (e & 0xff) || base[a+1] != (e >> 8)) bad++;
    if (*(volatile int16_t *)(base + a) != (int16_t)e) bad++;
  }
  /* (c) set aliasing: 4 addresses DSZ apart ping-pong in one D$ set */
  volatile uint32_t *p[4];
  for (int j = 0; j < 4; j++) p[j] = (volatile uint32_t *)(base + j * DSZ + 0x40);
  for (uint32_t i = 0; i < 5000; i++) {
    int j = rnd() & 3;
    *p[j] = i * 7 + j;
    for (int k = 0; k < 4; k++) (void)*p[k];
    if (*p[j] != i * 7 + j) bad++;
  }
  printf("  byte/half/word + aliasing over 64 KB: %d errors\n", bad);
  g_fail += bad;
}

/* ---------------- [3] write-combining ---------------- */
static void test_wcomb(volatile uint8_t *base) {
  int bad = 0;
  for (int rep = 0; rep < 500; rep++) {
    volatile uint8_t *line = base + ((rnd() & 0xff) << 5);        /* one 32 B line */
    uint8_t v[32];
    for (int i = 0; i < 32; i++) v[i] = line[i];
    for (int s = 0; s < 12; s++) {                                 /* scattered stores */
      int o = rnd() & 31; uint8_t x = (uint8_t)rnd();
      line[o] = x; v[o] = x;
    }
    for (int k = 1; k <= 3; k++) (void)*(volatile uint32_t *)(line + k * DSZ);  /* evict */
    for (int i = 0; i < 32; i++) if (line[i] != v[i]) bad++;     /* re-read from DDR2 */
  }
  printf("  scattered stores -> evict -> re-read (500 lines): %d errors\n", bad);
  g_fail += bad;
}

/* ---------------- [4] atomics on cached lines ---------------- */
static volatile uint32_t amo_var __attribute__((aligned(64)));
static void test_amo(void) {
  int bad = 0;
  amo_var = 0;
  for (uint32_t i = 1; i <= 1000; i++) {
    uint32_t before = amo_var;                                     /* line now in D$ */
    uint32_t old;
    asm volatile ("amoadd.w %0, %2, (%1)" : "=r"(old) : "r"(&amo_var), "r"(i) : "memory");
    if (old != before || amo_var != before + i) bad++;
    uint32_t t, sc;
    asm volatile ("1: lr.w %0, (%2)\n addi %0, %0, 1\n sc.w %1, %0, (%2)\n bnez %1, 1b"
                  : "=&r"(t), "=&r"(sc) : "r"(&amo_var) : "memory");
    if (amo_var != before + i + 1) bad++;
  }
  printf("  amoadd + lr/sc on a cached word (1000x): %d errors\n", bad);
  g_fail += bad;
}

/* ---------------- [5] latency / bandwidth ---------------- */
static uint32_t chase(volatile uint32_t *buf, uint32_t words, uint32_t steps) {
  /* random cyclic permutation with a 32 B stride so every step is a new line */
  uint32_t lines = words / 8;
  for (uint32_t i = 0; i < lines; i++) buf[i * 8] = i;
  for (uint32_t i = lines - 1; i > 0; i--) {                       /* Sattolo shuffle */
    uint32_t j = rnd() % i, t = buf[i * 8]; buf[i * 8] = buf[j * 8]; buf[j * 8] = t;
  }
  uint32_t idx = 0;
  uint64_t c0 = rdcycle64();
  for (uint32_t s = 0; s < steps; s++) idx = buf[idx * 8];
  uint64_t c1 = rdcycle64();
  if (idx > lines) g_fail++;
  return (uint32_t)(c1 - c0);
}

static uint32_t seq_read(volatile uint32_t *buf, uint32_t words, uint32_t reps) {
  uint32_t sum = 0;
  for (uint32_t i = 0; i < words; i++) sum += buf[i];              /* warm */
  uint64_t c0 = rdcycle64();
  for (uint32_t r = 0; r < reps; r++)
    for (uint32_t i = 0; i < words; i += 8)
      sum += buf[i] + buf[i+1] + buf[i+2] + buf[i+3] + buf[i+4] + buf[i+5] + buf[i+6] + buf[i+7];
  uint64_t c1 = rdcycle64();
  if (sum == 0x12345678u) g_fail++;
  return (uint32_t)(c1 - c0);
}

static uint32_t seq_write(volatile uint32_t *buf, uint32_t words, uint32_t reps) {
  uint64_t c0 = rdcycle64();
  for (uint32_t r = 0; r < reps; r++)
    for (uint32_t i = 0; i < words; i += 8) {
      buf[i] = r; buf[i+1] = r; buf[i+2] = r; buf[i+3] = r;
      buf[i+4] = r; buf[i+5] = r; buf[i+6] = r; buf[i+7] = r;
    }
  uint64_t c1 = rdcycle64();
  return (uint32_t)(c1 - c0);
}

static void loop_body(uint32_t n) {
  uint32_t a = 1, b = 2;
  for (uint32_t i = 0; i < n; i++) { a += b; b ^= a; a += i; }
  asm volatile ("" :: "r"(a), "r"(b));
}

static void test_perf(volatile uint32_t *buf) {
  uint64_t c0, c1, i0, i1;
  /* tight loop from the I$ */
  loop_body(100);
  c0 = rdcycle64(); i0 = rdinstret64();
  loop_body(100000);
  c1 = rdcycle64(); i1 = rdinstret64();
  printf("  tight loop (I$ hit)          : CPI "); print_fix(c1 - c0, i1 - i0, 3); printf("\n");

  uint32_t st = 4000;
  uint32_t ch = chase(buf, 1024, st);        /* 4 KB: fits the D$ */
  printf("  load-to-load, 4 KB (D$ hit)  : "); print_fix(ch, st, 2); printf(" cycles/load\n");
  ch = chase(buf, 256 * 1024, st);           /* 1 MB: misses */
  printf("  load-to-load, 1 MB (D$ miss) : "); print_fix(ch, st, 2); printf(" cycles/load\n");

  uint32_t w = 1024, reps = 64;              /* 4 KB x 64 */
  uint32_t cy = seq_read(buf, w, reps);
  printf("  seq. read  4 KB x64 (hit)    : %u cycles = ", cy); print_fix((uint64_t)w * 4 * reps, cy, 3); printf(" B/cycle\n");
  w = 64 * 1024; reps = 1;                   /* 256 KB once */
  cy = seq_read(buf, w, reps);
  printf("  seq. read  256 KB (miss)    : %u cycles = ", cy); print_fix((uint64_t)w * 4 * reps, cy, 3); printf(" B/cycle\n");
  w = 1024; reps = 64;
  cy = seq_write(buf, w, reps);
  printf("  seq. write 4 KB x64         : %u cycles = ", cy); print_fix((uint64_t)w * 4 * reps, cy, 3); printf(" B/cycle\n");
  w = 64 * 1024; reps = 1;
  cy = seq_write(buf, w, reps);
  printf("  seq. write 256 KB           : %u cycles = ", cy); print_fix((uint64_t)w * 4 * reps, cy, 3); printf(" B/cycle\n");
}

int main(void) {
  volatile uint8_t *heap = (volatile uint8_t *)_heap_start;
  printf("\n==================================================\n");
  printf(" ALPANA32 L1 cache test  (I$ 16 KB, D$ 8 KB)\n");
  printf("==================================================\n");
  printf("\n[1] I-cache coherence\n");   test_icache();
  printf("\n[2] D-cache data integrity\n"); test_dcache(heap);
  printf("\n[3] write-combining queue\n"); test_wcomb(heap + 128 * 1024);
  printf("\n[4] atomics\n");              test_amo();
  printf("\n[5] latency / bandwidth (@ %u MHz)\n", (unsigned)(CPU_HZ / 1000000u));
  test_perf((volatile uint32_t *)(heap + 256 * 1024));
  printf("\n RESULT: %s (%d errors)\n", g_fail ? "FAIL" : "PASS", g_fail);
  halt(g_fail ? 1 : 0);
  return 0;
}
