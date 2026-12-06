#include <stdio.h>
#include <math.h>
#include <stdint.h>
float k_sqrtf(float);
int main(void){ uint32_t bad=0,n=0; for(uint64_t u=0;u<0x7f800000u;u+=97){ union{uint32_t u;float f;}a,b,c; a.u=(uint32_t)u; b.f=k_sqrtf(a.f); c.f=sqrtf(a.f); n++; if(b.u!=c.u){ if(bad<5)printf("%08x: %08x vs %08x\n",a.u,b.u,c.u); bad++;} } printf("tested %u, mismatches %u\n",n,bad); return bad!=0; }
