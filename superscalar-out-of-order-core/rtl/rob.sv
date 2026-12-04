// 8-entry circular reorder buffer with two-wide allocate and retire.
module rob
  import ooo_pkg::*;
(
  input  logic       clk,
  input  logic       reset,

  // Allocation (lane 1 only valid together with lane 0)
  input  logic       alloc0_valid,
  input  rob_entry_t alloc0,
  input  logic       alloc1_valid,
  input  rob_entry_t alloc1,

  // Completion
  input  cdb_t       cdb,
  input  logic       store_ready_valid,
  input  tag_t       store_ready_tag,

  // Retirement of the oldest ready prefix
  output commit_t    commit0,
  output commit_t    commit1,
  output logic [1:0] commit_count,

  output rob_entry_t entries_o [ROB_DEPTH],
  output tag_t       head,
  output tag_t       tail,
  output logic [ROB_COUNT_W-1:0] count
);
  rob_entry_t entries [ROB_DEPTH];
  tag_t head1;

  assign head1 = head + tag_t'(1);

  always_comb begin
    commit0       = '0;
    commit1       = '0;
    commit0.valid = entries[head].valid && entries[head].ready;
    commit0.tag   = head;
    commit0.rd    = entries[head].rd;
    commit0.writes_rd = entries[head].writes_rd;
    commit0.value = entries[head].value;
    commit1.valid = commit0.valid && entries[head1].valid && entries[head1].ready;
    commit1.tag   = head1;
    commit1.rd    = entries[head1].rd;
    commit1.writes_rd = entries[head1].writes_rd;
    commit1.value = entries[head1].value;
    commit_count  = {1'b0, commit0.valid} + {1'b0, commit1.valid};
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      for (int i = 0; i < ROB_DEPTH; i++) entries[i] <= '0;
      head  <= '0;
      tail  <= '0;
      count <= '0;
    end else begin
      if (commit0.valid) entries[head].valid  <= 1'b0;
      if (commit1.valid) entries[head1].valid <= 1'b0;

      if (cdb.valid) begin
        entries[cdb.tag].ready <= 1'b1;
        entries[cdb.tag].value <= cdb.value;
      end
      if (store_ready_valid) entries[store_ready_tag].ready <= 1'b1;

      if (alloc0_valid) entries[tail] <= alloc0;
      if (alloc1_valid) entries[tail + tag_t'(1)] <= alloc1;

      head  <= head + tag_t'(commit_count);
      tail  <= tail + tag_t'(alloc0_valid) + tag_t'(alloc1_valid);
      count <= count - ROB_COUNT_W'(commit_count)
                     + ROB_COUNT_W'(alloc0_valid) + ROB_COUNT_W'(alloc1_valid);
    end
  end

  assign entries_o = entries;
endmodule
