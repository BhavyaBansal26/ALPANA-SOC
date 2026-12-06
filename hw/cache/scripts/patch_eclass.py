#!/usr/bin/env python3
"""Splice alpana_l1 (I$ 16 KB + D$ 8 KB) into the generated mkeclass_e32.v.
usage: patch_eclass.py <in mkeclass_e32.v> <out mkeclass_e32.v>"""
import re, sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()

# 1. reroute the core's fetch / memory handshakes to the cache
conn = {
 '.inst_response_put(riscv_inst_response_put)':     '.inst_response_put(l1_inst_resp)',
 '.memory_response_put(riscv_memory_response_put)': '.memory_response_put(l1_mem_resp)',
 '.EN_inst_request_get(riscv_EN_inst_request_get)': '.EN_inst_request_get(l1_inst_req_en)',
 '.EN_inst_response_put(riscv_EN_inst_response_put)': '.EN_inst_response_put(l1_inst_resp_en)',
 '.EN_memory_request_get(riscv_EN_memory_request_get)': '.EN_memory_request_get(l1_mem_req_en)',
 '.EN_memory_response_put(riscv_EN_memory_response_put)': '.EN_memory_response_put(l1_mem_resp_en)',
}
conn['.mv_trap(riscv_mv_trap),'] = '.mv_trap(riscv_mv_trap),\n\t\t.mv_redir_valid(riscv_mv_redir_valid),\n\t\t.mv_redir_pc(riscv_mv_redir_pc),'
for a, b in conn.items():
    assert s.count(a) == 1, a
    s = s.replace(a, b)

# 2. drop the old transactor drive of the master_i / master_d outputs
n = 0
def kill(m):
    global n; n += 1
    return '  // [ALPANA L1] ' + m.group(0).strip()
s = re.sub(r'^  assign master_[id]_[A-Z]+ = [^;]*;', kill, s, flags=re.M)
assert n == 42, n

# 3. instantiate the cache
inst = r'''
  // ===========================================================================
  // [ALPANA L1] 16 KB I-cache + 8 KB D-cache (alpana_l1.v)
  // ===========================================================================
  wire [34:0] l1_inst_resp;
  wire [33:0] l1_mem_resp;
  wire l1_inst_req_en, l1_inst_resp_en, l1_mem_req_en, l1_mem_resp_en;

  alpana_l1 #(.WRAP(1)) l1 (
    .CLK(CLK), .RST_N(RST_N),
    .inst_req(riscv_inst_request_get), .inst_req_rdy(riscv_RDY_inst_request_get),
    .inst_req_en(l1_inst_req_en),
    .inst_resp(l1_inst_resp), .inst_resp_rdy(riscv_RDY_inst_response_put),
    .inst_resp_en(l1_inst_resp_en),
    .mem_req(riscv_memory_request_get), .mem_req_rdy(riscv_RDY_memory_request_get),
    .mem_req_en(l1_mem_req_en),
    .mem_resp(l1_mem_resp), .mem_resp_en(l1_mem_resp_en),
    .wepoch(rg_wEpoch_port1__read), .priv1(riscv_mv_curr_priv[1]),
    .inv_all_in(riscv_mv_core_is_halted),
    .redir_v(riscv_mv_redir_valid), .redir_pc(riscv_mv_redir_pc),
    .i_arvalid(master_i_ARVALID), .i_arready(master_i_ARREADY), .i_araddr(master_i_ARADDR),
    .i_arlen(master_i_ARLEN), .i_arsize(master_i_ARSIZE), .i_arburst(master_i_ARBURST),
    .i_arprot(master_i_ARPROT), .i_rvalid(master_i_RVALID), .i_rready(master_i_RREADY),
    .i_rdata(master_i_RDATA), .i_rresp(master_i_RRESP), .i_rlast(master_i_RLAST),
    .d_arvalid(master_d_ARVALID), .d_arready(master_d_ARREADY), .d_araddr(master_d_ARADDR),
    .d_arlen(master_d_ARLEN), .d_arsize(master_d_ARSIZE), .d_arburst(master_d_ARBURST),
    .d_rvalid(master_d_RVALID), .d_rready(master_d_RREADY), .d_rdata(master_d_RDATA),
    .d_rresp(master_d_RRESP), .d_rlast(master_d_RLAST),
    .d_awvalid(master_d_AWVALID), .d_awready(master_d_AWREADY), .d_awaddr(master_d_AWADDR),
    .d_awlen(master_d_AWLEN), .d_awsize(master_d_AWSIZE), .d_wvalid(master_d_WVALID), .d_wready(master_d_WREADY),
    .d_wdata(master_d_WDATA), .d_wstrb(master_d_WSTRB), .d_wlast(master_d_WLAST), .d_bvalid(master_d_BVALID),
    .d_bready(master_d_BREADY), .d_bresp(master_d_BRESP));

  assign master_d_ARPROT  = 3'b001;
  assign master_d_ARID    = 4'd0;
  assign master_d_AWPROT  = 3'b001;
  assign master_d_AWBURST = 2'b01;
  assign master_d_AWID    = 4'd0;
  assign master_d_WID     = 4'd0;
  assign master_i_ARID    = 4'd0;
  assign master_i_AWVALID = 1'b0;
  assign master_i_AWADDR  = 32'd0;
  assign master_i_AWPROT  = 3'd0;
  assign master_i_AWLEN   = 8'd0;
  assign master_i_AWSIZE  = 3'd2;
  assign master_i_AWBURST = 2'b01;
  assign master_i_AWID    = 4'd0;
  assign master_i_WVALID  = 1'b0;
  assign master_i_WDATA   = 32'd0;
  assign master_i_WSTRB   = 4'd0;
  assign master_i_WLAST   = 1'b1;
  assign master_i_WID     = 4'd0;
  assign master_i_BREADY  = 1'b1;
'''
s = s.replace('  mkriscv_e32 riscv(', '  // [ALPANA L1] redirect hint from the core\n  wire riscv_mv_redir_valid;\n  wire [31:0] riscv_mv_redir_pc;\n  mkriscv_e32 riscv(', 1)
i = s.rindex('endmodule')
s = s[:i] + inst + s[i:]
s = s.replace('module mkeclass_e32(', '// Patched by patch_eclass.py: fetch/memory transactors replaced by alpana_l1\nmodule mkeclass_e32(', 1)
open(dst, 'w').write(s)
print('ok', n, 'assigns replaced')
