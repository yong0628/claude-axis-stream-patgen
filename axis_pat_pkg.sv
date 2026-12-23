package axis_pat_pkg;

  localparam int DATA_WIDTH = 64;
  localparam int KEEP_WIDTH = DATA_WIDTH / 8;
  localparam int USER_WIDTH = 8;
  localparam int PKT_LEN    = 256;              // header + 254 payload + checksum
  localparam int BEAT_W     = $clog2(PKT_LEN);

  typedef logic [DATA_WIDTH-1:0] data_t;
  typedef logic [KEEP_WIDTH-1:0] keep_t;
  typedef logic [USER_WIDTH-1:0] user_t;

  // Error injection modes
  localparam logic [1:0] ERR_DATA = 2'd0;     // flip bit0 of TDATA
  localparam logic [1:0] ERR_LAST = 2'd1;     // drop TLAST on checksum beat
  localparam logic [1:0] ERR_USER = 2'd2;     // invert TUSER
  localparam logic [1:0] ERR_KEEP = 2'd3;     // flip TKEEP[0]

  // Error bit positions
  localparam int NUM_ERR_BITS = 8;
  localparam int E_DATA       = 0;            // payload data mismatch
  localparam int E_KEEP       = 1;            // TKEEP mismatch
  localparam int E_USER       = 2;            // TUSER mismatch
  localparam int E_LAST_MISS  = 3;            // expected TLAST, not received
  localparam int E_LAST_EARLY = 4;            // TLAST received before checksum beat
  localparam int E_PROTO      = 5;            // AXI-S stability violation
  localparam int E_HDR        = 6;            // header beat data mismatch
  localparam int E_CSUM       = 7;            // checksum beat data mismatch

  // PRBS31 (x^31 + x^28 + 1): advance 32 steps, output 32 bits.
  // Returns {next_state[30:0], out[31:0]}.
  function automatic logic [62:0] prbs_step32 (input logic [30:0] s);
    logic [30:0] st;
    logic [31:0] d;
    logic        fb;
    st = s;
    for (int i = 0; i < 32; i++) begin
      d[i] = st[30];
      fb   = st[30] ^ st[27];
      st   = {st[29:0], fb};
    end
    return {st, d};
  endfunction

  // Beat 0: {total length in beats [63:32], packet sequence number [31:0]}
  function automatic data_t hdr_word (input logic [31:0] seq);
    return {32'(PKT_LEN), seq};
  endfunction

  // Beats 1..PKT_LEN-2: {PRBS[63:32], INCR[31:0]}
  function automatic data_t payload_word (input logic [31:0] incr,
                                          input logic [31:0] prbs);
    return {prbs, incr};
  endfunction

  // TKEEP for a beat. Only the last beat (checksum) uses tail bytes.
  function automatic keep_t calc_keep (input logic is_last, input logic [3:0] tail);
    keep_t m;
    m = '0;
    if (!is_last || tail == 0 || tail >= KEEP_WIDTH) return '1;
    for (int i = 0; i < KEEP_WIDTH; i++) m[i] = (i < tail);
    return m;
  endfunction

endpackage
