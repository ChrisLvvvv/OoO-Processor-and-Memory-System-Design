// Single 2-cycle load/store unit with the 64-word data memory.
// Memory is accessed on the second LSU edge (load read or store write).
// FAST_STORE_READY=1: store marks its ROB entry ready on the write edge.
// FAST_STORE_READY=0: a registered pulse marks it ready one edge later.
module lsu
  import ooo_pkg::*;
#(
  parameter int FAST_STORE_READY = 1
)(
  input  logic  clk,
  input  logic  reset,

  input  logic                  preload_we,
  input  logic [DMEM_IDX_W-1:0] preload_addr,
  input  word_t                 preload_data,

  input  logic  start,
  input  logic  start_is_store,
  input  tag_t  start_tag,
  input  word_t start_base,
  input  word_t start_data,
  input  word_t start_imm,

  input  logic  grant,
  output logic  can_accept,
  output logic  busy,
  output logic  result_pending,   // load result waiting for the CDB
  output tag_t  tag,
  output word_t load_result,

  output logic  store_ready_valid,
  output tag_t  store_ready_tag,

  // Memory write happening at this edge (for observation)
  output logic  mem_write,
  output word_t mem_write_addr,
  output word_t mem_write_data,

  output logic  is_store,
  output word_t addr,
  output logic [1:0] cycles_left
);
  word_t dmem [DMEM_DEPTH];
  word_t data;
  logic  access;
  logic  pulse_valid;
  tag_t  pulse_tag;

  assign access         = busy && cycles_left == 2'd1;
  assign mem_write      = access && is_store;
  assign mem_write_addr = addr;
  assign mem_write_data = data;
  assign result_pending = busy && !is_store && cycles_left == 2'd0;
  assign can_accept     = !busy || (result_pending && grant);

  if (FAST_STORE_READY != 0) begin : g_fast
    assign store_ready_valid = mem_write;
    assign store_ready_tag   = tag;
  end else begin : g_pulse
    assign store_ready_valid = pulse_valid;
    assign store_ready_tag   = pulse_tag;
  end

  always_ff @(posedge clk) begin
    if (preload_we) dmem[preload_addr] <= preload_data;

    if (reset) begin
      busy        <= 1'b0;
      cycles_left <= '0;
      pulse_valid <= 1'b0;
    end else begin
      pulse_valid <= mem_write;
      if (mem_write) pulse_tag <= tag;

      if (access) begin
        if (is_store) dmem[addr[DMEM_IDX_W+1:2]] <= data;
        else          load_result <= dmem[addr[DMEM_IDX_W+1:2]];
      end

      if (start) begin
        busy        <= 1'b1;
        is_store    <= start_is_store;
        tag         <= start_tag;
        addr        <= start_base + start_imm;
        data        <= start_data;
        cycles_left <= 2'(LSU_LAT - 1);
      end else if (busy) begin
        if (cycles_left != '0) begin
          cycles_left <= cycles_left - 2'd1;
          if (is_store) busy <= 1'b0;  // store is finished after its write
        end else if (grant) begin
          busy <= 1'b0;
        end
      end
    end
  end
endmodule
