#ifndef FMT_H
#define FMT_H
#include <stdint.h>
#include <stddef.h>
int  printf(const char *fmt, ...);
void pfix(uint64_t num, uint64_t den, int decimals);   /* prints num/den, rounded */
void pflt(float v, int decimals);
void *memcpy(void *d, const void *s, size_t n);
void *memset(void *d, int c, size_t n);
int   memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
#endif
