`timescale 1ns/1ps
module tb_axis_pat;
  import axis_pat_pkg::*;

  localparam int TIMEOUT_CYC = 3_000_000;

  // ---------------- clock / reset ----------------
  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  // ---------------- control ----------------
  logic        start          = 1'b0;
  logic [31:0] num_pkts       = '0;
  logic [31:0] seed           = 32'h2A5F_1357;
  logic [3:0]  tail_bytes     = '0;
  logic        gap_beat_en    = 1'b0;
  logic        gap_pkt_en     = 1'b0;
  logic [7:0]  gap_pkt_mask   = '0;
  logic [15:0] err_interval   = '0;
  logic [1:0]  err_mode       = ERR_DATA;
  logic        err_once       = 1'b0;
  logic        rand_rdy_en    = 1'b0;
  logic [7:0]  rdy_thresh     = 8'h80;

  // ---------------- DUT connections ----------------
  logic        gen_busy, gen_done;
  logic [31:0] inj_total;
  data_t       m_tdata;
  keep_t       m_tkeep;
  logic        m_tlast;
  user_t       m_tuser;
  logic        m_tvalid, m_tready;

  logic        chk_done, first_valid, err_evt;
  logic [31:0] pkt_cnt, beat_cnt, err_cnt, first_pkt, rx_csum_fail_cnt;
  logic [BEAT_W-1:0] first_beat, exp_beat_now;
  logic [NUM_ERR_BITS-1:0] err_sticky, first_bits, err_bits_now;
  data_t       first_exp, first_act, err_exp_now, err_act_now;

  axis_pattern_gen u_gen (
    .clk(clk), .rst_n(rst_n),
    .start(start), .num_pkts(num_pkts), .seed(seed),
    .tail_bytes(tail_bytes),
    .gap_beat_en(gap_beat_en), .gap_pkt_en(gap_pkt_en), .gap_pkt_mask(gap_pkt_mask),
    .err_interval(err_interval), .err_mode(err_mode), .err_once(err_once),
    .busy(gen_busy), .gen_done(gen_done), .inj_total(inj_total),
    .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tlast(m_tlast),
    .m_tuser(m_tuser), .m_tvalid(m_tvalid), .m_tready(m_tready)
  );

  axis_pattern_chk u_chk (
    .clk(clk), .rst_n(rst_n),
    .start(start), .num_pkts(num_pkts), .seed(seed),
    .tail_bytes(tail_bytes), .rand_rdy_en(rand_rdy_en), .rdy_thresh(rdy_thresh),
    .s_tdata(m_tdata), .s_tkeep(m_tkeep), .s_tlast(m_tlast),
    .s_tuser(m_tuser), .s_tvalid(m_tvalid), .s_tready(m_tready),
    .chk_done(chk_done), .pkt_cnt(pkt_cnt), .beat_cnt(beat_cnt),
    .err_cnt(err_cnt), .err_sticky(err_sticky),
    .rx_csum_fail_cnt(rx_csum_fail_cnt),
    .first_valid(first_valid), .first_pkt(first_pkt), .first_beat(first_beat),
    .first_exp(first_exp), .first_act(first_act), .first_bits(first_bits),
    .err_evt(err_evt), .err_bits_now(err_bits_now),
    .err_exp_now(err_exp_now), .err_act_now(err_act_now),
    .exp_beat_now(exp_beat_now)
  );

  // ---------------- error reporting ----------------
  function automatic string bits2str (input logic [NUM_ERR_BITS-1:0] b);
    string s;
    s = "";
    if (b[E_DATA])       s = {s, "DATA "};
    if (b[E_KEEP])       s = {s, "KEEP "};
    if (b[E_USER])       s = {s, "USER "};
    if (b[E_LAST_MISS])  s = {s, "LAST_MISSING "};
    if (b[E_LAST_EARLY]) s = {s, "LAST_EARLY "};
    if (b[E_PROTO])      s = {s, "AXIS_PROTO "};
    if (b[E_HDR])        s = {s, "HDR "};
    if (b[E_CSUM])       s = {s, "CSUM "};
    return s;
  endfunction

  int err_print_cnt = 0;
  int pass_cnt      = 0;
  int fail_cnt      = 0;

  // inter-packet idle-gap monitor
  int  gcur, gmax, gn;
  bit  in_gap;

  always @(posedge clk) begin
    if (err_evt && err_print_cnt < 20) begin
      err_print_cnt++;
      $display("  [%0t] ERR pkt=%0d beat=%0d exp=%h act=%h bits={%s}",
               $time, pkt_cnt, exp_beat_now, err_exp_now, err_act_now,
               bits2str(err_bits_now));
    end
  end

  always @(posedge clk) begin
    if (rst_n) begin
      if (m_tvalid && m_tready && m_tlast) begin
        in_gap = 1'b1;
        gcur   = 0;
      end else if (in_gap && m_tvalid) begin
        in_gap = 1'b0;
        gn++;
        if (gcur > gmax) gmax = gcur;
      end else if (in_gap && !m_tvalid) begin
        gcur++;
      end
    end
  end

  // ---------------- test task ----------------
  task automatic run_case (
      input string        name,
      input int           npk,
      input bit           gb,        // beat gap
      input bit           gp,        // packet gap
      input logic [7:0]   pm,        // packet gap mask
      input bit           rdy,       // random TREADY
      input int           intv,      // error interval
      input logic [1:0]   mode,
      input bit           once,
      input logic [3:0]   tail
  );
    int  cyc;
    bit  ok, injected;
    begin
      $display("\n=== %s ===", name);
      err_print_cnt = 0;
      gcur = 0; gmax = 0; gn = 0; in_gap = 1'b0;

      @(negedge clk);
      num_pkts      = npk;
      tail_bytes    = tail;
      gap_beat_en   = gb;
      gap_pkt_en    = gp;
      gap_pkt_mask  = pm;
      rand_rdy_en   = rdy;
      err_interval  = intv[15:0];
      err_mode      = mode;
      start         = 1'b1;
      @(negedge clk);
      start         = 1'b0;
      if (once) begin
        err_once = 1'b1;
        @(negedge clk);
        err_once = 1'b0;
      end

      cyc = 0;
      while (!(gen_done && chk_done) && cyc < TIMEOUT_CYC) begin
        @(posedge clk);
        cyc++;
      end
      repeat (20) @(posedge clk);   // drain

      injected = (intv != 0) || once;

      ok = (cyc < TIMEOUT_CYC) &&
           (pkt_cnt  == npk) &&
           (beat_cnt == npk * PKT_LEN) &&
           (err_cnt  == inj_total);

      if (!injected) begin
        ok = ok && (err_cnt == 0) && (rx_csum_fail_cnt == 0);
      end else begin
        ok = ok && (inj_total > 0);
        // DATA injection must be caught by the end-to-end checksum
        if (mode == ERR_DATA) ok = ok && (rx_csum_fail_cnt > 0);
        else                  ok = ok && (rx_csum_fail_cnt == 0);
      end

      // Inter-packet gap check (only when no other gap source and no TLAST corruption)
      if (gp && !gb && pm != 0 && !(injected && mode == ERR_LAST))
        ok = ok && (gmax <= pm) && (gn == npk - 1);

      $display("  pkts=%0d beats=%0d injected=%0d err_cnt=%0d rx_csum_fail=%0d sticky=%b",
               pkt_cnt, beat_cnt, inj_total, err_cnt, rx_csum_fail_cnt, err_sticky);
      $display("  pkt_gap: n=%0d max=%0d (mask=0x%0h)", gn, gmax, pm);
      $display("  first_err: valid=%0d pkt=%0d beat=%0d bits={%s}",
               first_valid, first_pkt, first_beat, bits2str(first_bits));

      if (ok) begin
        pass_cnt++;
        $display("  -> PASS");
      end else begin
        fail_cnt++;
        $display("  -> FAIL (timeout=%0d)", cyc >= TIMEOUT_CYC);
      end
    end
  endtask

  // ---------------- main sequence ----------------
  initial begin
`ifdef FSDB
    $fsdbDumpfile("tb_axis_pat.fsdb");
    $fsdbDumpvars(0, tb_axis_pat);
`endif
    rst_n = 1'b0;
    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    //     name                                        npk gb gp pm     rdy intv mode     once tail
    run_case("T1 INCR+PRBS hybrid, no gaps, TREADY=1",    4, 0, 0, 8'h00, 0, 0,   ERR_DATA, 0, 4'd0);
    run_case("T2 pkt gap mask 0x1F, random TREADY",       8, 0, 1, 8'h1F, 1, 0,   ERR_DATA, 0, 4'd0);
    run_case("T3 beat gap + pkt gap 0x3F, tail=5",        8, 1, 1, 8'h3F, 1, 0,   ERR_DATA, 0, 4'd5);
    run_case("T4 DATA error every 97 beats",              4, 1, 1, 8'h0F, 1, 97,  ERR_DATA, 0, 4'd0);
    run_case("T5 TLAST drop every 200 beats",             8, 0, 1, 8'h07, 1, 200, ERR_LAST, 0, 4'd0);
    run_case("T6 TUSER corrupt every 64 beats",           4, 1, 0, 8'h00, 1, 64,  ERR_USER, 0, 4'd0);
    run_case("T7 TKEEP corrupt every 128, tail=3",        4, 0, 0, 8'h00, 1, 128, ERR_KEEP, 0, 4'd3);
    run_case("T8 single-shot DATA error",                 2, 0, 0, 8'h00, 0, 0,   ERR_DATA, 1, 4'd0);

    $display("\n==========================================");
    $display(" PASS: %0d   FAIL: %0d", pass_cnt, fail_cnt);
    if (fail_cnt == 0) $display(" *** TEST PASSED ***");
    else               $display(" *** TEST FAILED ***");
    $display("==========================================");
    $finish;
  end

  // Global watchdog
  initial begin
    #(50_000_000);
    $display("GLOBAL TIMEOUT");
    $finish;
  end

endmodule
