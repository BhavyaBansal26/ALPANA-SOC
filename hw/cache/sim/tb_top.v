`timescale 1ns/1ps
module tb_top #(parameter LAT = 40, parameter WLAT = 20) (input CLK, input RST_N, output reg [7:0] uart_char, output reg uart_valid);
  wire AWVALID, AWREADY, WVALID, WREADY, BVALID, BREADY, ARVALID, ARREADY, RVALID, RREADY, WLAST, RLAST;
  wire [31:0] AWADDR, WDATA, ARADDR, RDATA; wire [7:0] AWLEN, ARLEN; wire [2:0] AWSIZE, ARSIZE, AWPROT, ARPROT;
  wire [1:0] AWBURST, ARBURST, BRESP, RRESP; wire [3:0] AWID, WID, BID, ARID, RID, WSTRB;
  wire sout;
  mkSoc_e32 soc(.CLK_tck_clk(CLK), .RST_N_trst(RST_N), .CLK(CLK), .RST_N(RST_N),
    .spi0_io_miso_dat(1'b0), .uart0_io_SIN(1'b1), .uart0_io_SOUT(sout),
    .i2c0_out_scl_in_in(1'b1), .i2c0_out_sda_in_in(1'b1), .i2c1_out_scl_in_in(1'b1), .i2c1_out_sda_in_in(1'b1),
    .mem_master_AWVALID(AWVALID), .mem_master_AWADDR(AWADDR), .mem_master_AWPROT(AWPROT), .mem_master_AWLEN(AWLEN),
    .mem_master_AWSIZE(AWSIZE), .mem_master_AWBURST(AWBURST), .mem_master_AWID(AWID), .mem_master_AWREADY(AWREADY),
    .mem_master_WVALID(WVALID), .mem_master_WDATA(WDATA), .mem_master_WSTRB(WSTRB), .mem_master_WLAST(WLAST), .mem_master_WID(WID),
    .mem_master_WREADY(WREADY), .mem_master_BVALID(BVALID), .mem_master_BRESP(BRESP), .mem_master_BID(BID), .mem_master_BREADY(BREADY),
    .mem_master_ARVALID(ARVALID), .mem_master_ARADDR(ARADDR), .mem_master_ARPROT(ARPROT), .mem_master_ARLEN(ARLEN),
    .mem_master_ARSIZE(ARSIZE), .mem_master_ARBURST(ARBURST), .mem_master_ARID(ARID), .mem_master_ARREADY(ARREADY),
    .mem_master_RVALID(RVALID), .mem_master_RRESP(RRESP), .mem_master_RDATA(RDATA), .mem_master_RLAST(RLAST), .mem_master_RID(RID),
    .mem_master_RREADY(RREADY),
    .iocell_io_io7_cell_in_in(1'b0), .iocell_io_io8_cell_in_in(1'b0), .iocell_io_io9_cell_in_in(1'b0), .iocell_io_io10_cell_in_in(1'b0),
    .iocell_io_io12_cell_in_in(1'b0), .iocell_io_io13_cell_in_in(1'b0), .iocell_io_io16_cell_in_in(1'b0), .iocell_io_io17_cell_in_in(1'b0),
    .iocell_io_io18_cell_in_in(1'b0), .iocell_io_io19_cell_in_in(1'b0), .iocell_io_io20_cell_in_in(1'b0),
    .gpio_4_in(1'b0), .gpio_7_in(1'b0), .gpio_8_in(1'b0), .gpio_14_in(1'b0), .gpio_15_in(1'b0), .gpio_16_in(1'b0), .gpio_17_in(1'b0),
    .gpio_18_in(1'b0), .gpio_19_in(1'b0), .gpio_20_in(1'b0), .gpio_21_in(1'b0), .gpio_22_in(1'b0), .gpio_23_in(1'b0), .gpio_24_in(1'b0),
    .gpio_25_in(1'b0), .gpio_26_in(1'b0), .gpio_27_in(1'b0), .gpio_28_in(1'b0), .gpio_29_in(1'b0), .gpio_30_in(1'b0), .gpio_31_in(1'b0),
    .wire_tms_tms_in(1'b0), .wire_tdi_tdi_in(1'b0), .wire_capture_capture_in(1'b0), .wire_run_test_run_test_in(1'b0),
    .wire_sel_sel_in(1'b0), .wire_shift_shift_in(1'b0), .wire_update_update_in(1'b0), .ext_interrupts_i(2'b0));
  ddr_model #(.LAT(LAT), .WLAT(WLAT)) ddr(.CLK(CLK), .RST_N(RST_N),
    .AWVALID(AWVALID), .AWADDR(AWADDR), .AWLEN(AWLEN), .AWSIZE(AWSIZE), .AWBURST(AWBURST), .AWID(AWID), .AWREADY(AWREADY),
    .WVALID(WVALID), .WDATA(WDATA), .WSTRB(WSTRB), .WLAST(WLAST), .WREADY(WREADY),
    .BVALID(BVALID), .BRESP(BRESP), .BID(BID), .BREADY(BREADY),
    .ARVALID(ARVALID), .ARPROT(ARPROT), .ARADDR(ARADDR), .ARLEN(ARLEN), .ARSIZE(ARSIZE), .ARBURST(ARBURST), .ARID(ARID), .ARREADY(ARREADY),
    .RVALID(RVALID), .RRESP(RRESP), .RDATA(RDATA), .RLAST(RLAST), .RID(RID), .RREADY(RREADY));
  reg [31:0] tcyc = 0; always @(posedge CLK) tcyc <= tcyc + 1;
  // UART receiver: 16 cycles per bit (program built with BAUD_DIV=1)
  localparam BIT = 16;
  reg [15:0] c; reg [3:0] nb; reg busy; reg [7:0] sh;
  always @(posedge CLK) begin
    uart_valid <= 0;
    if (!RST_N) begin busy <= 0; end
    else if (!busy) begin
      if (!sout) begin busy <= 1; c <= BIT + BIT/2; nb <= 0; end
    end else begin
      if (c == 0) begin
        if (nb < 8) begin sh <= {sout, sh[7:1]}; nb <= nb + 1; c <= BIT - 1; end
        else begin busy <= 0; uart_char <= sh; uart_valid <= 1; end
      end else c <= c - 1;
    end
  end
`ifdef L1_CHECK
  // ---- cache checker: every DDR fetch / DDR load response vs. a shadow memory ----
  reg [31:0] shadow [0:(1<<22)-1];
  initial $readmemh("prog.hex", shadow);
  integer nerr = 0;
  reg [31:0] a, e, gw, m;
  integer ntr = 0, trmax = 0;
  initial if (!$value$plusargs("l1trace=%d", trmax)) trmax = 0;
  always @(posedge CLK) if (RST_N && ntr < trmax) begin
    if (soc.eclass.l1.i_fire) begin ntr = ntr + 1;
      $display("%0d F %h %h e%0d", tcyc, {soc.eclass.l1.ih_w,2'b00}, soc.eclass.l1.inst_resp[34:3], soc.eclass.l1.inst_resp[2:1]); end
    if (soc.eclass.l1.mem_req_en) begin ntr = ntr + 1;
      $display("%0d MREQ %h d=%h acc=%0d sz=%0d ep=%0d wep=%0d", tcyc, soc.eclass.l1.mh_addr, soc.eclass.l1.mh_data, soc.eclass.l1.mh_acc, soc.eclass.l1.mh_size, soc.eclass.l1.mh_epoch, soc.eclass.l1.wepoch); end
    if (soc.eclass.l1.rsp_v) begin ntr = ntr + 1;
      $display("%0d MRSP %h err=%0d", tcyc, soc.eclass.l1.rsp_d, soc.eclass.l1.rsp_e); end
    if (soc.eclass.riscv_mv_trap) $display("%0t TRAP", $time);
  end
  always @(posedge CLK) if (RST_N) begin
    if (soc.eclass.l1.i_fire) begin
      a = {soc.eclass.l1.ih_w, 2'b00};
      if (a[31:27] == 5'b10000 && soc.eclass.l1.inst_resp[34:3] !== shadow[a[23:2]] && nerr < 20) begin
        nerr = nerr + 1;
        $display("[ICHK] %0t addr %h got %h exp %h fwd=%b", $time, a, soc.eclass.l1.inst_resp[34:3], shadow[a[23:2]], soc.eclass.l1.i_fwdok);
      end
    end
    if (soc.eclass.l1.rsp_v && soc.eclass.l1.d_st != 3'd0 && soc.eclass.l1.r_acc == 2'd0 && soc.eclass.l1.r_ddr) begin
      a = {soc.eclass.l1.r_w, 2'b00};
      gw = shadow[a[23:2]];
      e = soc.eclass.l1.ld_fmt(gw, soc.eclass.l1.r_off, soc.eclass.l1.r_size);
      if (soc.eclass.l1.rsp_d !== e && nerr < 20) begin
        nerr = nerr + 1;
        $display("[DCHK] %0t load %h sz %0d got %h exp %h st=%0d", $time, {soc.eclass.l1.r_w, soc.eclass.l1.r_off}, soc.eclass.l1.r_size, soc.eclass.l1.rsp_d, e, soc.eclass.l1.d_st);
      end
    end
    if (soc.eclass.l1.wq_push && soc.eclass.l1.wq_push_addr[29:25] == 5'b10000) begin
      a = {soc.eclass.l1.wq_push_addr, 2'b00};
      m = shadow[a[23:2]];
      if (soc.eclass.l1.wq_push_strb[0]) m[7:0]   = soc.eclass.l1.wq_push_data[7:0];
      if (soc.eclass.l1.wq_push_strb[1]) m[15:8]  = soc.eclass.l1.wq_push_data[15:8];
      if (soc.eclass.l1.wq_push_strb[2]) m[23:16] = soc.eclass.l1.wq_push_data[23:16];
      if (soc.eclass.l1.wq_push_strb[3]) m[31:24] = soc.eclass.l1.wq_push_data[31:24];
      shadow[a[23:2]] = m;
    end
  end
`endif
`ifdef CTRACE
  integer nct = 0, ctmax = 0;
  initial if (!$value$plusargs("ctrace=%d", ctmax)) ctmax = 0;
  always @(posedge CLK) if (RST_N && nct < ctmax) begin
    if (soc.eclass.riscv.stage3_rx_stage3_common_deq_ena &&
        soc.eclass.riscv.stage3_rx_stage3_common_first_x[0] == soc.eclass.riscv.stage3.rg_epoch) begin
      nct = nct + 1;
      $display("%0d C %h", tcyc, soc.eclass.riscv.stage3_rx_stage3_common_first_x[38:7]);
    end
    if (soc.eclass.riscv.fifof_ENQ)
      $display("%0d D pc=%h ins=%h ep=%0d err=%0d c=%0d", tcyc, soc.eclass.riscv.fifof_D_IN[35:4], soc.eclass.riscv.fifof_D_IN[67:36], soc.eclass.riscv.fifof_D_IN[3:2], soc.eclass.riscv.fifof_D_IN[1], soc.eclass.riscv.fifof_D_IN[0]);
    if (soc.eclass.riscv.stage0_EN_ma_flush)
      $display("%0d FLUSH %h e=%0d w=%0d", tcyc, soc.eclass.riscv.stage0_ma_flush_newpc, soc.eclass.riscv.stage0_EN_ma_update_eEpoch, soc.eclass.riscv.stage0_EN_ma_update_wEpoch);
    if (soc.eclass.riscv.stage3.wr_commit_whas && soc.eclass.riscv.stage3.wr_commit_wget[38])
      $display("W %h", soc.eclass.riscv.stage3.wr_commit_wget[37:0]);
  end
`endif
endmodule
