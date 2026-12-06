#include <stdio.h>
#include "../common/kernels.h"
int main(){ static ctrl_t c; ctrl_init(&c); for(int k=1;k<=20000;k++){ ctrl_step(&c); if(k%2000==0) printf("k=%5d roll=%7.4f pitch=%7.4f m0=%.3f m1=%.3f\n",k,c.x[0],c.x[1],c.motor[0],c.motor[1]); } }
