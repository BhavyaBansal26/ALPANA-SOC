#include "lib.h"
int cm_main(void);
int main(void) { plat_init(); cm_main(); plat_exit(0); return 0; }
