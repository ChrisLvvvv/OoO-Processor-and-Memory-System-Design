// Four-entry circular load/store queue. Only the head may issue.
module lsq
  import ooo_pkg::*;
(
  input  logic        clk,
  input  logic        reset,

  input  logic        alloc0_valid,
  input  lsq_entry_t  alloc0,
  input  logic        alloc1_valid,
  input  lsq_entry_t  alloc1,

  input  cdb_t        cdb,

  output lsq_entry_t  head_entry,
  input  logic        pop,

  output logic [LSQ_IDX_W-1:0]   head,
  output logic [LSQ_IDX_W-1:0]   tail,
  output logic [LSQ_COUNT_W-1:0] count,
  output lsq_entry_t  entries_o [LSQ_DEPTH]
);
  lsq_entry_t entries [LSQ_DEPTH];
  logic [LSQ_IDX_W-1:0] slot1;

  assign head_entry = entries[head];
  assign slot1      = alloc0_valid ? tail + LSQ_IDX_W'(1) : tail;

  always_ff @(posedge clk) begin
    if (reset) begin
      for (int i = 0; i < LSQ_DEPTH; i++) entries[i] <= '0;
      head  <= '0;
      tail  <= '0;
      count <= '0;
    end else begin
      for (int i = 0; i < LSQ_DEPTH; i++) begin
        entries[i].base <= wakeup(entries[i].base, cdb);
        entries[i].data <= wakeup(entries[i].data, cdb);
      end
      if (pop)          entries[head].valid <= 1'b0;
      if (alloc0_valid) entries[tail]  <= alloc0;
      if (alloc1_valid) entries[slot1] <= alloc1;

      head  <= head + LSQ_IDX_W'(pop);
      tail  <= tail + LSQ_IDX_W'(alloc0_valid) + LSQ_IDX_W'(alloc1_valid);
      count <= count - LSQ_COUNT_W'(pop)
                     + LSQ_COUNT_W'(alloc0_valid) + LSQ_COUNT_W'(alloc1_valid);
    end
  end

  assign entries_o = entries;
endmodule
