#!/usr/bin/env python3
"""Export the registered stage-2 redirect (rg_redir_valid / rg_redir_pc) of mkriscv_e32
so the I-cache can start reading the branch target one cycle earlier.
usage: patch_riscv.py <in mkriscv_e32.v> <out mkriscv_e32.v>"""
import sys
s = open(sys.argv[1]).read()
a = "\t       mv_trap,\n\t       RDY_mv_trap);"
assert a in s
s = s.replace(a, "\t       mv_trap,\n\t       RDY_mv_trap,\n\t       mv_redir_valid,\n\t       mv_redir_pc);", 1)
a = "  output mv_trap;\n  output RDY_mv_trap;\n"
assert a in s
s = s.replace(a, a + "\n  // [ALPANA L1] registered stage-2 redirect, used as an I-cache read hint\n"
                     "  output mv_redir_valid;\n  output [31 : 0] mv_redir_pc;\n", 1)
i = s.rindex('endmodule')
s = s[:i] + "  // [ALPANA L1]\n  assign mv_redir_valid = rg_redir_valid ;\n  assign mv_redir_pc = rg_redir_pc ;\n" + s[i:]
open(sys.argv[2], 'w').write(s)
print('ok')
