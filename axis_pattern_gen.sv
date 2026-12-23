module axis_pattern_gen
  import axis_pat_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,

  // Control
  input  logic         start,           // 1-cycle pulse, ignored while running
  input  logic [31:0]  num_pkts,        // 0 = run forever
  input  logic [31:0]  seed,            // PRBS seed [30:0]; 0 is mapped to 1
  input  logic [3:0]   tail_bytes,      // valid bytes in checksum beat (0 = full)
  input  logic         gap_beat_en,     // random idle cycles inside a packet
  input  logic         gap_pkt_en,      // random idle cycles between packets
  input  logic [7:0]   gap_pkt_mask,    // inter-packet gap = rnd & mask (0..255)
  input  logic [15:0]  err_interval,    // inject every N beats (0 = off)
  input  logic [1:0]   err_mode,        // ERR_DATA / ERR_LAST / ERR_USER / ERR_KEEP
  input  logic         err_once,        // inject on next eligible beat

  // Status
  output logic         busy,
  output logic         gen_done,
  output logic [31:0]  inj_total,       // number of injected errors (effective)

  // AXI-Stream master
  output data_t        m_tdata,
  output keep_t        m_tkeep,
  output logic         m_tlast,
  output user_t        m_tuser,
  output logic         m_tvalid,
  input  logic         m_tready
);

  // ---------------- state ----------------
  logic               running;
  logic [BEAT_W-1:0]  beat_q;
  logic [31:0]        pkt_q;           // current packet sequence number
  logic [31:0]        incr_q;          // INCR[31:0] of payload
  logic [30:0]        lfsr_q;          // PRBS31 state
  logic [63:0]        csum_q;          // running checksum of beats 0..PKT_LEN-2
  logic [7:0]         rnd_q;           // 8-bit LFSR for random gaps
  logic [15:0]        gap_pkt_cnt;     // remaining inter-packet idle cycles
  logic [15:0]        inj_ctr;
  logic               once_pending;
  logic [1:0]         mode_q;
  logic [3:0]         tail_q;
  logic               gapb_q, gapp_q;
  logic [7:0]         gapmask_q;
  logic [31:0]        npkts_q;
  logic [31:0]        inj_total_q;

  // ---------------- combinational ----------------
  logic               slot_free;
  logic [62:0]        pr;
  data_t              base, d_out;
  keep_t              k_base, k_out;
  logic               is_hdr, is_last, ctr_hit, inj_eff;
  logic               inj_data, inj_last, inj_user, inj_keep;
  logic               l_out;
  user_t              u_out;

  assign slot_free = !m_tvalid || m_tready;
  assign pr        = prbs_step32(lfsr_q);
  assign is_hdr    = (beat_q == '0);
  assign is_last   = (beat_q == BEAT_W'(PKT_LEN-1));

  always_comb begin
    if (is_hdr)       base = hdr_word(pkt_q);
    else if (is_last) base = csum_q;
    else              base = payload_word(incr_q, pr[31:0]);
  end

  assign k_base   = calc_keep(is_last, tail_q);
  assign ctr_hit  = (err_interval != 16'd0) && (inj_ctr == err_interval - 16'd1);
  assign inj_eff  = running && (ctr_hit || once_pending) &&
                    (mode_q != ERR_LAST || is_last);
  assign inj_data = inj_eff && (mode_q == ERR_DATA);
  assign inj_last = inj_eff && (mode_q == ERR_LAST);
  assign inj_user = inj_eff && (mode_q == ERR_USER);
  assign inj_keep = inj_eff && (mode_q == ERR_KEEP);

  assign d_out = inj_data ? (base ^ DATA_WIDTH'(1)) : base;
  assign k_out = k_base ^ {{(KEEP_WIDTH-1){1'b0}}, inj_keep};
  assign l_out = is_last & ~inj_last;
  assign u_out = pkt_q[USER_WIDTH-1:0] ^ {USER_WIDTH{inj_user}};

  assign busy      = running;
  assign inj_total = inj_total_q;

  // ---------------- sequential ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      running      <= 1'b0;
      gen_done     <= 1'b0;
      m_tvalid     <= 1'b0;
      m_tdata      <= '0;
      m_tkeep      <= '0;
      m_tlast      <= 1'b0;
      m_tuser      <= '0;
      beat_q       <= '0;
      pkt_q        <= '0;
      incr_q       <= '0;
      csum_q       <= '0;
      lfsr_q       <= 31'h1;
      rnd_q        <= 8'hA5;
      gap_pkt_cnt  <= '0;
      inj_ctr      <= '0;
      once_pending <= 1'b0;
      inj_total_q  <= '0;
      mode_q       <= '0;
      tail_q       <= '0;
      gapb_q       <= 1'b0;
      gapp_q       <= 1'b0;
      gapmask_q    <= '0;
      npkts_q      <= '0;
    end else begin
      rnd_q <= {rnd_q[6:0], rnd_q[7] ^ rnd_q[5] ^ rnd_q[4] ^ rnd_q[3]};

      if (start && !running) begin
        running      <= 1'b1;
        gen_done     <= 1'b0;
        mode_q       <= err_mode;
        tail_q       <= tail_bytes;
        gapb_q       <= gap_beat_en;
        gapp_q       <= gap_pkt_en;
        gapmask_q    <= gap_pkt_mask;
        npkts_q      <= num_pkts;
        lfsr_q       <= (seed[30:0] == 31'd0) ? 31'h1 : seed[30:0];
        beat_q       <= '0;
        pkt_q        <= '0;
        incr_q       <= '0;
        csum_q       <= '0;
        gap_pkt_cnt  <= '0;
        inj_ctr      <= '0;
        inj_total_q  <= '0;
        once_pending <= 1'b0;
      end else if (slot_free) begin
        if (gap_pkt_cnt != 16'd0) begin
          // inter-packet idle cycle (slot is free, so no beat is lost)
          m_tvalid    <= 1'b0;
          gap_pkt_cnt <= gap_pkt_cnt - 16'd1;
        end else if (running) begin
          if (gapb_q && rnd_q[2:0] == 3'b000) begin
            // random in-packet idle cycle
            m_tvalid <= 1'b0;
          end else begin
            // ---- emit one beat ----
            m_tvalid <= 1'b1;
            m_tdata  <= d_out;
            m_tkeep  <= k_out;
            m_tlast  <= l_out;
            m_tuser  <= u_out;

            // pattern / checksum state advances
            if (!is_hdr && !is_last) begin
              incr_q <= incr_q + 32'd1;
              lfsr_q <= pr[62:32];
            end

            if (is_last) begin
              beat_q <= '0;
              csum_q <= '0;
              pkt_q  <= pkt_q + 32'd1;
              if (gapp_q) gap_pkt_cnt <= {8'd0, rnd_q & gapmask_q};
              if (npkts_q != 0 && pkt_q == npkts_q - 32'd1) begin
                running  <= 1'b0;
                gen_done <= 1'b1;
              end
            end else begin
              beat_q <= beat_q + 1'b1;
              csum_q <= csum_q + base;
            end

            // injection bookkeeping (only counted when a beat is really emitted)
            if (inj_eff) begin
              inj_total_q  <= inj_total_q + 32'd1;
              once_pending <= 1'b0;
              inj_ctr      <= '0;
            end else if (!ctr_hit) begin
              inj_ctr <= inj_ctr + 16'd1;
            end
          end
        end else begin
          m_tvalid <= 1'b0;
        end
      end

      if (err_once) once_pending <= 1'b1;
    end
  end

endmodule
