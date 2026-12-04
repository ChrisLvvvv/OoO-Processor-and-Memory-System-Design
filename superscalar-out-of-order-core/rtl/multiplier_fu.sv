// 6-cycle signed multiplier (low 32 bits).
// PIPELINED=0: one operation at a time.
// PIPELINED=1: six-stage pipeline, one new operation per cycle; a stage
//              advances when the next stage is empty or advancing.
module multiplier_fu
  import ooo_pkg::*;
#(
  parameter int PIPELINED = 1
)(
  input  logic  clk,
  input  logic  reset,
  input  logic  start,
  input  tag_t  start_tag,
  input  word_t start_a,
  input  word_t start_b,
  input  logic  grant,
  output logic  can_accept,
  output logic  busy,
  output logic  result_pending,
  output tag_t  tag,
  output word_t result
);
  word_t product;
  assign product = word_t'($signed(start_a) * $signed(start_b));

  if (PIPELINED == 0) begin : g_iter
    logic [2:0] cycles_left;
    assign result_pending = busy && cycles_left == '0;
    assign can_accept     = !busy || (result_pending && grant);

    always_ff @(posedge clk) begin
      if (reset) begin
        busy        <= 1'b0;
        cycles_left <= '0;
      end else if (start) begin
        busy        <= 1'b1;
        tag         <= start_tag;
        result      <= product;
        cycles_left <= 3'(MUL_LAT - 1);
      end else if (busy) begin
        if (cycles_left != '0) cycles_left <= cycles_left - 3'd1;
        else if (grant)        busy <= 1'b0;
      end
    end
  end else begin : g_pipe
    localparam int S = MUL_LAT;
    logic  v   [S];
    tag_t  t   [S];
    word_t val [S];
    logic  room [S];   // stage i can take new contents at this edge

    always_comb begin
      room[S-1] = !v[S-1] || grant;
      for (int i = S-2; i >= 0; i--) room[i] = !v[i] || room[i+1];
    end

    assign can_accept     = room[0];
    assign result_pending = v[S-1];
    assign tag            = t[S-1];
    assign result         = val[S-1];

    always_comb begin
      busy = 1'b0;
      for (int i = 0; i < S; i++) busy |= v[i];
    end

    always_ff @(posedge clk) begin
      if (reset) begin
        for (int i = 0; i < S; i++) v[i] <= 1'b0;
      end else begin
        for (int i = 1; i < S; i++) begin
          if (room[i]) begin
            v[i]   <= v[i-1];
            t[i]   <= t[i-1];
            val[i] <= val[i-1];
          end
        end
        if (start) begin
          v[0]   <= 1'b1;
          t[0]   <= start_tag;
          val[0] <= product;
        end else if (room[0]) begin
          v[0] <= 1'b0;
        end
      end
    end
  end
endmodule
