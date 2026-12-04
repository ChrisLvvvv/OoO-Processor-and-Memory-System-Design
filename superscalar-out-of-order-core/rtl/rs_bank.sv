// Four-entry reservation station. Selects the oldest ready entry,
// allocates into the first free slots, and captures CDB wakeups.
module rs_bank
  import ooo_pkg::*;
(
  input  logic       clk,
  input  logic       reset,
  input  tag_t       rob_head,

  input  logic       alloc0_valid,
  input  rs_entry_t  alloc0,
  input  logic       alloc1_valid,
  input  rs_entry_t  alloc1,

  input  cdb_t       cdb,

  // Issue: select is combinational, removal happens only on accept
  output logic       sel_valid,
  output logic [RS_IDX_W-1:0] sel_idx,
  output rs_entry_t  sel_entry,
  input  logic       issue_accept,

  output logic [RS_COUNT_W-1:0] count,
  output rs_entry_t  entries_o [RS_DEPTH]
);
  rs_entry_t entries [RS_DEPTH];

  // Oldest ready entry
  always_comb begin
    tag_t best_age;
    sel_valid = 1'b0;
    sel_idx   = '0;
    best_age  = '1;
    for (int i = 0; i < RS_DEPTH; i++) begin
      if (entries[i].valid && entries[i].j.ready && entries[i].k.ready &&
          (!sel_valid || rob_age(entries[i].rob_tag, rob_head) < best_age)) begin
        sel_valid = 1'b1;
        sel_idx   = RS_IDX_W'(i);
        best_age  = rob_age(entries[i].rob_tag, rob_head);
      end
    end
    sel_entry = entries[sel_idx];
  end

  // First two free slots after this cycle's issue
  logic [RS_DEPTH-1:0] free_mask;
  logic [RS_IDX_W-1:0] slot0, slot1;
  logic                have0, have1;

  always_comb begin
    for (int i = 0; i < RS_DEPTH; i++)
      free_mask[i] = !entries[i].valid || (issue_accept && sel_idx == RS_IDX_W'(i));
    have0 = 1'b0; have1 = 1'b0; slot0 = '0; slot1 = '0;
    for (int i = 0; i < RS_DEPTH; i++) begin
      if (free_mask[i]) begin
        if (!have0)      begin have0 = 1'b1; slot0 = RS_IDX_W'(i); end
        else if (!have1) begin have1 = 1'b1; slot1 = RS_IDX_W'(i); end
      end
    end
  end

  always_comb begin
    count = '0;
    for (int i = 0; i < RS_DEPTH; i++) count += RS_COUNT_W'(entries[i].valid);
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      for (int i = 0; i < RS_DEPTH; i++) entries[i] <= '0;
    end else begin
      for (int i = 0; i < RS_DEPTH; i++) begin
        entries[i].j <= wakeup(entries[i].j, cdb);
        entries[i].k <= wakeup(entries[i].k, cdb);
      end
      if (issue_accept) entries[sel_idx].valid <= 1'b0;
      if (alloc0_valid)      entries[slot0] <= alloc0;
      if (alloc1_valid)      entries[alloc0_valid ? slot1 : slot0] <= alloc1;
    end
  end

  assign entries_o = entries;
endmodule
