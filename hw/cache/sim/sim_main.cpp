#include "Vtb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <string>
int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vtb_top* t = new Vtb_top;
  unsigned long long maxc = argc > 1 ? strtoull(argv[1], 0, 10) : 2000000000ULL;
  std::string line, all;
  t->RST_N = 0; t->CLK = 0;
  unsigned long long cyc = 0; int done_after = -1;
  for (; cyc < maxc; cyc++) {
    if (cyc == 20) t->RST_N = 1;
    t->CLK = 1; t->eval(); t->CLK = 0; t->eval();
    if (t->uart_valid) {
      char ch = (char)t->uart_char; putchar(ch); fflush(stdout);
      line += ch; if (ch == '\n') { if (line.find("RESULT:") != std::string::npos) done_after = 2000; line.clear(); }
    }
    if (done_after > 0 && --done_after == 0) break;
  }
  printf("\n[tb] stopped after %llu cycles\n", cyc);
  t->final(); delete t; return 0;
}
