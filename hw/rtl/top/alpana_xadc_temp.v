// =============================================================================
// alpana_xadc_temp.v  -  die-temperature feed for the DDR2 MIG
//
// The MIG IP is generated with "XADC Instantiation = Disabled", so its
// temperature monitor (temp_mon_enabled.u_tempmon) expects the XADC
// temperature code on device_temp_i[11:0].  Left unconnected, the MIG's
// temperature compensation works on garbage (and Vivado reports undriven
// flops, REQP-1571 / Opt 31-430 / Synth 8-4442).  This block instantiates the
// XADC with the same configuration the MIG uses internally and reads the
// temperature status register (DRP address 0x00) every 1024 clocks.
//
//   T[degC] = device_temp * 503.975 / 4096 - 273.15
//
// Copyright (c) 2026 Bhavya Bansal (ALPANA).  BSD-3-Clause.
// =============================================================================
`timescale 1ns/1ps
module alpana_xadc_temp (
  input             clk,          // DRP clock (core clock, 80 MHz; ADCCLK = clk/8)
  input             rst,          // active-high reset
  output reg [11:0] device_temp   // to mig_7series_0.device_temp_i
);
  wire [15:0] xadc_do;
  wire        xadc_drdy;
  reg         xadc_den;
  reg  [9:0]  cnt;

  XADC #(
    .INIT_40(16'h1000),   // config 0: average 16 samples
    .INIT_41(16'h2fff),   // config 1: continuous sequence, alarms off
    .INIT_42(16'h0800),   // config 2: ADCCLK = DCLK / 8
    .INIT_48(16'h0101),   // sequencer: temperature + calibration
    .INIT_49(16'h0000),
    .INIT_4A(16'h0100),   // averaging on temperature
    .INIT_4B(16'h0000),
    .INIT_4C(16'h0000),
    .INIT_4D(16'h0000),
    .INIT_4E(16'h0000),
    .INIT_4F(16'h0000),
    .INIT_50(16'hb5ed),   // alarm limits (unused, MIG defaults)
    .INIT_51(16'h57e4),
    .INIT_52(16'ha147),
    .INIT_53(16'hca33),
    .INIT_54(16'ha93a),
    .INIT_55(16'h52c6),
    .INIT_56(16'h9555),
    .INIT_57(16'hae4e),
    .INIT_58(16'h5999),
    .INIT_5C(16'h5111),
    .SIM_DEVICE("7SERIES")
  ) u_xadc (
    .ALM(), .BUSY(), .CHANNEL(), .EOC(), .EOS(), .JTAGBUSY(), .JTAGLOCKED(),
    .JTAGMODIFIED(), .MUXADDR(), .OT(),
    .DO(xadc_do), .DRDY(xadc_drdy),
    .CONVST(1'b0), .CONVSTCLK(1'b0),
    .DADDR(7'h00), .DCLK(clk), .DEN(xadc_den), .DI(16'h0000), .DWE(1'b0),
    .RESET(rst),
    .VAUXN(16'h0000), .VAUXP(16'h0000), .VN(1'b0), .VP(1'b0)
  );

  always @(posedge clk) begin
    if (rst) begin
      cnt         <= 10'd0;
      xadc_den    <= 1'b0;
      device_temp <= 12'h977;            // ~25 degC until the first reading
    end else begin
      cnt      <= cnt + 10'd1;
      xadc_den <= (cnt == 10'd1023);     // one DRP read of the temperature register per 1024 clocks
      if (xadc_drdy) device_temp <= xadc_do[15:4];
    end
  end
endmodule
