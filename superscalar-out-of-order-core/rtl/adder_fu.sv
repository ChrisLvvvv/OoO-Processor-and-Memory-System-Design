// Non-pipelined 4-cycle adder. Holds its result until granted the CDB.
module adder_fu
  import ooo_pkg::*;
(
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
  output word_t result,
  output logic [2:0] cycles_left
);
  assign result_pending = busy && cycles_left == '0;
  assign can_accept     = !busy || (result_pending && grant);

  always_ff @(posedge clk) begin
    if (reset) begin
      busy        <= 1'b0;
      cycles_left <= '0;
    end else if (start) begin
      busy        <= 1'b1;
      tag         <= start_tag;
      result      <= start_a + start_b;
      cycles_left <= 3'(ADD_LAT - 1);
    end else if (busy) begin
      if (cycles_left != '0)    cycles_left <= cycles_left - 3'd1;
      else if (grant)           busy <= 1'b0;
    end
  end
endmodule
