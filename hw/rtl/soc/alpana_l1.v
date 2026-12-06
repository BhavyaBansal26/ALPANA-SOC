// =============================================================================
// alpana_l1.v  -  ALPANA32 tightly-coupled L1 caches (BRAM)
//
//   I-cache : 16 KB, direct-mapped, 32 B lines (512 sets), sits on the stage-0
//             fetch port of the core. 1 fetch / cycle on hits.
//   D-cache :  8 KB, direct-mapped, 32 B lines (256 sets), write-through,
//             no-write-allocate, 8-entry posted write queue.
//
//   Data arrays : block RAM (inferred, simple-dual-port, D$ with byte writes)
//   Tag arrays  : distributed RAM (async read from registered addresses)
//   Valid bits  : flip-flops (single-cycle invalidate-all)
//
//   Cacheable : DDR2   0x8000_0000 - 0x87FF_FFFF  (8-beat WRAP burst refill)
//               BootRAM 0x0000_1000 - 0x0000_2FFF (8 single-beat refills)
//   Everything else (peripherals, debug) is uncached and strongly ordered.
//
//   Coherence : - core stores / AMOs snoop-invalidate the matching I$ line
//               - I$ / D$ refills wait until queued writes to that line drained
//               - both caches are invalidated while the hart is halted
//                 (debugger loads code/data through its own AXI master)
//
//   Replaces the fetch/memory AXI transactors of mkeclass_e32 (see
//   mkeclass_e32.v in this directory).  Core-side interface = the riscv
//   instance's inst_request/inst_response/memory_request/memory_response.
//
//   Copyright (c) 2026 Bhavya Bansal (ALPANA).  BSD-3-Clause.
// =============================================================================
`timescale 1ns/1ps
module alpana_l1 #(
  parameter WRAP = 1          // 1: critical-word-first WRAP bursts, 0: INCR
)(
  input              CLK,
  input              RST_N,
  // ---------------- core fetch port ----------------
  input      [33:0]  inst_req,        // {addr[31:0], epoch[1:0]}
  input              inst_req_rdy,
  output             inst_req_en,
  output     [34:0]  inst_resp,       // {inst[31:0], epoch[1:0], err}
  input              inst_resp_rdy,
  output             inst_resp_en,
  // ---------------- core data port -----------------
  input      [74:0]  mem_req,         // {addr,data,memaccess,size,epoch,atomic_op}
  input              mem_req_rdy,
  output             mem_req_en,
  output     [33:0]  mem_resp,        // {data, err, epoch}
  output             mem_resp_en,
  input              wepoch,          // current write-back epoch (after trap)
  input              priv1,           // current privilege bit 1 (fetch ARPROT)
  input              inv_all_in,      // hart halted: keep both caches invalid (fetch still runs)
  input              redir_v,         // registered stage-2 redirect (read hint)
  input      [31:0]  redir_pc,
  // ---------------- AXI4 master_i (read only) ------
  output             i_arvalid,
  input              i_arready,
  output     [31:0]  i_araddr,
  output     [7:0]   i_arlen,
  output     [2:0]   i_arsize,
  output     [1:0]   i_arburst,
  output     [2:0]   i_arprot,
  input              i_rvalid,
  output             i_rready,
  input      [31:0]  i_rdata,
  input      [1:0]   i_rresp,
  input              i_rlast,
  // ---------------- AXI4 master_d ------------------
  output             d_arvalid,
  input              d_arready,
  output     [31:0]  d_araddr,
  output     [7:0]   d_arlen,
  output     [2:0]   d_arsize,
  output     [1:0]   d_arburst,
  input              d_rvalid,
  output             d_rready,
  input      [31:0]  d_rdata,
  input      [1:0]   d_rresp,
  input              d_rlast,
  output             d_awvalid,
  input              d_awready,
  output     [31:0]  d_awaddr,
  output     [7:0]   d_awlen,
  output     [2:0]   d_awsize,
  output             d_wvalid,
  input              d_wready,
  output     [31:0]  d_wdata,
  output     [3:0]   d_wstrb,
  output             d_wlast,
  input              d_bvalid,
  output             d_bready,
  input      [1:0]   d_bresp
);

  // ---------------------------------------------------------------------------
  // debug halt: while the hart is halted both caches are held invalid and no
  // line can become valid (refills are killed), but fetches and loads are still
  // served (forwarded straight from memory).  The core needs fetches while it
  // is halted: the debugger's resume request is taken as an interrupt on a
  // fetched instruction, and the program buffer also executes through fetch.
  // ---------------------------------------------------------------------------
`ifdef L1_DEBUG
  // simulation knob: +invper=N holds inv_all for 2000 cycles every N cycles
  integer invper_n = 0;
  initial if (!$value$plusargs("invper=%d", invper_n)) invper_n = 0;
  reg [31:0] inv_cnt;
  always @(posedge CLK) inv_cnt <= (!RST_N || (invper_n != 0 && inv_cnt >= invper_n - 1)) ? 32'd0 : inv_cnt + 32'd1;
  wire inv_all = inv_all_in | (invper_n != 0 && inv_cnt < 32'd2000);
`else
  wire inv_all = inv_all_in;
`endif
  reg  inv_q;
  always @(posedge CLK) inv_q <= RST_N & inv_all;
  wire inv_edge = inv_all ^ inv_q;           // entering or leaving halt

  // ---------------------------------------------------------------------------
  // address classes
  // ---------------------------------------------------------------------------
  function is_ddr;  input [31:0] a; is_ddr  = (a[31:27] == 5'b10000); endfunction
  function is_boot; input [31:0] a;
    is_boot = (a[31:14] == 18'd0) && (a[13:12] == 2'b01 || a[13:12] == 2'b10);
  endfunction
  function cacheable; input [31:0] a; cacheable = is_ddr(a) | is_boot(a); endfunction

  // =========================================================================
  //              D-SIDE WRITE QUEUE  (4 line entries, write-combining)
  //  [bptr, sptr) : sent, waiting for B        [sptr, tail) : not sent yet
  //  DDR stores to the line of the youngest unsent entry are merged into it
  //  and leave as one INCR burst covering the written words.  Boot-RAM,
  //  peripheral and AMO writes are single-beat entries.  A new write is
  //  only issued when no B is outstanding (the SoC fabric allows one
  //  outstanding write per master anyway), which gives stores time to merge.
  // =========================================================================
  localparam WQN = 4;
  reg [29:0]  wq_waddr [0:WQN-1];          // word address (multi: line base)
  reg [1:0]   wq_off   [0:WQN-1];
  reg [1:0]   wq_size  [0:WQN-1];
  reg         wq_multi [0:WQN-1];
  reg [255:0] wq_d     [0:WQN-1];          // 8 words
  reg [31:0]  wq_s     [0:WQN-1];          // 8 x 4 byte strobes
  reg [2:0]   wq_bptr, wq_sptr, wq_tail;
  reg         wq_aw_done;
  reg [2:0]   wq_wbeat;
  reg         wq_berr;                     // BRESP of the most recent B
  wire [2:0]  wq_occ   = wq_tail - wq_bptr;
  wire        wq_full  = (wq_occ == WQN);
  wire        wq_empty = (wq_occ == 3'd0);  // everything acknowledged
  wire [1:0]  ws  = wq_sptr[1:0];
  wire [1:0]  wtl = wq_tail[1:0] - 2'd1;    // youngest entry
  wire        wq_issue = (wq_sptr != wq_tail) && (wq_bptr == wq_sptr);

  // line-hazard CAM: any queued / in-flight write to this 32 B line?
  function wq_hit_line;
    input [26:0] line;
    reg [2:0] k;
    reg [1:0] o;
    begin
      wq_hit_line = 1'b0;
      for (k = 3'd0; k < WQN; k = k + 3'd1) begin
        o = k[1:0] - wq_bptr[1:0];
        if (({1'b0, o} < wq_occ) && (wq_waddr[k[1:0]][29:3] == line))
          wq_hit_line = 1'b1;
      end
    end
  endfunction

  // span of written words of the entry being sent
  reg [2:0] sp_first, sp_last;
  integer   j;
  always @(*) begin
    sp_first = 3'd0; sp_last = 3'd0;
    for (j = 7; j >= 0; j = j - 1) if (wq_s[ws][4*j +: 4] != 4'd0) sp_first = j;
    for (j = 0; j < 8;  j = j + 1) if (wq_s[ws][4*j +: 4] != 4'd0) sp_last  = j;
  end
  wire [2:0] ws_len  = wq_multi[ws] ? (sp_last - sp_first) : 3'd0;
  wire [2:0] ws_word = wq_multi[ws] ? (sp_first + wq_wbeat) : wq_waddr[ws][2:0];

  assign d_awvalid = wq_issue & ~wq_aw_done;
  assign d_awaddr  = wq_multi[ws] ? {wq_waddr[ws][29:3], sp_first, 2'b00}
                                  : {wq_waddr[ws], wq_off[ws]};
  assign d_awlen   = {5'd0, ws_len};
  assign d_awsize  = wq_multi[ws] ? 3'd2 : {1'b0, wq_size[ws]};
  assign d_wvalid  = wq_issue;
  assign d_wdata   = wq_d[ws][32*ws_word +: 32];
  assign d_wstrb   = wq_s[ws][4*ws_word +: 4];
  assign d_wlast   = (wq_wbeat == ws_len);
  assign d_bready  = 1'b1;

  wire aw_fire  = d_awvalid & d_awready;
  wire w_fire   = d_wvalid  & d_wready;
  wire w_last_f = w_fire & d_wlast;
  reg  wq_wdone;                                  // all W beats of entry sent
  wire wq_sent  = (wq_aw_done | aw_fire) & (wq_wdone | w_last_f);

  // push interface (driven by the D FSM)
  reg        wq_push;
  reg        wq_push_multi;        // mergeable DDR store
  reg [29:0] wq_push_addr;
  reg [31:0] wq_push_data;
  reg [3:0]  wq_push_strb;
  reg [1:0]  wq_push_size;
  reg [1:0]  wq_push_off;

  wire wq_merge_ok = (wq_sptr != wq_tail) && wq_multi[wtl] &&
                     (wq_waddr[wtl][29:3] == wq_push_addr[29:3]) &&
                     !((wtl == ws) && wq_issue);
  wire wq_can_post = wq_merge_ok | ~wq_full;     // a DDR store can be accepted
  wire wq_do_merge = wq_push & wq_push_multi & wq_merge_ok;

  reg [255:0] nd; reg [31:0] ns_; reg [2:0] pw;
  always @(posedge CLK) begin
    if (!RST_N) begin
      wq_bptr <= 3'd0; wq_sptr <= 3'd0; wq_tail <= 3'd0;
      wq_aw_done <= 1'b0; wq_wbeat <= 3'd0; wq_wdone <= 1'b0; wq_berr <= 1'b0;
    end else begin
      pw = wq_push_addr[2:0];
      if (wq_do_merge) begin
        nd = wq_d[wtl]; ns_ = wq_s[wtl];
        if (wq_push_strb[0]) nd[32*pw +  0 +: 8] = wq_push_data[7:0];
        if (wq_push_strb[1]) nd[32*pw +  8 +: 8] = wq_push_data[15:8];
        if (wq_push_strb[2]) nd[32*pw + 16 +: 8] = wq_push_data[23:16];
        if (wq_push_strb[3]) nd[32*pw + 24 +: 8] = wq_push_data[31:24];
        ns_[4*pw +: 4] = ns_[4*pw +: 4] | wq_push_strb;
        wq_d[wtl] <= nd; wq_s[wtl] <= ns_;
      end else if (wq_push) begin
        nd = 256'd0; ns_ = 32'd0;
        nd[32*pw +: 32] = wq_push_data; ns_[4*pw +: 4] = wq_push_strb;
        wq_waddr[wq_tail[1:0]] <= wq_push_multi ? {wq_push_addr[29:3], 3'b000} : wq_push_addr;
        wq_off  [wq_tail[1:0]] <= wq_push_off;
        wq_size [wq_tail[1:0]] <= wq_push_size;
        wq_multi[wq_tail[1:0]] <= wq_push_multi;
        wq_d    [wq_tail[1:0]] <= nd;
        wq_s    [wq_tail[1:0]] <= ns_;
        wq_tail <= wq_tail + 3'd1;
      end
      if (wq_sent) begin
        wq_sptr <= wq_sptr + 3'd1;
        wq_aw_done <= 1'b0; wq_wbeat <= 3'd0; wq_wdone <= 1'b0;
      end else begin
        if (aw_fire)  wq_aw_done <= 1'b1;
        if (w_last_f) wq_wdone   <= 1'b1;
        else if (w_fire) wq_wbeat <= wq_wbeat + 3'd1;
      end
      if (d_bvalid && (wq_bptr != wq_sptr)) begin
        wq_bptr <= wq_bptr + 3'd1;
        wq_berr <= (d_bresp != 2'b00);
      end
    end
  end

  // =========================================================================
  //                                I-CACHE
  // word address w[29:0] = addr[31:2]:  w[2:0] word, w[11:3] set, w[29:12] tag
  // =========================================================================
  localparam I_IDLE = 2'd0, I_FILL = 2'd1, I_UNC = 2'd2;

  (* ram_style = "block" *)       reg [31:0] i_data [0:4095];
  (* ram_style = "distributed" *) reg [17:0] i_tag  [0:511];
  reg [511:0] i_valid;

  reg [1:0]  i_st;
  reg [29:0] i_rd_addr;          // address whose data sits in i_data_q
  reg        i_rd_ok;
  reg [31:0] i_data_q;

  reg        i_fwd_v;            // forwarded word (critical / uncached word)
  reg [29:0] i_fwd_addr;
  reg [31:0] i_fwd_data;
  reg        i_fwd_err;

  reg [29:0] i_m_addr;           // miss word address
  reg        i_m_single;         // refill with 8 single beats (boot RAM)
  reg [3:0]  i_ar_cnt;
  reg        i_arv;
  reg [2:0]  i_r_cnt;
  reg        i_line_err;
  reg        i_kill;             // line was snooped / invalidated during refill

  wire [29:0] ih_w     = inst_req[33:4];
  wire [1:0]  ih_epoch = inst_req[1:0];
  wire        ih_cache = cacheable({ih_w, 2'b00});

  wire        i_match  = i_rd_ok & (i_rd_addr == ih_w);
  wire        i_tagok  = i_valid[i_rd_addr[11:3]] & (i_tag[i_rd_addr[11:3]] == i_rd_addr[29:12]);
  wire        i_fwdok  = i_fwd_v & (i_fwd_addr == ih_w);
  wire        i_hit    = (i_st == I_IDLE) & i_match & ih_cache & i_tagok;
`ifdef L1_DEBUG
  // simulation knob: +igap=N forces >= N idle cycles between fetch responses
  integer igap_n = 0;
  initial if (!$value$plusargs("igap=%d", igap_n)) igap_n = 0;
  reg [7:0] i_gap; always @(posedge CLK) i_gap <= (!RST_N || i_fire) ? 8'd0 : (i_gap == 8'hff ? i_gap : i_gap + 8'd1);
  wire        i_fire   = inst_req_rdy & inst_resp_rdy & (i_fwdok | i_hit) & ({24'd0, i_gap} >= igap_n);
`else
  wire        i_fire   = inst_req_rdy & inst_resp_rdy & (i_fwdok | i_hit);
`endif

  assign inst_req_en  = i_fire;
  assign inst_resp_en = i_fire;
  assign inst_resp    = i_fwdok ? {i_fwd_data, ih_epoch, i_fwd_err}
                                : {i_data_q,   ih_epoch, 1'b0};

  // no refill for a head that is being redirected away this cycle
  wire i_miss_go = (i_st == I_IDLE) & inst_req_rdy & i_match & ~i_fwdok &
                   ~(ih_cache & i_tagok) & ~redir_v;

  // speculative next read: the following word when this one is taken
  // (a redirect hint reads the branch target one cycle before it reaches the head)
  wire [29:0] i_nxt = redir_v ? redir_pc[31:2] : i_fire ? ih_w + 30'd1 : ih_w;

  // D-side snoop (store/AMO to a cacheable address)
  reg        sn_v;
  reg [29:0] sn_addr;
  wire [8:0] sn_set  = sn_addr[11:3];
  wire       sn_ihit = sn_v & (i_tag[sn_set] == sn_addr[29:12]);

  wire [2:0] i_r_word = (WRAP | i_m_single) ? (i_m_addr[2:0] + i_r_cnt) : i_r_cnt;
  wire       i_r_fire = i_rvalid;          // i_rready is always 1
  wire       i_rerr   = (i_rresp != 2'b00);

  always @(posedge CLK) begin
    // ---- block RAM read port ----
    i_data_q <= i_data[i_nxt[11:0]];
    // ---- block RAM write port (refill) ----
    if (i_st == I_FILL && i_r_fire)
      i_data[{i_m_addr[11:3], i_r_word}] <= i_rdata;
    // ---- tag write ----
    if (i_st == I_FILL && i_r_fire && i_r_cnt == 3'd7)
      i_tag[i_m_addr[11:3]] <= i_m_addr[29:12];
  end

  always @(posedge CLK) begin
    if (!RST_N) begin
      i_st <= I_IDLE; i_rd_ok <= 1'b0; i_rd_addr <= 30'd0;
      i_fwd_v <= 1'b0; i_arv <= 1'b0; i_valid <= 512'd0; i_kill <= 1'b0;
      i_ar_cnt <= 4'd0; i_r_cnt <= 3'd0; i_line_err <= 1'b0;
      i_m_addr <= 30'd0; i_m_single <= 1'b0;
      i_fwd_addr <= 30'd0; i_fwd_data <= 32'd0; i_fwd_err <= 1'b0;
    end else begin
      i_rd_addr <= i_nxt;
      i_rd_ok   <= (i_st == I_IDLE) & ~i_miss_go &
                   ~(sn_v & (i_nxt[11:3] == sn_set));

      if (i_fire && i_fwdok) i_fwd_v <= 1'b0;
      if (sn_v && i_fwd_addr[29:3] == sn_addr[29:3]) i_fwd_v <= 1'b0;

      case (i_st)
        I_IDLE: if (i_miss_go) begin
          if (ih_cache) begin
            if (!wq_hit_line(ih_w[29:3])) begin
              i_st <= I_FILL; i_m_addr <= ih_w; i_m_single <= ~is_ddr({ih_w,2'b00});
              i_arv <= 1'b1; i_ar_cnt <= 4'd0; i_r_cnt <= 3'd0;
              i_line_err <= 1'b0; i_kill <= 1'b0; i_fwd_v <= 1'b0;
            end
          end else begin
            i_st <= I_UNC; i_m_addr <= ih_w; i_arv <= 1'b1; i_fwd_v <= 1'b0;
          end
        end
        I_FILL: begin
          if (i_arv && i_arready) begin
            if (!i_m_single || i_ar_cnt == 4'd7) i_arv <= 1'b0;
            i_ar_cnt <= i_ar_cnt + 4'd1;
          end
          if ((sn_v && sn_set == i_m_addr[11:3]) || inv_all) i_kill <= 1'b1;
          if (i_r_fire) begin
            i_r_cnt <= i_r_cnt + 3'd1;
            if (i_rerr) i_line_err <= 1'b1;
            if (i_r_word == i_m_addr[2:0]) begin
              i_fwd_v <= 1'b1; i_fwd_addr <= i_m_addr; i_fwd_err <= i_rerr;
              i_fwd_data <= i_rerr ? {i_m_addr, 2'b00} : i_rdata;
            end
            if (i_r_cnt == 3'd7) begin
              i_st <= I_IDLE;
              if (!(i_line_err | i_rerr | i_kill | inv_all |
                    (sn_v && sn_set == i_m_addr[11:3])))
                i_valid[i_m_addr[11:3]] <= 1'b1;
            end
          end
        end
        I_UNC: begin
          if (i_arv && i_arready) i_arv <= 1'b0;
          if (i_r_fire) begin
            i_st <= I_IDLE;
            i_fwd_v <= 1'b1; i_fwd_addr <= i_m_addr; i_fwd_err <= i_rerr;
            i_fwd_data <= i_rerr ? {i_m_addr, 2'b00} : i_rdata;
          end
        end
        default: i_st <= I_IDLE;
      endcase

      // snoop invalidate (after the state machine so it wins over nothing
      // else: a refill completing on the same set is killed above)
      if (sn_ihit) i_valid[sn_set] <= 1'b0;
      if (inv_all)  i_valid <= 512'd0;
      if (inv_edge) i_fwd_v <= 1'b0;        // forwarded word may predate a debugger write
    end
  end

  wire i_burst = ~i_m_single & (i_st == I_FILL);
  assign i_arvalid = i_arv;
  assign i_araddr  = (i_st == I_FILL && i_m_single) ? {i_m_addr[29:3], i_m_addr[2:0] + i_ar_cnt[2:0], 2'b00} :
                     (i_burst && !WRAP)             ? {i_m_addr[29:3], 5'b00000} :
                                                      {i_m_addr, 2'b00};
  assign i_arlen   = i_burst ? 8'd7 : 8'd0;
  assign i_arsize  = 3'd2;
  assign i_arburst = (i_burst && WRAP) ? 2'b10 : 2'b01;
  assign i_arprot  = {2'b00, priv1};
  assign i_rready  = 1'b1;

  // =========================================================================
  //                                D-CACHE
  // w[2:0] word, w[10:3] set (256), w[29:11] tag (19 bits)
  // =========================================================================
  localparam D_IDLE = 3'd0, D_LOOK = 3'd1, D_FILL = 3'd2, D_UNC = 3'd3,
             D_STW  = 3'd4, D_AMOR = 3'd5, D_AMOW = 3'd6;

  (* ram_style = "block" *)       reg [31:0] d_data [0:2047];
  (* ram_style = "distributed" *) reg [18:0] d_tag  [0:255];
  reg [255:0] d_valid;
  reg [31:0]  d_data_q;

  reg [2:0]  d_st;
  reg [29:0] r_w;          // request word address
  reg [1:0]  r_off;
  reg [31:0] r_data;
  reg [1:0]  r_acc;        // 0 Load 1 Store 2 Atomic
  reg [2:0]  r_size;
  reg        r_epoch;
  reg [4:0]  r_aop;
  reg        r_cache, r_ddr;

  reg        d_arv;
  reg [3:0]  d_ar_cnt;
  reg [2:0]  d_r_cnt;
  reg        d_line_err, d_kill;
  reg        d_resp_done;
  reg        d_amo_issued;
  reg [31:0] d_amo_old;

  wire [31:0] mh_addr  = mem_req[74:43];
  wire [31:0] mh_data  = mem_req[42:11];
  wire [1:0]  mh_acc   = mem_req[10:9];
  wire [2:0]  mh_size  = mem_req[8:6];
  wire        mh_epoch = mem_req[5];
  wire [4:0]  mh_aop   = mem_req[4:0];

  // ---- formatting helpers ----
  function [31:0] ld_fmt;
    input [31:0] w; input [1:0] off; input [2:0] sz;
    reg [31:0] s;
    begin
      s = w >> {off, 3'b000};
      case (sz[1:0])
        2'd0:    ld_fmt = sz[2] ? {24'd0, s[7:0]}  : {{24{s[7]}},  s[7:0]};
        2'd1:    ld_fmt = sz[2] ? {16'd0, s[15:0]} : {{16{s[15]}}, s[15:0]};
        default: ld_fmt = s;
      endcase
    end
  endfunction
  function [31:0] st_dup;
    input [31:0] d; input [2:0] sz;
    case (sz[1:0])
      2'd0:    st_dup = {4{d[7:0]}};
      2'd1:    st_dup = {2{d[15:0]}};
      default: st_dup = d;
    endcase
  endfunction
  function [3:0] st_strb;
    input [1:0] off; input [2:0] sz;
    case (sz[1:0])
      2'd0:    st_strb = 4'b0001 << off;
      2'd1:    st_strb = 4'b0011 << off;
      default: st_strb = 4'b1111;
    endcase
  endfunction
  function [31:0] amo_op;
    input [4:0] op; input [31:0] rs2; input [31:0] ld;
    begin
      case (op[3:0])
        4'b0011: amo_op = rs2;
        4'b0000: amo_op = ld + rs2;
        4'b0010: amo_op = ld ^ rs2;
        4'b0110: amo_op = ld & rs2;
        4'b0100: amo_op = ld | rs2;
        4'b1100: amo_op = (ld < rs2) ? ld : rs2;                       // minu
        4'b1110: amo_op = (ld > rs2) ? ld : rs2;                       // maxu
        4'b1000: amo_op = ($signed(ld) < $signed(rs2)) ? ld : rs2;     // min
        4'b1010: amo_op = ($signed(ld) > $signed(rs2)) ? ld : rs2;     // max
        default: amo_op = ld;
      endcase
    end
  endfunction

  wire [7:0]  r_set   = r_w[10:3];
  wire        d_tagok = d_valid[r_set] & (d_tag[r_set] == r_w[29:11]);
  wire [31:0] st_word = st_dup(r_data, r_size);
  wire [3:0]  st_be   = st_strb(r_off, r_size);

  wire        d_rerr   = (d_rresp != 2'b00);
  wire [2:0]  d_r_word = (WRAP | ~r_ddr) ? (r_w[2:0] + d_r_cnt) : d_r_cnt;

  // ---- response mux (combinational, at most one source per cycle) ----
  reg        rsp_v;
  reg [31:0] rsp_d;
  reg        rsp_e;
  assign mem_resp_en = rsp_v;
  reg        rsp_ep;
  assign mem_resp    = {rsp_d, rsp_e, rsp_ep};

`ifdef L1_DEBUG
  // simulation knob: +dgap=N holds each request N extra cycles in D_LOOK
  integer dgap_n = 0;
  initial if (!$value$plusargs("dgap=%d", dgap_n)) dgap_n = 0;
  reg [7:0] d_gap; always @(posedge CLK) d_gap <= (d_st != 3'd1) ? 8'd0 : (d_gap == 8'hff ? d_gap : d_gap + 8'd1);
  wire d_look_go = ({24'd0, d_gap} >= dgap_n);
`else
  wire d_look_go = 1'b1;
`endif
  wire d_take = (d_st == D_IDLE) & mem_req_rdy;
  assign mem_req_en = d_take;

  // ---- fast store path: a cacheable store is taken, queued and answered in
  //      the cycle it appears (tag check on the distributed tag RAM); a hit
  //      updates the data BRAM one cycle later.
  wire [7:0]  mh_set   = mh_addr[12:5];
  wire        mh_tagok = d_valid[mh_set] & (d_tag[mh_set] == mh_addr[31:13]);
  wire        mh_ddr   = is_ddr(mh_addr);
  wire        fs_ok    = d_take & (mh_epoch == wepoch) & (mh_acc == 2'd1) & cacheable(mh_addr) &
                         (mh_ddr ? wq_can_post : ~wq_full);
  reg         dwp_en;
  reg [10:0]  dwp_addr;
  reg [31:0]  dwp_data;
  reg [3:0]   dwp_be;
  always @(posedge CLK) begin
    dwp_en   <= RST_N & fs_ok & mh_tagok;
    dwp_addr <= mh_addr[12:2];
    dwp_data <= st_dup(mh_data, mh_size);
    dwp_be   <= st_strb(mh_addr[1:0], mh_size);
  end

  // BRAM write-port controls
  reg        dw_en;
  reg [10:0] dw_addr;
  reg [31:0] dw_data;
  reg [3:0]  dw_be;

  always @(*) begin
    rsp_v = 1'b0; rsp_d = 32'd0; rsp_e = 1'b0; rsp_ep = r_epoch;
    wq_push = 1'b0; wq_push_multi = 1'b0; wq_push_addr = r_w; wq_push_data = st_word;
    wq_push_strb = st_be; wq_push_size = r_size[1:0]; wq_push_off = r_off;
    dw_en = dwp_en; dw_addr = dwp_addr; dw_data = dwp_data; dw_be = dwp_be;
    sn_v = 1'b0; sn_addr = r_w;
    if (d_st == D_IDLE) begin
      wq_push_addr = mh_addr[31:2]; wq_push_data = st_dup(mh_data, mh_size);
      wq_push_strb = st_strb(mh_addr[1:0], mh_size); wq_push_size = mh_size[1:0];
      wq_push_off  = mh_addr[1:0]; sn_addr = mh_addr[31:2]; rsp_ep = mh_epoch;
    end
    case (d_st)
      D_IDLE: if (fs_ok) begin
        wq_push = 1'b1; wq_push_multi = mh_ddr; sn_v = 1'b1; rsp_v = 1'b1;
      end
      D_LOOK: if (d_look_go) begin
        if (r_acc == 2'd0) begin                                   // LOAD
          if (r_cache && d_tagok) begin
            rsp_v = 1'b1; rsp_d = ld_fmt(d_data_q, r_off, r_size);
          end
        end else if (r_acc == 2'd1) begin                          // STORE
          if (r_cache && (r_ddr ? wq_can_post : !wq_full)) begin
            wq_push = 1'b1; wq_push_multi = r_ddr; sn_v = 1'b1;
            dw_en = d_tagok; dw_addr = {r_set, r_w[2:0]}; dw_data = st_word; dw_be = st_be;
            rsp_v = 1'b1;                                          // posted
          end else if (!r_cache && wq_empty) begin
            wq_push = 1'b1;
          end
        end
      end
      D_FILL: if (d_rvalid) begin
        dw_en = 1'b1; dw_addr = {r_set, d_r_word}; dw_data = d_rdata; dw_be = 4'hF;
        if (!d_resp_done && d_r_word == r_w[2:0]) begin
          rsp_v = 1'b1; rsp_e = d_rerr;
          rsp_d = d_rerr ? {r_w, r_off} : ld_fmt(d_rdata, r_off, r_size);
        end
      end
      D_UNC: if (d_rvalid) begin
        rsp_v = 1'b1; rsp_e = d_rerr;
        rsp_d = d_rerr ? {r_w, r_off} : ld_fmt(d_rdata, r_off, r_size);
      end
      D_STW: if (wq_empty) begin
        rsp_v = 1'b1; rsp_e = wq_berr; rsp_d = wq_berr ? {r_w, r_off} : 32'd0;
      end
      D_AMOR: if (d_rvalid) begin
        if (d_rerr) begin
          rsp_v = 1'b1; rsp_e = 1'b1; rsp_d = {r_w, r_off};
        end else begin
          wq_push = 1'b1; wq_push_data = amo_op(r_aop, r_data, d_rdata);
          wq_push_strb = 4'hF; wq_push_size = 2'd2;
          sn_v = r_cache;
        end
      end
      D_AMOW: if (wq_empty) begin
        rsp_v = 1'b1; rsp_e = wq_berr; rsp_d = wq_berr ? {r_w, r_off} : d_amo_old;
      end
      default: ;
    endcase
  end

  // ---- D block RAM (byte-write simple dual port) ----
  wire [10:0] d_rd_idx = mh_addr[12:2];
  always @(posedge CLK) begin
    if (d_take) d_data_q <= d_data[d_rd_idx];
    if (dw_en) begin
      if (dw_be[0]) d_data[dw_addr][7:0]   <= dw_data[7:0];
      if (dw_be[1]) d_data[dw_addr][15:8]  <= dw_data[15:8];
      if (dw_be[2]) d_data[dw_addr][23:16] <= dw_data[23:16];
      if (dw_be[3]) d_data[dw_addr][31:24] <= dw_data[31:24];
    end
    if (d_st == D_FILL && d_rvalid && d_r_cnt == 3'd7)
      d_tag[r_set] <= r_w[29:11];
  end

  // ---- D state machine ----
  always @(posedge CLK) begin
    if (!RST_N) begin
      d_st <= D_IDLE; d_arv <= 1'b0; d_valid <= 256'd0;
      d_ar_cnt <= 4'd0; d_r_cnt <= 3'd0; d_line_err <= 1'b0; d_kill <= 1'b0;
      d_resp_done <= 1'b0; d_amo_issued <= 1'b0; d_amo_old <= 32'd0;
      r_w <= 30'd0; r_off <= 2'd0; r_data <= 32'd0; r_acc <= 2'd0; r_size <= 3'd0;
      r_epoch <= 1'b0; r_aop <= 5'd0; r_cache <= 1'b0; r_ddr <= 1'b0;
    end else begin
      case (d_st)
        D_IDLE: if (d_take && mh_epoch == wepoch && !fs_ok) begin
          r_w <= mh_addr[31:2]; r_off <= mh_addr[1:0]; r_data <= mh_data;
          r_acc <= mh_acc; r_size <= mh_size; r_epoch <= mh_epoch; r_aop <= mh_aop;
          r_cache <= cacheable(mh_addr); r_ddr <= is_ddr(mh_addr);
          d_st <= D_LOOK;
        end
        D_LOOK: if (d_look_go) begin
          if (r_acc == 2'd0) begin                                  // LOAD
            if (r_cache) begin
              if (d_tagok) d_st <= D_IDLE;
              else if (!wq_hit_line(r_w[29:3])) begin
                d_st <= D_FILL; d_arv <= 1'b1; d_ar_cnt <= 4'd0; d_r_cnt <= 3'd0;
                d_line_err <= 1'b0; d_kill <= 1'b0; d_resp_done <= 1'b0;
              end
            end else if (wq_empty) begin
              d_st <= D_UNC; d_arv <= 1'b1;
            end
          end else if (r_acc == 2'd1) begin                         // STORE
            if (r_cache && (r_ddr ? wq_can_post : !wq_full)) d_st <= D_IDLE;
            else if (!r_cache && wq_empty) d_st <= D_STW;
          end else begin                                            // ATOMIC
            if (wq_empty) begin
              d_st <= D_AMOR; d_arv <= 1'b1;
              if (r_cache) d_valid[r_set] <= 1'b0;
            end
          end
        end
        D_FILL: begin
          if (d_arv && d_arready) begin
            if (r_ddr || d_ar_cnt == 4'd7) d_arv <= 1'b0;
            d_ar_cnt <= d_ar_cnt + 4'd1;
          end
          if (inv_all) d_kill <= 1'b1;
          if (d_rvalid) begin
            d_r_cnt <= d_r_cnt + 3'd1;
            if (d_rerr) d_line_err <= 1'b1;
            if (d_r_word == r_w[2:0]) d_resp_done <= 1'b1;
            if (d_r_cnt == 3'd7) begin
              d_st <= D_IDLE;
              if (!(d_line_err | d_rerr | d_kill | inv_all)) d_valid[r_set] <= 1'b1;
            end
          end
        end
        D_UNC: begin
          if (d_arv && d_arready) d_arv <= 1'b0;
          if (d_rvalid) d_st <= D_IDLE;
        end
        D_STW:  if (wq_empty) d_st <= D_IDLE;
        D_AMOR: begin
          if (d_arv && d_arready) d_arv <= 1'b0;
          if (d_rvalid) begin
            d_amo_old <= d_rdata;
            d_st <= d_rerr ? D_IDLE : D_AMOW;
          end
        end
        D_AMOW: if (wq_empty) d_st <= D_IDLE;
        default: d_st <= D_IDLE;
      endcase
      if (inv_all) d_valid <= 256'd0;
    end
  end

  wire d_burst = (d_st == D_FILL) & r_ddr;
  assign d_arvalid = d_arv;
  assign d_araddr  = (d_st == D_FILL && !r_ddr) ? {r_w[29:3], r_w[2:0] + d_ar_cnt[2:0], 2'b00} :
                     (d_burst && !WRAP)          ? {r_w[29:3], 5'b00000} :
                     (d_st == D_FILL)            ? {r_w, 2'b00} :
                                                   {r_w, r_off};
  assign d_arlen   = d_burst ? 8'd7 : 8'd0;
  assign d_arsize  = (d_st == D_FILL) ? 3'd2 : {1'b0, r_size[1:0]};
  assign d_arburst = (d_burst && WRAP) ? 2'b10 : 2'b01;
  assign d_rready  = 1'b1;

`ifdef ALPANA_L1_STATS
  // simulation-only hit/miss counters
  reg [31:0] st_i_hit, st_i_miss, st_i_unc, st_d_ld_hit, st_d_ld_miss, st_d_unc, st_d_st;
  always @(posedge CLK) if (!RST_N) begin
      st_i_hit <= 0; st_i_miss <= 0; st_i_unc <= 0; st_d_ld_hit <= 0; st_d_ld_miss <= 0;
      st_d_unc <= 0; st_d_st <= 0;
    end else begin
      if (i_fire && !i_fwdok) st_i_hit <= st_i_hit + 1;
      if (i_st == I_IDLE && i_miss_go && ih_cache && !wq_hit_line(ih_w[29:3])) st_i_miss <= st_i_miss + 1;
      if (i_st == I_IDLE && i_miss_go && !ih_cache) st_i_unc <= st_i_unc + 1;
      if (d_st == D_LOOK && r_acc == 0 && r_cache && d_tagok) st_d_ld_hit <= st_d_ld_hit + 1;
      if (d_st == D_LOOK && r_acc == 0 && r_cache && !d_tagok && !wq_hit_line(r_w[29:3])) st_d_ld_miss <= st_d_ld_miss + 1;
      if (d_st == D_LOOK && r_acc == 0 && !r_cache && wq_empty) st_d_unc <= st_d_unc + 1;
      if (wq_push) st_d_st <= st_d_st + 1;
    end
  final $display("[L1] I$ hits %0d  misses %0d  uncached %0d | D$ load hits %0d  misses %0d  uncached %0d | writes %0d",
                 st_i_hit, st_i_miss, st_i_unc, st_d_ld_hit, st_d_ld_miss, st_d_unc, st_d_st);
`endif
endmodule
