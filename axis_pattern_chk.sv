module axis_pattern_chk
  import axis_pat_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,

  // Control (same start pulse as the generator)
  input  logic         start,
  input  logic [31:0]  num_pkts,
  input  logic [31:0]  seed,
  input  logic [3:0]   tail_bytes,
  input  logic         rand_rdy_en,     // enable random TREADY
  input  logic [7:0]   rdy_thresh,      // ready = (rnd >= thresh)

  // AXI-Stream slave
  input  data_t        s_tdata,
  input  keep_t        s_tkeep,
  input  logic         s_tlast,
  input  user_t        s_tuser,
  input  logic         s_tvalid,
  output logic         s_tready,

  // Results
  output logic         chk_done,
  output logic [31:0]  pkt_cnt,         // packets completed (by expected boundary)
  output logic [31:0]  beat_cnt,        // beats accepted
  output logic [31:0]  err_cnt,         // beats with >=1 error
  output logic [NUM_ERR_BITS-1:0] err_sticky,
  output logic [31:0]  rx_csum_fail_cnt,// packets whose received checksum mismatches
                                        // the checksum recomputed from received beats

  // First error snapshot
  output logic         first_valid,
  output logic [31:0]  first_pkt,
  output logic [BEAT_W-1:0] first_beat,
  output data_t        first_exp,
  output data_t        first_act,
  output logic [NUM_ERR_BITS-1:0] first_bits,

  // Per-cycle error event (for testbench reporting)
  output logic         err_evt,
  output logic [NUM_ERR_BITS-1:0] err_bits_now,
  output data_t        err_exp_now,
  output data_t        err_act_now,
  output logic [BEAT_W-1:0] exp_beat_now
);

  // ---------------- state ----------------
  logic [7:0]         rnd_q;
  logic [BEAT_W-1:0]  exp_beat_q;
  logic [31:0]        exp_incr_q;
  logic [30:0]        exp_lfsr_q;
  logic [63:0]        exp_csum_q;       // expected checksum (from expected payload)
  logic [63:0]        rx_sum_q;         // checksum recomputed from received beats
  logic [3:0]         tail_q;
  logic [31:0]        npk_q;

  logic               prev_v, prev_r, prev_l;
  data_t              prev_d;
  keep_t              prev_k;
  user_t              prev_u;

  // ---------------- expected values ----------------
  logic [62:0]        epr;
  data_t              exp_pay, exp_d;
  keep_t              exp_k;
  logic               exp_is_hdr, exp_is_csum;
  logic               hs;
  logic [NUM_ERR_BITS-1:0] bits_c;

  assign epr         = prbs_step32(exp_lfsr_q);
  assign exp_pay     = payload_word(exp_incr_q, epr[31:0]);
  assign exp_is_hdr  = (exp_beat_q == '0);
  assign exp_is_csum = (exp_beat_q == BEAT_W'(PKT_LEN-1));
  assign exp_d       = exp_is_hdr  ? hdr_word(pkt_cnt) :
                       exp_is_csum ? exp_csum_q        : exp_pay;
  assign exp_k       = calc_keep(exp_is_csum, tail_q);
  assign hs          = s_tvalid & s_tready;

  // ---------------- error detection (combinational) ----------------
  always_comb begin
    bits_c = '0;
    if (hs) begin
      if (s_tdata != exp_d) begin
        if      (exp_is_hdr)  bits_c[E_HDR]  = 1'b1;
        else if (exp_is_csum) bits_c[E_CSUM] = 1'b1;
        else                  bits_c[E_DATA] = 1'b1;
      end
      if (s_tkeep != exp_k)                     bits_c[E_KEEP]       = 1'b1;
      if (s_tuser != pkt_cnt[USER_WIDTH-1:0])   bits_c[E_USER]       = 1'b1;
      if ( exp_is_csum && !s_tlast)             bits_c[E_LAST_MISS]  = 1'b1;
      if (!exp_is_csum &&  s_tlast)             bits_c[E_LAST_EARLY] = 1'b1;
    end
    // AXI rule: once TVALID is high and not accepted, the payload must stay stable
    if (prev_v && !prev_r &&
        !(s_tvalid && s_tdata == prev_d && s_tkeep == prev_k &&
          s_tuser == prev_u && s_tlast == prev_l))
      bits_c[E_PROTO] = 1'b1;
  end

  assign err_evt      = |bits_c;
  assign err_bits_now = bits_c;
  assign err_exp_now  = exp_d;
  assign err_act_now  = s_tdata;
  assign exp_beat_now = exp_beat_q;

  // ---------------- sequential ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rnd_q            <= 8'h3C;
      s_tready         <= 1'b0;
      exp_beat_q       <= '0;
      exp_incr_q       <= '0;
      exp_lfsr_q       <= 31'h1;
      exp_csum_q       <= '0;
      rx_sum_q         <= '0;
      tail_q           <= '0;
      npk_q            <= '0;
      pkt_cnt          <= '0;
      beat_cnt         <= '0;
      err_cnt          <= '0;
      err_sticky       <= '0;
      rx_csum_fail_cnt <= '0;
      first_valid      <= 1'b0;
      first_pkt        <= '0;
      first_beat       <= '0;
      first_exp        <= '0;
      first_act        <= '0;
      first_bits       <= '0;
      chk_done         <= 1'b0;
      prev_v           <= 1'b0;
      prev_r           <= 1'b0;
      prev_l           <= 1'b0;
      prev_d           <= '0;
      prev_k           <= '0;
      prev_u           <= '0;
    end else begin
      // Random TREADY (registered)
      rnd_q    <= {rnd_q[6:0], rnd_q[7] ^ rnd_q[5] ^ rnd_q[4] ^ rnd_q[3]};
      s_tready <= rand_rdy_en ? (rnd_q >= rdy_thresh) : 1'b1;

      // Protocol history
      prev_v <= s_tvalid;
      prev_r <= s_tready;
      prev_l <= s_tlast;
      prev_d <= s_tdata;
      prev_k <= s_tkeep;
      prev_u <= s_tuser;

      if (start) begin
        exp_beat_q       <= '0;
        exp_incr_q       <= '0;
        exp_lfsr_q       <= (seed[30:0] == 31'd0) ? 31'h1 : seed[30:0];
        exp_csum_q       <= '0;
        rx_sum_q         <= '0;
        tail_q           <= tail_bytes;
        npk_q            <= num_pkts;
        pkt_cnt          <= '0;
        beat_cnt         <= '0;
        err_cnt          <= '0;
        err_sticky       <= '0;
        rx_csum_fail_cnt <= '0;
        first_valid      <= 1'b0;
        chk_done         <= 1'b0;
      end else begin
        if (hs) begin
          beat_cnt <= beat_cnt + 32'd1;

          if (!exp_is_hdr && !exp_is_csum) begin
            exp_incr_q <= exp_incr_q + 32'd1;
            exp_lfsr_q <= epr[62:32];
          end

          if (exp_is_csum) begin
            // packet boundary by expected count, not by received TLAST
            exp_beat_q <= '0;
            exp_csum_q <= '0;
            rx_sum_q   <= '0;
            pkt_cnt    <= pkt_cnt + 32'd1;
            if (s_tdata != rx_sum_q)
              rx_csum_fail_cnt <= rx_csum_fail_cnt + 32'd1;
          end else begin
            exp_beat_q <= exp_beat_q + 1'b1;
            exp_csum_q <= exp_csum_q + exp_d;
            rx_sum_q   <= rx_sum_q + s_tdata;
          end
        end

        if (err_evt) begin
          err_cnt    <= err_cnt + 32'd1;
          err_sticky <= err_sticky | bits_c;
          if (!first_valid) begin
            first_valid <= 1'b1;
            first_pkt   <= pkt_cnt;
            first_beat  <= exp_beat_q;
            first_exp   <= exp_d;
            first_act   <= s_tdata;
            first_bits  <= bits_c;
          end
        end

        chk_done <= (npk_q != 0) && (pkt_cnt == npk_q);
      end
    end
  end

endmodule
