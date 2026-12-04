// 16-entry preloaded shift queue. Two head outputs, shifts by 0/1/2.
module instruction_queue
  import ooo_pkg::*;
(
  input  logic                  clk,
  input  logic                  reset,
  input  logic                  preload_we,
  input  logic [3:0]            preload_addr,
  input  word_t                 preload_data,
  input  logic                  count_we,
  input  logic [IQ_COUNT_W-1:0] preload_count,
  input  logic [1:0]            shift_count,
  output word_t                 head0,
  output word_t                 head1,
  output logic [IQ_COUNT_W-1:0] count
);
  word_t q [IQ_DEPTH];

  assign head0 = q[0];
  assign head1 = q[1];

  always_ff @(posedge clk) begin
    if (preload_we) q[preload_addr] <= preload_data;
    if (count_we) count <= preload_count;

    if (!reset && !preload_we && !count_we && shift_count != 2'd0) begin
      for (int i = 0; i < IQ_DEPTH; i++) begin
        if (i + int'(shift_count) < IQ_DEPTH) q[i] <= q[i + int'(shift_count)];
        else                                  q[i] <= '0;
      end
      count <= count - IQ_COUNT_W'(shift_count);
    end
  end
endmodule
