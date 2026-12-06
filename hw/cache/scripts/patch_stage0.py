#!/usr/bin/env python3
"""Stage-0 flush fix for the 1-cycle I-cache (same change as stage0_flush_fix.patch on the BSV):
on ma_flush clear rg_action (pending CheckPrev) and the fetch-response FIFO.
usage: patch_stage0.py <in mkstage0_e32.v> <out mkstage0_e32.v>"""
import sys
s = open(sys.argv[1]).read()
a = """  assign rg_action_D_IN =
	     !rg_eEpoch_4_CONCAT_rg_wEpoch_5_6_EQ_ff_memory__ETC___d23 ||
	     !rg_action &&
	     rg_prev_BITS_1_TO_0_3_EQ_rg_eEpoch_4_CONCAT_rg_ETC___d17 ;
  assign rg_action_EN =
	     WILL_FIRE_RL_process_fetch &&"""
b = """  // [ALPANA L1 fix] a flush clears a pending CheckPrev (rg_action <= None),
  // otherwise a stale upper half-word can be glued to the first word of the
  // new path when no wrong-path response arrives after the flush.
  assign rg_action_D_IN = EN_ma_flush ||
	     !rg_eEpoch_4_CONCAT_rg_wEpoch_5_6_EQ_ff_memory__ETC___d23 ||
	     !rg_action &&
	     rg_prev_BITS_1_TO_0_3_EQ_rg_eEpoch_4_CONCAT_rg_ETC___d17 ;
  assign rg_action_EN = EN_ma_flush ||
	     WILL_FIRE_RL_process_fetch &&"""
assert s.count(a) == 1; s = s.replace(a, b)
a = "  assign ff_memory_response_CLR = 1'b0 ;"
b = "  // [ALPANA L1] a flush discards the (all stale) buffered fetch responses\n  assign ff_memory_response_CLR = EN_ma_flush ;"
assert s.count(a) == 1; s = s.replace(a, b)
open(sys.argv[2], 'w').write(s)
print('ok')
