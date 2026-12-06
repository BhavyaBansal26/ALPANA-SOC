// AXI4 slave memory model with fixed latency (models clock-converter + MIG + DDR2)
// Reads: one burst at a time (LAT to first beat). Writes: pipelined, B after WLAT; INCR/WRAP bursts; 32-bit data; memory window = 2^AW_WORDS words
module ddr_model #(parameter LAT = 40, parameter WLAT = 20, parameter AW_WORDS = 22) (
  input CLK, input RST_N,
  input AWVALID, input [31:0] AWADDR, input [7:0] AWLEN, input [2:0] AWSIZE, input [1:0] AWBURST, input [3:0] AWID, output reg AWREADY,
  input WVALID, input [31:0] WDATA, input [3:0] WSTRB, input WLAST, output reg WREADY,
  output reg BVALID, output [1:0] BRESP, output reg [3:0] BID, input BREADY,
  input ARVALID, input [2:0] ARPROT, input [31:0] ARADDR, input [7:0] ARLEN, input [2:0] ARSIZE, input [1:0] ARBURST, input [3:0] ARID, output reg ARREADY,
  output reg RVALID, output [1:0] RRESP, output reg [31:0] RDATA, output reg RLAST, output reg [3:0] RID, input RREADY
);
  reg [31:0] mem [0:(1<<AW_WORDS)-1];
  initial begin
    $readmemh("prog.hex", mem);
  end
  assign BRESP = 2'b00; assign RRESP = 2'b00;
  // ---------------- read path: one burst at a time, LAT cycles to first beat ----------
  localparam R_IDLE=0, R_WAIT=1, R_DATA=2;
  reg [1:0] rst_; reg [15:0] rcnt; reg [31:0] raddr; reg [7:0] rlen, rbeat; reg [1:0] rburst;
  reg [63:0] n_rd, n_rbeats, n_wr;
  function [31:0] nxt(input [31:0] a, input [1:0] b, input [7:0] l);
    reg [31:0] wrapmask;
    begin
      wrapmask = ({24'd0, l} + 1) * 4 - 1;
      if (b == 2'b10) nxt = (a & ~wrapmask) | ((a + 4) & wrapmask);
      else nxt = a + 4;
    end
  endfunction
  assign BRESP = 2'b00; assign RRESP = 2'b00;
  // run-time overrides: +lat=N +wlat=N
  integer lat_r = LAT, wlat_r = WLAT;
  initial begin
    if ($value$plusargs("lat=%d", lat_r)) $display("[ddr] read latency %0d", lat_r);
    if ($value$plusargs("wlat=%d", wlat_r)) $display("[ddr] write-response latency %0d", wlat_r);
  end
  always @(posedge CLK) begin
    if (!RST_N) begin
      rst_ <= R_IDLE; ARREADY <= 0; RVALID <= 0; RLAST <= 0; n_rd <= 0; n_rbeats <= 0;
    end else begin
      case (rst_)
        R_IDLE: if (ARVALID && !ARREADY) begin
            ARREADY <= 1; raddr <= {ARADDR[31:2],2'b0}; rlen <= ARLEN; rburst <= ARBURST; RID <= ARID;
            rbeat <= 0; rcnt <= lat_r[15:0]; rst_ <= R_WAIT; n_rd <= n_rd + 1;
          end
        R_WAIT: begin
          ARREADY <= 0;
          if (rcnt <= 1) begin RVALID <= 1; RDATA <= mem[raddr[AW_WORDS+1:2]]; RLAST <= (rlen == 0); rst_ <= R_DATA; end
          else rcnt <= rcnt - 1;
        end
        R_DATA: if (RREADY) begin
          n_rbeats <= n_rbeats + 1;
          if (RLAST) begin RVALID <= 0; RLAST <= 0; rst_ <= R_IDLE; end
          else begin
            raddr <= nxt(raddr, rburst, rlen); rbeat <= rbeat + 1;
            RDATA <= mem[nxt(raddr, rburst, rlen) >> 2 & ((1<<AW_WORDS)-1)]; RLAST <= (rbeat + 1 == rlen);
          end
        end
        default: rst_ <= R_IDLE;
      endcase
    end
  end
  // ---------------- write path: pipelined, B after WLAT cycles, up to 8 in flight -------
  reg        aw_have; reg [31:0] waddr; reg [7:0] wlen; reg [1:0] wburst; reg [3:0] wid;
  reg [31:0] bq_t [0:7]; reg [3:0] bq_id [0:7]; reg [3:0] bq_h, bq_t_; reg [31:0] now;
  wire bq_full = (bq_t_ - bq_h) == 4'd8;
  always @(posedge CLK) begin
    if (!RST_N) begin
      aw_have <= 0; AWREADY <= 0; WREADY <= 0; BVALID <= 0; bq_h <= 0; bq_t_ <= 0; now <= 0; n_wr <= 0;
    end else begin
      now <= now + 1;
      AWREADY <= 0;
      if (!aw_have && AWVALID && !AWREADY && !bq_full) begin
        AWREADY <= 1; aw_have <= 1; waddr <= {AWADDR[31:2],2'b0}; wlen <= AWLEN; wburst <= AWBURST; wid <= AWID;
        n_wr <= n_wr + 1;
      end
      WREADY <= aw_have && !(WVALID && WREADY && WLAST);
      if (aw_have && WVALID && WREADY) begin
        if (WSTRB[0]) mem[waddr[AW_WORDS+1:2]][7:0]   <= WDATA[7:0];
        if (WSTRB[1]) mem[waddr[AW_WORDS+1:2]][15:8]  <= WDATA[15:8];
        if (WSTRB[2]) mem[waddr[AW_WORDS+1:2]][23:16] <= WDATA[23:16];
        if (WSTRB[3]) mem[waddr[AW_WORDS+1:2]][31:24] <= WDATA[31:24];
        waddr <= nxt(waddr, wburst, wlen);
        if (WLAST) begin
          aw_have <= 0; WREADY <= 0;
          bq_t[bq_t_[2:0]] <= now + wlat_r; bq_id[bq_t_[2:0]] <= wid; bq_t_ <= bq_t_ + 1;
        end
      end
      if (BVALID && BREADY) begin BVALID <= 0; bq_h <= bq_h + 1; end
      else if (!BVALID && bq_h != bq_t_ && now >= bq_t[bq_h[2:0]]) begin BVALID <= 1; BID <= bq_id[bq_h[2:0]]; end
    end
  end
endmodule
