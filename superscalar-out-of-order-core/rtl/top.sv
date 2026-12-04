// Two-wide Tomasulo-style out-of-order core.
//
// Optimization switches (all on by default, 0 = original behavior):
//   OPT_STORE_EARLY      SW issues from the LSQ head once its operands are
//                        ready instead of waiting to reach the ROB head.
//   OPT_FAST_STORE_READY SW marks its ROB entry ready on the memory-write
//                        edge instead of through an extra registered pulse.
//   OPT_MUL_PIPELINED    6-stage pipelined multiplier instead of a single
//                        non-pipelined unit.
module top
  import ooo_pkg::*;
#(
  parameter int OPT_STORE_EARLY      = 1,
  parameter int OPT_FAST_STORE_READY = 1,
  parameter int OPT_MUL_PIPELINED    = 1
)(
  input  logic                  clk,
  input  logic                  reset,

  input  logic                  iq_preload_we,
  input  logic [3:0]            iq_preload_addr,
  input  word_t                 iq_preload_data,
  input  logic                  iq_count_we,
  input  logic [IQ_COUNT_W-1:0] iq_preload_count,

  input  logic                  reg_preload_we,
  input  reg_t                  reg_preload_addr,
  input  word_t                 reg_preload_data,

  input  logic                  dmem_preload_we,
  input  logic [DMEM_IDX_W-1:0] dmem_preload_addr,
  input  word_t                 dmem_preload_data,

  // Retirement, up to two per cycle in program order (lane 0 is older).
  // retire_rd is 0 when the instruction does not write a register.
  output logic [1:0]            retire_valid,
  output reg_t [1:0]            retire_rd,
  output word_t [1:0]           retire_value,

  // Data memory write (byte address)
  output logic                  mem_write_valid,
  output word_t                 mem_write_addr,
  output word_t                 mem_write_data,

  output logic                  done
);

  // ---------------------------------------------------------------
  // Instruction queue and decode
  // ---------------------------------------------------------------
  word_t                 iq_head0, iq_head1;
  logic [IQ_COUNT_W-1:0] iq_count;
  logic [1:0]            dispatch_count;
  uop_t                  uop0, uop1;

  instruction_queue u_iq (
    .clk, .reset,
    .preload_we    (iq_preload_we),
    .preload_addr  (iq_preload_addr),
    .preload_data  (iq_preload_data),
    .count_we      (iq_count_we),
    .preload_count (iq_preload_count),
    .shift_count   (dispatch_count),
    .head0         (iq_head0),
    .head1         (iq_head1),
    .count         (iq_count)
  );

  decoder u_dec0 (.instr(iq_head0), .uop(uop0));
  decoder u_dec1 (.instr(iq_head1), .uop(uop1));

  // ---------------------------------------------------------------
  // ROB
  // ---------------------------------------------------------------
  rob_entry_t rob_entries [ROB_DEPTH];
  tag_t       rob_head, rob_tail;
  logic [ROB_COUNT_W-1:0] rob_count;
  commit_t    commit0, commit1;
  logic [1:0] commit_count;
  logic       disp0, disp1;
  rob_entry_t rob_alloc0, rob_alloc1;
  cdb_t       cdb;
  logic       store_ready_valid;
  tag_t       store_ready_tag;
  tag_t       tag0, tag1;

  assign tag0 = rob_tail;
  assign tag1 = rob_tail + tag_t'(1);

  always_comb begin
    rob_alloc0           = '0;
    rob_alloc0.valid     = 1'b1;
    rob_alloc0.ready     = (uop0.op == OP_NOP);
    rob_alloc0.op        = uop0.op;
    rob_alloc0.rd        = uop0.rd;
    rob_alloc0.writes_rd = uop0.writes_rd;
    rob_alloc1           = '0;
    rob_alloc1.valid     = 1'b1;
    rob_alloc1.ready     = (uop1.op == OP_NOP);
    rob_alloc1.op        = uop1.op;
    rob_alloc1.rd        = uop1.rd;
    rob_alloc1.writes_rd = uop1.writes_rd;
  end

  rob u_rob (
    .clk, .reset,
    .alloc0_valid      (disp0),
    .alloc0            (rob_alloc0),
    .alloc1_valid      (disp1),
    .alloc1            (rob_alloc1),
    .cdb,
    .store_ready_valid,
    .store_ready_tag,
    .commit0, .commit1, .commit_count,
    .entries_o         (rob_entries),
    .head              (rob_head),
    .tail              (rob_tail),
    .count             (rob_count)
  );

  // ---------------------------------------------------------------
  // Rename / register file
  // ---------------------------------------------------------------
  operand_t l0_src1, l0_src2, l1_src1, l1_src2;
  rename_t  rename0, rename1;
  word_t    arch_regs [REG_COUNT];
  logic     rat_valid [REG_COUNT];
  tag_t     rat_tag   [REG_COUNT];

  assign rename0 = '{valid: disp0, writes_rd: uop0.writes_rd, rd: uop0.rd, tag: tag0};
  assign rename1 = '{valid: disp1, writes_rd: uop1.writes_rd, rd: uop1.rd, tag: tag1};

  rename_regfile u_rf (
    .clk, .reset,
    .preload_we   (reg_preload_we),
    .preload_addr (reg_preload_addr),
    .preload_data (reg_preload_data),
    .uop0, .uop1, .tag0,
    .commit0, .commit1, .cdb,
    .rob          (rob_entries),
    .rename0, .rename1,
    .l0_src1, .l0_src2, .l1_src1, .l1_src2,
    .regs_o       (arch_regs),
    .rat_valid_o  (rat_valid),
    .rat_tag_o    (rat_tag)
  );

  // ---------------------------------------------------------------
  // Reservation stations, LSQ, functional units
  // ---------------------------------------------------------------
  rs_entry_t  add_alloc0, add_alloc1, mul_alloc0, mul_alloc1;
  lsq_entry_t lsq_alloc0, lsq_alloc1;
  logic add_alloc0_v, add_alloc1_v, mul_alloc0_v, mul_alloc1_v;
  logic lsq_alloc0_v, lsq_alloc1_v;

  logic      add_sel_valid, mul_sel_valid;
  logic [RS_IDX_W-1:0] add_sel_idx, mul_sel_idx;
  rs_entry_t add_sel, mul_sel;
  logic      add_issue, mul_issue, lsq_issue;
  logic [RS_COUNT_W-1:0] add_count, mul_count;
  rs_entry_t add_rs [RS_DEPTH];
  rs_entry_t mul_rs [RS_DEPTH];

  lsq_entry_t lsq_head_entry;
  logic [LSQ_IDX_W-1:0]   lsq_head, lsq_tail;
  logic [LSQ_COUNT_W-1:0] lsq_count;
  lsq_entry_t lsq_q [LSQ_DEPTH];

  assign add_alloc0 = '{valid: 1'b1, rob_tag: tag0, j: l0_src1, k: l0_src2};
  assign add_alloc1 = '{valid: 1'b1, rob_tag: tag1, j: l1_src1, k: l1_src2};
  assign mul_alloc0 = add_alloc0;
  assign mul_alloc1 = add_alloc1;
  assign lsq_alloc0 = '{valid: 1'b1, is_store: uop0.is_store, rob_tag: tag0,
                        imm: uop0.imm, base: l0_src1, data: l0_src2};
  assign lsq_alloc1 = '{valid: 1'b1, is_store: uop1.is_store, rob_tag: tag1,
                        imm: uop1.imm, base: l1_src1, data: l1_src2};

  assign add_alloc0_v = disp0 && uop0.op == OP_ADD;
  assign add_alloc1_v = disp1 && uop1.op == OP_ADD;
  assign mul_alloc0_v = disp0 && uop0.op == OP_MUL;
  assign mul_alloc1_v = disp1 && uop1.op == OP_MUL;
  assign lsq_alloc0_v = disp0 && uop0.is_mem;
  assign lsq_alloc1_v = disp1 && uop1.is_mem;

  rs_bank u_add_rs (
    .clk, .reset, .rob_head,
    .alloc0_valid (add_alloc0_v), .alloc0 (add_alloc0),
    .alloc1_valid (add_alloc1_v), .alloc1 (add_alloc1),
    .cdb,
    .sel_valid (add_sel_valid), .sel_idx (add_sel_idx), .sel_entry (add_sel),
    .issue_accept (add_issue),
    .count (add_count), .entries_o (add_rs)
  );

  rs_bank u_mul_rs (
    .clk, .reset, .rob_head,
    .alloc0_valid (mul_alloc0_v), .alloc0 (mul_alloc0),
    .alloc1_valid (mul_alloc1_v), .alloc1 (mul_alloc1),
    .cdb,
    .sel_valid (mul_sel_valid), .sel_idx (mul_sel_idx), .sel_entry (mul_sel),
    .issue_accept (mul_issue),
    .count (mul_count), .entries_o (mul_rs)
  );

  lsq u_lsq (
    .clk, .reset,
    .alloc0_valid (lsq_alloc0_v), .alloc0 (lsq_alloc0),
    .alloc1_valid (lsq_alloc1_v), .alloc1 (lsq_alloc1),
    .cdb,
    .head_entry (lsq_head_entry),
    .pop        (lsq_issue),
    .head (lsq_head), .tail (lsq_tail), .count (lsq_count),
    .entries_o (lsq_q)
  );

  logic  add_grant, mul_grant, lsu_grant;
  logic  add_can, mul_can, lsu_can;
  logic  add_busy, mul_busy, lsu_busy;
  logic  add_pend, mul_pend, lsu_pend;
  tag_t  add_tag, mul_tag, lsu_tag;
  word_t add_res, mul_res, lsu_res;
  logic [2:0] add_cycles_left;
  logic  lsu_is_store;
  word_t lsu_addr;
  logic [1:0] lsu_cycles_left;
  logic  mem_write;

  adder_fu u_add (
    .clk, .reset,
    .start (add_issue), .start_tag (add_sel.rob_tag),
    .start_a (add_sel.j.value), .start_b (add_sel.k.value),
    .grant (add_grant), .can_accept (add_can), .busy (add_busy),
    .result_pending (add_pend), .tag (add_tag), .result (add_res),
    .cycles_left (add_cycles_left)
  );

  multiplier_fu #(.PIPELINED(OPT_MUL_PIPELINED)) u_mul (
    .clk, .reset,
    .start (mul_issue), .start_tag (mul_sel.rob_tag),
    .start_a (mul_sel.j.value), .start_b (mul_sel.k.value),
    .grant (mul_grant), .can_accept (mul_can), .busy (mul_busy),
    .result_pending (mul_pend), .tag (mul_tag), .result (mul_res)
  );

  lsu #(.FAST_STORE_READY(OPT_FAST_STORE_READY)) u_lsu (
    .clk, .reset,
    .preload_we (dmem_preload_we), .preload_addr (dmem_preload_addr),
    .preload_data (dmem_preload_data),
    .start (lsq_issue), .start_is_store (lsq_head_entry.is_store),
    .start_tag (lsq_head_entry.rob_tag), .start_base (lsq_head_entry.base.value),
    .start_data (lsq_head_entry.data.value), .start_imm (lsq_head_entry.imm),
    .grant (lsu_grant), .can_accept (lsu_can), .busy (lsu_busy),
    .result_pending (lsu_pend), .tag (lsu_tag), .load_result (lsu_res),
    .store_ready_valid, .store_ready_tag,
    .mem_write, .mem_write_addr, .mem_write_data,
    .is_store (lsu_is_store), .addr (lsu_addr), .cycles_left (lsu_cycles_left)
  );

  // ---------------------------------------------------------------
  // CDB arbitration: oldest pending result wins
  // ---------------------------------------------------------------
  tag_t add_age, mul_age, lsu_age;
  assign add_age = rob_age(add_tag, rob_head);
  assign mul_age = rob_age(mul_tag, rob_head);
  assign lsu_age = rob_age(lsu_tag, rob_head);

  always_comb begin
    add_grant = add_pend && (!mul_pend || add_age <= mul_age) && (!lsu_pend || add_age <= lsu_age);
    mul_grant = mul_pend && !add_grant && (!lsu_pend || mul_age <= lsu_age);
    lsu_grant = lsu_pend && !add_grant && !mul_grant;

    cdb = '0;
    if (add_grant)      cdb = '{valid: 1'b1, tag: add_tag, value: add_res};
    else if (mul_grant) cdb = '{valid: 1'b1, tag: mul_tag, value: mul_res};
    else if (lsu_grant) cdb = '{valid: 1'b1, tag: lsu_tag, value: lsu_res};
  end

  // ---------------------------------------------------------------
  // Issue
  // ---------------------------------------------------------------
  tag_t rob_head_after_commit;
  logic lsq_head_ready;

  assign rob_head_after_commit = rob_head + tag_t'(commit_count);

  always_comb begin
    lsq_head_ready = lsq_head_entry.valid && lsq_head_entry.base.ready;
    if (lsq_head_entry.is_store) begin
      lsq_head_ready = lsq_head_ready && lsq_head_entry.data.ready;
      if (OPT_STORE_EARLY == 0)
        lsq_head_ready = lsq_head_ready && lsq_head_entry.rob_tag == rob_head_after_commit;
    end
  end

  assign add_issue = add_sel_valid && add_can;
  assign mul_issue = mul_sel_valid && mul_can;
  assign lsq_issue = lsq_head_ready && lsu_can;

  // ---------------------------------------------------------------
  // Dispatch: in order, lane 1 only if lane 0 dispatches
  // ---------------------------------------------------------------
  int rob_free, add_free, mul_free, lsq_free;
  logic l0_add, l0_mul, l0_mem, l1_add, l1_mul, l1_mem;

  always_comb begin
    rob_free = ROB_DEPTH - int'(rob_count) + int'(commit_count);
    add_free = RS_DEPTH  - int'(add_count) + int'(add_issue);
    mul_free = RS_DEPTH  - int'(mul_count) + int'(mul_issue);
    lsq_free = LSQ_DEPTH - int'(lsq_count) + int'(lsq_issue);

    l0_add = uop0.op == OP_ADD;
    l0_mul = uop0.op == OP_MUL;
    l0_mem = uop0.is_mem;
    l1_add = uop1.op == OP_ADD;
    l1_mul = uop1.op == OP_MUL;
    l1_mem = uop1.is_mem;

    disp0 = !reset && iq_count >= 1 && uop0.valid && rob_free >= 1 &&
            (!l0_add || add_free >= 1) &&
            (!l0_mul || mul_free >= 1) &&
            (!l0_mem || lsq_free >= 1);

    disp1 = disp0 && iq_count >= 2 && uop1.valid && rob_free >= 2 &&
            (!l1_add || add_free >= 1 + int'(l0_add)) &&
            (!l1_mul || mul_free >= 1 + int'(l0_mul)) &&
            (!l1_mem || lsq_free >= 1 + int'(l0_mem));

    dispatch_count = {1'b0, disp0} + {1'b0, disp1};
  end

  // ---------------------------------------------------------------
  // Retirement and memory write outputs
  // ---------------------------------------------------------------
  assign retire_valid    = {commit1.valid, commit0.valid};
  assign retire_rd[0]    = commit0.writes_rd ? commit0.rd : '0;
  assign retire_rd[1]    = commit1.writes_rd ? commit1.rd : '0;
  assign retire_value[0] = commit0.value;
  assign retire_value[1] = commit1.value;
  assign mem_write_valid = mem_write;

  // ---------------------------------------------------------------
  // Done and cycle counter
  // ---------------------------------------------------------------
  logic [31:0] cycle_count;

  assign done = iq_count == '0 && rob_count == '0 && add_count == '0 && mul_count == '0 &&
                lsq_count == '0 && !add_busy && !mul_busy && !lsu_busy &&
                !store_ready_valid;

  always_ff @(posedge clk) begin
    if (reset)      cycle_count <= '0;
    else if (!done) cycle_count <= cycle_count + 32'd1;
  end

endmodule
