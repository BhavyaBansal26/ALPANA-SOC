/* fmt.c - tiny printf + libc pieces shared by every platform */
#include "fmt.h"
#include "plat.h"
#include <stdarg.h>

static void putc_(int c) { if (c == '\n') plat_putc('\r'); plat_putc(c); }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void put_u64(uint64_t v, int base, int width, char pad) {
  char buf[24]; int n = 0;
  do { int d = (int)(v % (unsigned)base); buf[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10); v /= (unsigned)base; } while (v);
  while (n < width) buf[n++] = pad;
  while (n) putc_(buf[--n]);
}
int printf(const char *fmt, ...) {
  va_list ap; va_start(ap, fmt);
  for (; *fmt; fmt++) {
    if (*fmt != '%') { putc_(*fmt); continue; }
    fmt++;
    char pad = ' '; int width = 0, lng = 0, left = 0;
    if (*fmt == '-') { left = 1; fmt++; }
    if (*fmt == '0') { pad = '0'; fmt++; }
    while (*fmt >= '0' && *fmt <= '9') width = width * 10 + (*fmt++ - '0');
    while (*fmt == 'l') { lng++; fmt++; }
    switch (*fmt) {
      case 'd': { int64_t v = lng >= 2 ? va_arg(ap, int64_t) : lng ? (int64_t)va_arg(ap, long) : va_arg(ap, int);
                  if (v < 0) { putc_('-'); v = -v; if (width) width--; } put_u64((uint64_t)v, 10, width, pad); break; }
      case 'u': put_u64(lng >= 2 ? va_arg(ap, uint64_t) : lng ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 10, width, pad); break;
      case 'x': put_u64(lng >= 2 ? va_arg(ap, uint64_t) : lng ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 16, width, pad); break;
      case 'c': putc_(va_arg(ap, int)); break;
      case 's': { const char *s = va_arg(ap, const char *); int n = (int)strlen(s);
                  if (!left) while (n++ < width) putc_(' ');
                  puts_(s);
                  if (left) while (n++ < width) putc_(' ');
                  break; }
      case '%': putc_('%'); break;
      default: putc_('?');
    }
  }
  va_end(ap);
  return 0;
}
void pfix(uint64_t num, uint64_t den, int decimals) {
  uint64_t scale = 1; for (int i = 0; i < decimals; i++) scale *= 10;
  if (den == 0) { puts_("n/a"); return; }
  uint64_t v = (num * scale + den / 2) / den;
  put_u64(v / scale, 10, 0, ' ');
  if (decimals) { putc_('.'); put_u64(v % scale, 10, decimals, '0'); }
}
void pflt(float v, int decimals) {
  if (v < 0.0f) { putc_('-'); v = -v; }
  uint32_t scale = 1; for (int i = 0; i < decimals; i++) scale *= 10;
  uint32_t x = (uint32_t)(v * (float)scale + 0.5f);
  put_u64(x / scale, 10, 0, ' ');
  if (decimals) { putc_('.'); put_u64(x % scale, 10, decimals, '0'); }
}
void *memcpy(void *d, const void *s, size_t n) { uint8_t *dp = d; const uint8_t *sp = s; while (n--) *dp++ = *sp++; return d; }
void *memset(void *d, int c, size_t n) { uint8_t *p = d; while (n--) *p++ = (uint8_t)c; return d; }
int memcmp(const void *a, const void *b, size_t n) { const uint8_t *x = a, *y = b; for (; n; n--, x++, y++) if (*x != *y) return *x - *y; return 0; }
size_t strlen(const char *s) { size_t n = 0; while (s[n]) n++; return n; }
