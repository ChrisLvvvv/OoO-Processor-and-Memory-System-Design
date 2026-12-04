// Architectural register file, RAT, and two-lane source resolution.
//
// Sources are resolved against the state after this cycle's commits
// (commit values and RAT clears are bypassed), then against the current
// CDB broadcast, then against already-completed ROB entries.
module rename_regfile
  import ooo_pkg::*;
(
  input  logic       clk,
  input  logic       reset,

  input  logic       preload_we,
  input  reg_t       preload_addr,
  input  word_t      preload_data,

  // Decoded lanes (lane 0 is older)
  input  uop_t       uop0,
  input  uop_t       uop1,
  input  tag_t       tag0,           // ROB tag lane 0 will get

  // State used for resolution
  input  commit_t    commit0,
  input  commit_t    commit1,
  input  cdb_t       cdb,
  input  rob_entry_t rob [ROB_DEPTH],

  // Renames to apply at the clock edge
  input  rename_t    rename0,
  input  rename_t    rename1,

  output operand_t   l0_src1,
  output operand_t   l0_src2,
  output operand_t   l1_src1,
  output operand_t   l1_src2,

  // Debug visibility
  output word_t      regs_o [REG_COUNT],
  output logic       rat_valid_o [REG_COUNT],
  output tag_t       rat_tag_o [REG_COUNT]
);
  word_t regs      [REG_COUNT];
  logic  rat_valid [REG_COUNT];
  tag_t  rat_tag   [REG_COUNT];

  // State after this cycle's commits
  word_t regs_ac      [REG_COUNT];
  logic  rat_valid_ac [REG_COUNT];

  always_comb begin
    for (int r = 0; r < REG_COUNT; r++) begin
      regs_ac[r]      = regs[r];
      rat_valid_ac[r] = rat_valid[r];
      if (commit0.valid && commit0.writes_rd && commit0.rd == reg_t'(r)) begin
        regs_ac[r] = commit0.value;
        if (rat_tag[r] == commit0.tag) rat_valid_ac[r] = 1'b0;
      end
      if (commit1.valid && commit1.writes_rd && commit1.rd == reg_t'(r)) begin
        regs_ac[r] = commit1.value;
        if (rat_tag[r] == commit1.tag) rat_valid_ac[r] = 1'b0;
      end
    end
    regs_ac[0]      = '0;
    rat_valid_ac[0] = 1'b0;
  end

  function automatic operand_t resolve(reg_t r, logic used);
    operand_t o;
    tag_t t;
    o = '0;
    o.ready = 1'b1;
    if (used && r != '0) begin
      if (!rat_valid_ac[r]) begin
        o.value = regs_ac[r];
      end else begin
        t = rat_tag[r];
        o.tag = t;
        if (cdb.valid && cdb.tag == t) begin
          o.value = cdb.value;
        end else if (rob[t].ready) begin
          o.value = rob[t].value;
        end else begin
          o.ready = 1'b0;
        end
      end
    end
    return o;
  endfunction

  // Younger lane reading the older lane's destination waits on its new tag.
  function automatic operand_t resolve_l1(reg_t r, logic used);
    operand_t o;
    if (used && r != '0 && uop0.valid && uop0.writes_rd && uop0.rd == r) begin
      o       = '0;
      o.tag   = tag0;
    end else begin
      o = resolve(r, used);
    end
    return o;
  endfunction

  always_comb begin
    l0_src1 = resolve(uop0.rs1, uop0.uses_rs1);
    l0_src2 = resolve(uop0.rs2, uop0.uses_rs2);
    l1_src1 = resolve_l1(uop1.rs1, uop1.uses_rs1);
    l1_src2 = resolve_l1(uop1.rs2, uop1.uses_rs2);
  end

  always_ff @(posedge clk) begin
    // Register values persist across reset; they are set by preload.
    if (preload_we && preload_addr != '0) regs[preload_addr] <= preload_data;
    regs[0] <= '0;

    if (reset) begin
      for (int r = 0; r < REG_COUNT; r++) rat_valid[r] <= 1'b0;
    end else begin
      for (int r = 1; r < REG_COUNT; r++) begin
        regs[r]      <= regs_ac[r];
        rat_valid[r] <= rat_valid_ac[r];
      end
      if (rename0.valid && rename0.writes_rd) begin
        rat_valid[rename0.rd] <= 1'b1;
        rat_tag[rename0.rd]   <= rename0.tag;
      end
      if (rename1.valid && rename1.writes_rd) begin
        rat_valid[rename1.rd] <= 1'b1;
        rat_tag[rename1.rd]   <= rename1.tag;
      end
    end
  end

  assign regs_o      = regs;
  assign rat_valid_o = rat_valid;
  assign rat_tag_o   = rat_tag;
endmodule
