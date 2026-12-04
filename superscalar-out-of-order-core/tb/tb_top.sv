// Self-checking testbench for the two-wide out-of-order core.
//
// Every test runs against a sequential reference model. In addition to the
// final register/memory compare, the monitor checks each cycle:
//   - dispatch, issue, writeback, store write and retire happen exactly once
//     per instruction and in legal order
//   - issued operand values equal the reference operands
//   - retired values and store writes match the reference in program order
//   - structural invariants (occupancy, CDB grant, commit prefix, x0, ...)
//
// Performance counters (IPC, dispatch stalls, CDB contention, FU busy) are
// collected per benchmark and can be appended to a CSV file.
//
// Plusargs: +TEST=<name>|all|directed|bench|random  +SEED=<n>  +NRAND=<n>
//           +RAND_ID=<n>  +VERBOSE  +CSV=<file>
module tb_top;
  import ooo_pkg::*;

  parameter int OPT_STORE_EARLY      = 1;
  parameter int OPT_FAST_STORE_READY = 1;
  parameter int OPT_MUL_PIPELINED    = 1;

  localparam int TIMEOUT = 1000;
  localparam int MAXI    = IQ_DEPTH;
  localparam int NEVER   = -1;

  // ------------------------------------------------------------------
  // DUT
  // ------------------------------------------------------------------
  logic clk = 1'b0;
  logic reset = 1'b1;
  logic iq_preload_we = 0, iq_count_we = 0, reg_preload_we = 0, dmem_preload_we = 0;
  logic [3:0] iq_preload_addr = '0;
  word_t iq_preload_data = '0;
  logic [IQ_COUNT_W-1:0] iq_preload_count = '0;
  reg_t  reg_preload_addr = '0;
  word_t reg_preload_data = '0;
  logic [DMEM_IDX_W-1:0] dmem_preload_addr = '0;
  word_t dmem_preload_data = '0;
  logic [1:0]  retire_valid;
  reg_t [1:0]  retire_rd;
  word_t [1:0] retire_value;
  logic  mem_write_valid;
  word_t mem_write_addr, mem_write_data;
  logic done;

  always #5 clk = ~clk;

  top #(
    .OPT_STORE_EARLY      (OPT_STORE_EARLY),
    .OPT_FAST_STORE_READY (OPT_FAST_STORE_READY),
    .OPT_MUL_PIPELINED    (OPT_MUL_PIPELINED)
  ) dut (.*);

  // ------------------------------------------------------------------
  // Instruction encoders
  // ------------------------------------------------------------------
  function automatic word_t i_nop();
    return 32'h0000_0013;
  endfunction
  function automatic word_t i_add(int rd, int rs1, int rs2);
    return {7'b0000000, 5'(rs2), 5'(rs1), 3'b000, 5'(rd), 7'b0110011};
  endfunction
  function automatic word_t i_mul(int rd, int rs1, int rs2);
    return {7'b0000001, 5'(rs2), 5'(rs1), 3'b000, 5'(rd), 7'b0110011};
  endfunction
  function automatic word_t i_lw(int rd, int imm, int rs1);
    logic [11:0] im = 12'(imm);
    return {im, 5'(rs1), 3'b010, 5'(rd), 7'b0000011};
  endfunction
  function automatic word_t i_sw(int rs2, int imm, int rs1);
    logic [11:0] im = 12'(imm);
    return {im[11:5], 5'(rs2), 5'(rs1), 3'b010, im[4:0], 7'b0100011};
  endfunction

  // ------------------------------------------------------------------
  // Test program and reference model
  // ------------------------------------------------------------------
  word_t prog [MAXI];
  int    n;
  word_t init_regs [REG_COUNT];
  word_t init_mem  [DMEM_DEPTH];

  word_t ref_regs [REG_COUNT];
  word_t ref_mem  [DMEM_DEPTH];
  op_t   r_op   [MAXI];
  int    r_rd   [MAXI];
  logic  r_wr   [MAXI];
  word_t r_a    [MAXI];   // rs1 value (or base)
  word_t r_b    [MAXI];   // rs2 value (or store data)
  word_t r_res  [MAXI];   // result, or store data
  word_t r_addr [MAXI];   // effective address for memory ops

  function automatic word_t sext12(logic [11:0] v);
    return {{20{v[11]}}, v};
  endfunction

  // Independent ISA-level decode/execute, in program order.
  task automatic ref_run();
    word_t w, imm;
    int rd, rs1, rs2;
    for (int r = 0; r < REG_COUNT; r++) ref_regs[r] = init_regs[r];
    ref_regs[0] = '0;
    for (int m = 0; m < DMEM_DEPTH; m++) ref_mem[m] = init_mem[m];
    for (int i = 0; i < n; i++) begin
      w   = prog[i];
      rd  = int'(w[11:7]);
      rs1 = int'(w[19:15]);
      rs2 = int'(w[24:20]);
      r_rd[i] = rd; r_wr[i] = 0; r_a[i] = '0; r_b[i] = '0; r_res[i] = '0; r_addr[i] = '0;
      if (w == 32'h13) begin
        r_op[i] = OP_NOP;
      end else if (w[6:0] == 7'b0110011 && w[14:12] == 0 && w[31:25] == 0) begin
        r_op[i] = OP_ADD;
        r_a[i] = ref_regs[rs1]; r_b[i] = ref_regs[rs2];
        r_res[i] = r_a[i] + r_b[i];
        r_wr[i] = 1;
      end else if (w[6:0] == 7'b0110011 && w[14:12] == 0 && w[31:25] == 1) begin
        r_op[i] = OP_MUL;
        r_a[i] = ref_regs[rs1]; r_b[i] = ref_regs[rs2];
        r_res[i] = word_t'($signed(r_a[i]) * $signed(r_b[i]));
        r_wr[i] = 1;
      end else if (w[6:0] == 7'b0000011 && w[14:12] == 3'b010) begin
        r_op[i] = OP_LW;
        imm = sext12(w[31:20]);
        r_a[i] = ref_regs[rs1];
        r_addr[i] = r_a[i] + imm;
        r_res[i] = ref_mem[r_addr[i][7:2]];
        r_wr[i] = 1;
      end else if (w[6:0] == 7'b0100011 && w[14:12] == 3'b010) begin
        r_op[i] = OP_SW;
        imm = sext12({w[31:25], w[11:7]});
        r_a[i] = ref_regs[rs1]; r_b[i] = ref_regs[rs2];
        r_addr[i] = r_a[i] + imm;
        r_res[i] = r_b[i];
        ref_mem[r_addr[i][7:2]] = r_b[i];
      end else begin
        $fatal(1, "test program contains unsupported instruction %h", w);
      end
      if (r_op[i] inside {OP_LW, OP_SW} && (r_addr[i] > 32'hFC || r_addr[i][1:0] != 0))
        $fatal(1, "test program has illegal address %h at instruction %0d", r_addr[i], i);
      if (r_wr[i] && rd != 0) ref_regs[rd] = r_res[i];
      if (rd == 0) r_wr[i] = 0;
    end
  endtask

  // ------------------------------------------------------------------
  // Event log (edge numbers, edge 1 = first edge after reset release)
  // ------------------------------------------------------------------
  int e_disp [MAXI], e_issue [MAXI], e_cdb [MAXI], e_ready [MAXI], e_wr [MAXI], e_commit [MAXI];
  int tag2idx [ROB_DEPTH];
  int disp_ptr, ret_ptr, st_seen;
  int edge_n;
  int errors, test_errors;
  int total_cycles;
  bit verbose;

  // Per-test observations
  int max_rob_count, max_add_count, max_mul_count, max_lsq_count;
  bit seen_rob_full_stall, seen_add_full_stall, seen_mul_full_stall, seen_lsq_full_stall;
  bit seen_disp [3];
  bit seen_cdb_contention, seen_tag_reuse, seen_rob_wrap, seen_lsq_wrap;
  bit seen_disp_on_cdb;

  `define CHECK(cond, msg) \
    if (!(cond)) begin \
      test_errors++; \
      if (test_errors <= 10) $display("  ERROR @edge %0d: %s", edge_n + 1, msg); \
    end

  task automatic clear_log();
    for (int i = 0; i < MAXI; i++) begin
      e_disp[i] = NEVER; e_issue[i] = NEVER; e_cdb[i] = NEVER;
      e_ready[i] = NEVER; e_wr[i] = NEVER; e_commit[i] = NEVER;
    end
    for (int t = 0; t < ROB_DEPTH; t++) tag2idx[t] = NEVER;
    disp_ptr = 0; ret_ptr = 0; st_seen = 0;
    max_rob_count = 0; max_add_count = 0; max_mul_count = 0; max_lsq_count = 0;
    seen_rob_full_stall = 0; seen_add_full_stall = 0; seen_mul_full_stall = 0; seen_lsq_full_stall = 0;
    seen_disp = '{0, 0, 0};
    seen_cdb_contention = 0; seen_tag_reuse = 0; seen_rob_wrap = 0; seen_lsq_wrap = 0;
    seen_disp_on_cdb = 0;
  endtask

  function automatic int idx_of(tag_t t);
    return tag2idx[t];
  endfunction

  // Record an issue and compare operand values with the reference.
  task automatic log_issue(string unit, tag_t t, word_t a, word_t b, logic check_b, int k);
    int i = idx_of(t);
    `CHECK(i >= 0, $sformatf("%s issued unknown tag %0d", unit, t))
    if (i >= 0) begin
      `CHECK(e_issue[i] == NEVER, $sformatf("instr %0d issued twice", i))
      `CHECK(e_disp[i] != NEVER && e_disp[i] < k, $sformatf("instr %0d issued before/at dispatch", i))
      `CHECK(a == r_a[i], $sformatf("instr %0d %s operand A %h, expected %h", i, unit, a, r_a[i]))
      if (check_b)
        `CHECK(b == r_b[i], $sformatf("instr %0d %s operand B %h, expected %h", i, unit, b, r_b[i]))
      e_issue[i] = k;
    end
  endtask

  // Sample the control decisions that take effect at edge k.
  task automatic sample(int k);
    int i, np, oldest;
    tag_t head;
    head = dut.rob_head;

    // ---- structural invariants ----
    `CHECK(int'(dut.rob_count) <= ROB_DEPTH, "ROB count overflow")
    `CHECK(int'(dut.add_count) <= RS_DEPTH && int'(dut.mul_count) <= RS_DEPTH, "RS count overflow")
    `CHECK(int'(dut.lsq_count) <= LSQ_DEPTH, "LSQ count overflow")
    `CHECK(int'(dut.add_grant) + int'(dut.mul_grant) + int'(dut.lsu_grant) <= 1, "CDB grant not one-hot")
    `CHECK(!dut.commit1.valid || dut.commit0.valid, "non-contiguous commit")
    `CHECK(!dut.disp1 || dut.disp0, "younger lane dispatched alone")
    `CHECK(!dut.rat_valid[0], "x0 renamed")
    `CHECK(dut.arch_regs[0] == 0, "x0 written")
    `CHECK(!dut.add_issue || (dut.add_sel.j.ready && dut.add_sel.k.ready), "ADD issued unready")
    `CHECK(!dut.mul_issue || (dut.mul_sel.j.ready && dut.mul_sel.k.ready), "MUL issued unready")
    `CHECK(!dut.lsq_issue || (dut.lsq_head_entry.base.ready &&
           (!dut.lsq_head_entry.is_store || dut.lsq_head_entry.data.ready)), "LSU issued unready")
    if (OPT_STORE_EARLY == 0 && dut.lsq_issue && dut.lsq_head_entry.is_store)
      `CHECK(dut.lsq_head_entry.rob_tag == dut.rob_head_after_commit, "store issued before ROB head")
    if (dut.iq_count != 0) `CHECK(dut.uop0.valid, "invalid instruction at IQ head")

    // Waiting operands must point at live, not-yet-complete ROB entries.
    for (int s = 0; s < RS_DEPTH; s++) begin
      if (dut.add_rs[s].valid) begin
        if (!dut.add_rs[s].j.ready) `CHECK(dut.rob_entries[dut.add_rs[s].j.tag].valid && !dut.rob_entries[dut.add_rs[s].j.tag].ready, "ADD RS waits on dead tag")
        if (!dut.add_rs[s].k.ready) `CHECK(dut.rob_entries[dut.add_rs[s].k.tag].valid && !dut.rob_entries[dut.add_rs[s].k.tag].ready, "ADD RS waits on dead tag")
      end
      if (dut.mul_rs[s].valid) begin
        if (!dut.mul_rs[s].j.ready) `CHECK(dut.rob_entries[dut.mul_rs[s].j.tag].valid && !dut.rob_entries[dut.mul_rs[s].j.tag].ready, "MUL RS waits on dead tag")
        if (!dut.mul_rs[s].k.ready) `CHECK(dut.rob_entries[dut.mul_rs[s].k.tag].valid && !dut.rob_entries[dut.mul_rs[s].k.tag].ready, "MUL RS waits on dead tag")
      end
    end
    for (int s = 0; s < LSQ_DEPTH; s++) begin
      if (dut.lsq_q[s].valid) begin
        if (!dut.lsq_q[s].base.ready) `CHECK(dut.rob_entries[dut.lsq_q[s].base.tag].valid && !dut.rob_entries[dut.lsq_q[s].base.tag].ready, "LSQ waits on dead tag")
        if (!dut.lsq_q[s].data.ready) `CHECK(dut.rob_entries[dut.lsq_q[s].data.tag].valid && !dut.rob_entries[dut.lsq_q[s].data.tag].ready, "LSQ waits on dead tag")
      end
    end

    // RS select must be the oldest ready entry.
    oldest = 99;
    for (int s = 0; s < RS_DEPTH; s++)
      if (dut.add_rs[s].valid && dut.add_rs[s].j.ready && dut.add_rs[s].k.ready && int'(rob_age(dut.add_rs[s].rob_tag, head)) < oldest)
        oldest = int'(rob_age(dut.add_rs[s].rob_tag, head));
    if (dut.add_issue) `CHECK(int'(rob_age(dut.add_sel.rob_tag, head)) == oldest, "ADD RS did not pick oldest ready")
    oldest = 99;
    for (int s = 0; s < RS_DEPTH; s++)
      if (dut.mul_rs[s].valid && dut.mul_rs[s].j.ready && dut.mul_rs[s].k.ready && int'(rob_age(dut.mul_rs[s].rob_tag, head)) < oldest)
        oldest = int'(rob_age(dut.mul_rs[s].rob_tag, head));
    if (dut.mul_issue) `CHECK(int'(rob_age(dut.mul_sel.rob_tag, head)) == oldest, "MUL RS did not pick oldest ready")

    // CDB must go to the oldest pending result.
    np = int'(dut.add_pend) + int'(dut.mul_pend) + int'(dut.lsu_pend);
    if (np > 0) `CHECK(dut.cdb.valid, "pending result but idle CDB")
    if (np > 1) begin
      seen_cdb_contention = 1;
      if (dut.add_pend) `CHECK(rob_age(dut.cdb.tag, head) <= rob_age(dut.add_tag, head), "CDB not oldest")
      if (dut.mul_pend) `CHECK(rob_age(dut.cdb.tag, head) <= rob_age(dut.mul_tag, head), "CDB not oldest")
      if (dut.lsu_pend) `CHECK(rob_age(dut.cdb.tag, head) <= rob_age(dut.lsu_tag, head), "CDB not oldest")
    end

    // ---- events, using the tag map before this edge's dispatch ----
    if (dut.add_issue) log_issue("ADD", dut.add_sel.rob_tag, dut.add_sel.j.value, dut.add_sel.k.value, 1, k);
    if (dut.mul_issue) log_issue("MUL", dut.mul_sel.rob_tag, dut.mul_sel.j.value, dut.mul_sel.k.value, 1, k);
    if (dut.lsq_issue) begin
      word_t ea = dut.lsq_head_entry.base.value + dut.lsq_head_entry.imm;
      i = idx_of(dut.lsq_head_entry.rob_tag);
      log_issue("LSU", dut.lsq_head_entry.rob_tag, dut.lsq_head_entry.base.value,
                dut.lsq_head_entry.data.value, dut.lsq_head_entry.is_store, k);
      `CHECK(ea <= 32'hFC && ea[1:0] == 0, $sformatf("illegal effective address %h", ea))
      if (i >= 0) `CHECK(ea == r_addr[i], $sformatf("instr %0d address %h, expected %h", i, ea, r_addr[i]))
    end

    if (dut.cdb.valid) begin
      i = idx_of(dut.cdb.tag);
      `CHECK(i >= 0, "CDB unknown tag")
      if (i >= 0) begin
        `CHECK(r_op[i] inside {OP_ADD, OP_MUL, OP_LW}, $sformatf("instr %0d on CDB", i))
        `CHECK(e_cdb[i] == NEVER, $sformatf("instr %0d broadcast twice", i))
        `CHECK(e_issue[i] != NEVER, $sformatf("instr %0d broadcast without issue", i))
        `CHECK(dut.cdb.value == r_res[i], $sformatf("instr %0d CDB value %h, expected %h", i, dut.cdb.value, r_res[i]))
        e_cdb[i] = k;
      end
    end

    if (mem_write_valid) begin
      i = idx_of(dut.u_lsu.tag);
      `CHECK(i >= 0 && r_op[i] == OP_SW, "memory write from non-store")
      if (i >= 0) begin
        `CHECK(e_wr[i] == NEVER, $sformatf("store %0d wrote twice", i))
        `CHECK(mem_write_addr == r_addr[i] && mem_write_data == r_res[i],
               $sformatf("store %0d wrote %h to %h, expected %h to %h", i, mem_write_data,
                         mem_write_addr, r_res[i], r_addr[i]))
        e_wr[i] = k;
      end
    end

    if (dut.store_ready_valid) begin
      i = idx_of(dut.store_ready_tag);
      `CHECK(i >= 0 && r_op[i] == OP_SW, "store-ready for non-store")
      if (i >= 0) begin
        `CHECK(e_ready[i] == NEVER, $sformatf("store %0d ready twice", i))
        e_ready[i] = k;
      end
    end

    // Retirement port: lane order is program order.
    `CHECK(retire_valid != 2'b10, "retire lane 1 without lane 0")
    for (int c = 0; c < 2; c++) begin
      tag_t ct = (c == 0) ? dut.commit0.tag : dut.commit1.tag;
      if (retire_valid[c]) begin
        i = ret_ptr;
        `CHECK(i < n && idx_of(ct) == i, $sformatf("retire out of order: got instr %0d, expected %0d", idx_of(ct), i))
        if (i < n) begin
          `CHECK(e_commit[i] == NEVER, $sformatf("instr %0d retired twice", i))
          `CHECK(retire_rd[c] == (r_wr[i] ? 5'(r_rd[i]) : 5'd0) && (!r_wr[i] || retire_value[c] == r_res[i]),
                 $sformatf("instr %0d retired rd=%0d value=%h, expected rd=%0d value=%h", i,
                           retire_rd[c], retire_value[c], r_wr[i] ? r_rd[i] : 0, r_res[i]))
          e_commit[i] = k;
        end
        ret_ptr++;
      end
    end

    // ---- dispatch (updates the tag map) ----
    if (dut.disp0 && dut.commit0.valid && (dut.tag0 == dut.commit0.tag || dut.tag0 == dut.commit1.tag)) seen_tag_reuse = 1;
    for (int l = 0; l < 2; l++) begin
      logic d = (l == 0) ? dut.disp0 : dut.disp1;
      tag_t t = (l == 0) ? dut.tag0 : dut.tag1;
      if (d) begin
        `CHECK(disp_ptr < n, "dispatched past end of program")
        if (disp_ptr < MAXI) begin
          e_disp[disp_ptr] = k;
          tag2idx[t] = disp_ptr;
        end
        disp_ptr++;
      end
    end
    seen_disp[dut.dispatch_count] = (dut.iq_count != 0) ? 1'b1 : seen_disp[dut.dispatch_count];
    if (dut.cdb.valid && dut.disp0) begin
      for (int l = 0; l < 2; l++) begin
        operand_t o1 = (l == 0) ? dut.l0_src1 : dut.l1_src1;
        operand_t o2 = (l == 0) ? dut.l0_src2 : dut.l1_src2;
        if ((l == 0 || dut.disp1) && ((o1.ready && o1.tag == dut.cdb.tag && dut.rat_valid[(l == 0) ? dut.uop0.rs1 : dut.uop1.rs1]) ||
                                      (o2.ready && o2.tag == dut.cdb.tag && dut.rat_valid[(l == 0) ? dut.uop0.rs2 : dut.uop1.rs2])))
          seen_disp_on_cdb = 1;
      end
    end

    // ---- occupancy observations ----
    if (int'(dut.rob_count) > max_rob_count) max_rob_count = int'(dut.rob_count);
    if (int'(dut.add_count) > max_add_count) max_add_count = int'(dut.add_count);
    if (int'(dut.mul_count) > max_mul_count) max_mul_count = int'(dut.mul_count);
    if (int'(dut.lsq_count) > max_lsq_count) max_lsq_count = int'(dut.lsq_count);
    if (dut.iq_count != 0 && !dut.disp0) begin
      if (int'(dut.rob_count) == ROB_DEPTH) seen_rob_full_stall = 1;
      if (dut.uop0.op == OP_ADD && int'(dut.add_count) == RS_DEPTH) seen_add_full_stall = 1;
      if (dut.uop0.op == OP_MUL && int'(dut.mul_count) == RS_DEPTH) seen_mul_full_stall = 1;
      if (dut.uop0.is_mem && int'(dut.lsq_count) == LSQ_DEPTH) seen_lsq_full_stall = 1;
    end
    if (dut.rob_head == 3'd7 && dut.commit0.valid) seen_rob_wrap = 1;
    if (dut.lsq_head == 2'd3 && dut.lsq_issue) seen_lsq_wrap = 1;

    // ---- performance counters ----
    st_cycles++;
    if (dut.iq_count != 0 && !dut.disp0) begin
      if (dut.rob_free < 1)                         st_rob_stall++;
      if (dut.uop0.op == OP_ADD && dut.add_free < 1) st_add_stall++;
      if (dut.uop0.op == OP_MUL && dut.mul_free < 1) st_mul_stall++;
      if (dut.uop0.is_mem && dut.lsq_free < 1)       st_lsq_stall++;
    end
    if (np > 1)       st_cdb_contention++;
    if (dut.add_busy) st_add_busy++;
    if (dut.mul_busy) st_mul_busy++;
    if (dut.lsu_busy) st_lsu_busy++;
  endtask

  // ------------------------------------------------------------------
  // Performance statistics (testbench only)
  // ------------------------------------------------------------------
  int st_instrs, st_cycles, st_rob_stall, st_add_stall, st_mul_stall, st_lsq_stall;
  int st_cdb_contention, st_add_busy, st_mul_busy, st_lsu_busy;
  int csv_fd;

  task automatic stats_reset();
    st_instrs = 0; st_cycles = 0; st_rob_stall = 0; st_add_stall = 0; st_mul_stall = 0;
    st_lsq_stall = 0; st_cdb_contention = 0; st_add_busy = 0; st_mul_busy = 0; st_lsu_busy = 0;
  endtask

  function automatic real pct(int a, int b);
    return (b == 0) ? 0.0 : 100.0 * real'(a) / real'(b);
  endfunction

  task automatic stats_report(string name);
    real ipc = (st_cycles == 0) ? 0.0 : real'(st_instrs) / real'(st_cycles);
    $display("STATS %-16s instrs=%0d cycles=%0d IPC=%.3f stalls: rob=%0d add_rs=%0d mul_rs=%0d lsq=%0d  cdb_contention=%0d  busy: add=%.1f%% mul=%.1f%% lsu=%.1f%%",
             name, st_instrs, st_cycles, ipc, st_rob_stall, st_add_stall, st_mul_stall, st_lsq_stall,
             st_cdb_contention, pct(st_add_busy, st_cycles), pct(st_mul_busy, st_cycles),
             pct(st_lsu_busy, st_cycles));
    if (csv_fd != 0)
      $fdisplay(csv_fd, "%0d%0d%0d,%0d,%0d,%0d,%s,%0d,%0d,%.3f,%0d,%0d,%0d,%0d,%0d,%.1f,%.1f,%.1f",
                OPT_STORE_EARLY, OPT_FAST_STORE_READY, OPT_MUL_PIPELINED,
                OPT_STORE_EARLY, OPT_FAST_STORE_READY, OPT_MUL_PIPELINED, name,
                st_instrs, st_cycles, ipc, st_rob_stall, st_add_stall, st_mul_stall, st_lsq_stall,
                st_cdb_contention, pct(st_add_busy, st_cycles), pct(st_mul_busy, st_cycles),
                pct(st_lsu_busy, st_cycles));
  endtask

  // ------------------------------------------------------------------
  // Run one program
  // ------------------------------------------------------------------
  task automatic preload_and_reset();
    reset = 1'b1;
    @(negedge clk);
    for (int i = 0; i < DMEM_DEPTH; i++) begin
      dmem_preload_we = 1; dmem_preload_addr = DMEM_IDX_W'(i); dmem_preload_data = init_mem[i];
      reg_preload_we  = (i < REG_COUNT); reg_preload_addr = reg_t'(i % REG_COUNT);
      reg_preload_data = init_regs[i % REG_COUNT];
      iq_preload_we   = (i < IQ_DEPTH); iq_preload_addr = 4'(i % IQ_DEPTH);
      iq_preload_data = (i < n) ? prog[i % MAXI] : '0;
      @(negedge clk);
    end
    dmem_preload_we = 0; reg_preload_we = 0; iq_preload_we = 0;
    iq_count_we = 1; iq_preload_count = IQ_COUNT_W'(n);
    @(negedge clk);
    iq_count_we = 0;
    @(negedge clk);
  endtask

  task automatic run_program(string name);
    ref_run();
    clear_log();
    test_errors = 0;
    preload_and_reset();
    reset = 1'b0;
    edge_n = 0;
    #1;
    while (1) begin
      if (dut.done) break;
      if (edge_n >= TIMEOUT) begin
        `CHECK(0, "timeout")
        break;
      end
      sample(edge_n + 1);
      @(posedge clk);
      edge_n++;
      @(negedge clk);
    end

    // ---- end-of-program checks ----
    `CHECK(disp_ptr == n, $sformatf("dispatched %0d of %0d", disp_ptr, n))
    `CHECK(ret_ptr == n, $sformatf("retired %0d of %0d", ret_ptr, n))
    `CHECK(dut.cycle_count == 32'(edge_n), "cycle_count mismatch")
    for (int i = 0; i < n; i++) begin
      int ready;
      case (r_op[i])
        OP_NOP: begin
          `CHECK(e_issue[i] == NEVER && e_cdb[i] == NEVER, $sformatf("NOP %0d used an FU", i))
          ready = e_disp[i];
        end
        OP_ADD, OP_MUL, OP_LW: begin
          int lat = (r_op[i] == OP_ADD) ? ADD_LAT : (r_op[i] == OP_MUL) ? MUL_LAT : LSU_LAT;
          `CHECK(e_cdb[i] != NEVER && e_cdb[i] - e_issue[i] >= lat,
                 $sformatf("instr %0d latency %0d < %0d", i, e_cdb[i] - e_issue[i], lat))
          ready = e_cdb[i];
        end
        OP_SW: begin
          `CHECK(e_wr[i] == e_issue[i] + 1, $sformatf("store %0d write not on 2nd LSU cycle", i))
          `CHECK(e_ready[i] == e_wr[i] + (OPT_FAST_STORE_READY != 0 ? 0 : 1),
                 $sformatf("store %0d ready at %0d, write at %0d", i, e_ready[i], e_wr[i]))
          ready = e_ready[i];
        end
        default: ready = NEVER;
      endcase
      `CHECK(e_commit[i] > ready, $sformatf("instr %0d retired at %0d, ready at %0d", i, e_commit[i], ready))
      if (i > 0) `CHECK(e_disp[i] >= e_disp[i-1], "out-of-order dispatch")
    end
    for (int r = 0; r < REG_COUNT; r++)
      `CHECK(dut.arch_regs[r] == ref_regs[r], $sformatf("x%0d = %h, expected %h", r, dut.arch_regs[r], ref_regs[r]))
    for (int m = 0; m < DMEM_DEPTH; m++)
      `CHECK(dut.u_lsu.dmem[m] == ref_mem[m], $sformatf("mem[%0d] = %h, expected %h", m, dut.u_lsu.dmem[m], ref_mem[m]))
    `CHECK(dut.rob_count == 0 && dut.add_count == 0 && dut.mul_count == 0 && dut.lsq_count == 0 &&
           !dut.add_busy && !dut.mul_busy && !dut.lsu_busy, "not drained")

    total_cycles += edge_n;
    st_instrs += n;
    if (verbose) dump_timeline();
  endtask

  task automatic dump_timeline();
    $display("  idx  instr     disp issue  cdb  wr rdy commit");
    for (int i = 0; i < n; i++)
      $display("  %3d  %h %4d %5d %4d %3d %3d %6d", i, prog[i], e_disp[i], e_issue[i], e_cdb[i],
               e_wr[i], e_ready[i], e_commit[i]);
  endtask

  task automatic finish_test(string name);
    if (test_errors == 0) $display("PASS  %s  (%0d cycles)", name, edge_n);
    else begin
      $display("FAIL  %s  (%0d errors)", name, test_errors);
      dump_timeline();
    end
    errors += test_errors;
  endtask

  // ------------------------------------------------------------------
  // Program setup helpers
  // ------------------------------------------------------------------
  task automatic init_state();
    n = 0;
    for (int i = 0; i < MAXI; i++) prog[i] = i_nop();
    init_regs[0] = '0;
    for (int r = 1; r < REG_COUNT; r++) init_regs[r] = word_t'(r);
    for (int m = 0; m < DMEM_DEPTH; m++) init_mem[m] = 32'h1000_0000 + word_t'(m);
  endtask

  task automatic emit(word_t w);
    prog[n] = w;
    n++;
  endtask

  // ------------------------------------------------------------------
  // Directed tests
  // ------------------------------------------------------------------
  `define EXPECT(cond, msg) `CHECK(cond, msg)

  task automatic t_reset_empty();
    init_state();
    run_program("reset_empty");
    `EXPECT(edge_n == 0 && dut.done, "empty program did not drain immediately")
  endtask

  task automatic t_add_latency();
    init_state();
    init_regs[1] = 7; init_regs[2] = 9;
    emit(i_add(3, 1, 2));
    run_program("add_latency");
    `EXPECT(e_disp[0] == 1 && e_issue[0] == 2, "ADD dispatch/issue timing")
    `EXPECT(e_cdb[0] - e_issue[0] == ADD_LAT, "ADD not exactly 4 cycles")
    `EXPECT(e_commit[0] == e_cdb[0] + 1, "ADD commit timing")
    `EXPECT(dut.arch_regs[3] == 16, "7 + 9 != 16")
  endtask

  task automatic t_mul_latency();
    init_state();
    init_regs[1] = 5; init_regs[2] = -3;
    emit(i_mul(3, 1, 2));
    run_program("mul_latency");
    `EXPECT(e_cdb[0] - e_issue[0] == MUL_LAT, "MUL not exactly 6 cycles")
    `EXPECT(dut.arch_regs[3] == 32'hffff_fff1, "5 * -3 wrong")
  endtask

  task automatic t_nop();
    init_state();
    emit(i_nop()); emit(i_add(3, 1, 2)); emit(i_nop());
    run_program("nop");
    `EXPECT(e_commit[0] == e_disp[0] + 1, "leading NOP should retire right after allocation")
    `EXPECT(e_commit[2] >= e_commit[1], "NOP retired before older ADD")
  endtask

  task automatic t_lw_latency();
    init_state();
    init_regs[1] = 8;
    emit(i_lw(3, 4, 1));
    run_program("lw_latency");
    `EXPECT(e_cdb[0] - e_issue[0] == LSU_LAT, "LW not exactly 2 cycles")
    `EXPECT(dut.arch_regs[3] == init_mem[3], "LW data")
  endtask

  task automatic t_sw_timing();
    init_state();
    init_regs[1] = 16; init_regs[2] = 32'hdead_beef;
    emit(i_sw(2, 4, 1));
    run_program("sw_timing");
    `EXPECT(e_wr[0] == e_issue[0] + 1, "SW write not on 2nd cycle")
    `EXPECT(e_commit[0] == e_ready[0] + 1, "SW retire timing")
    `EXPECT(dut.u_lsu.dmem[5] == 32'hdead_beef, "SW data")
  endtask

  task automatic t_two_wide_dispatch();
    init_state();
    emit(i_add(3, 1, 2)); emit(i_mul(4, 1, 2));
    run_program("two_wide_dispatch");
    `EXPECT(e_disp[0] == 1 && e_disp[1] == 1, "pair not dispatched together")
  endtask

  task automatic t_older_blocked();
    init_state();
    emit(i_mul(1, 2, 3));
    for (int i = 0; i < 4; i++) emit(i_add(4 + i, 1, 1));   // fill ADD RS
    emit(i_add(8, 2, 3));                                   // blocked: ADD RS full
    emit(i_lw(9, 0, 0));                                    // could go, must not
    run_program("older_blocked");
    `EXPECT(seen_add_full_stall, "ADD RS never full")
    `EXPECT(e_disp[5] > 3, "blocked ADD dispatched early")
    `EXPECT(e_disp[6] >= e_disp[5], "younger lane bypassed blocked older lane")
  endtask

  task automatic t_intra_pair_raw();
    init_state();
    emit(i_add(3, 1, 2)); emit(i_add(4, 3, 1));
    run_program("intra_pair_raw");
    `EXPECT(e_disp[0] == e_disp[1], "pair not dispatched together")
    `EXPECT(e_issue[1] > e_cdb[0], "consumer issued before producer result")
  endtask

  task automatic t_intra_pair_waw();
    init_state();
    emit(i_add(5, 1, 2)); emit(i_mul(5, 3, 4));   // same rd, younger is slower
    emit(i_add(6, 5, 0));
    run_program("intra_pair_waw");
    `EXPECT(e_disp[0] == e_disp[1], "pair not dispatched together")
    `EXPECT(e_commit[0] < e_commit[1], "ADD should retire before MUL")
    `EXPECT(dut.arch_regs[5] == 12, "younger writer lost")
  endtask

  task automatic t_war();
    init_state();
    emit(i_mul(1, 2, 3));
    emit(i_add(3, 1, 4));         // reads x4 (old value), waits on x1
    emit(i_add(4, 5, 6));         // younger writer of x4
    run_program("war");
    `EXPECT(e_cdb[2] < e_issue[1], "younger writer should finish before older reader issues")
  endtask

  task automatic t_full_rob();
    init_state();
    emit(i_mul(1, 2, 3));
    for (int i = 0; i < 9; i++) emit(i_nop());
    emit(i_add(4, 1, 1));
    run_program("full_rob");
    `EXPECT(max_rob_count == ROB_DEPTH && seen_rob_full_stall, "ROB never full/stalled")
  endtask

  task automatic t_full_add_rs();
    init_state();
    emit(i_mul(1, 2, 3));
    for (int i = 0; i < 5; i++) emit(i_add(4 + i, 1, 1));
    run_program("full_add_rs");
    `EXPECT(max_add_count == RS_DEPTH && seen_add_full_stall, "ADD RS never full/stalled")
  endtask

  task automatic t_full_mul_rs();
    init_state();
    emit(i_lw(1, 0, 0));
    for (int i = 0; i < 5; i++) emit(i_mul(4 + i, 1, 2));
    run_program("full_mul_rs");
    `EXPECT(max_mul_count == RS_DEPTH && seen_mul_full_stall, "MUL RS never full/stalled")
  endtask

  task automatic t_full_lsq();
    init_state();
    init_regs[2] = 2; init_regs[3] = 4;
    emit(i_mul(1, 2, 3));                    // x1 = 8
    for (int i = 0; i < 5; i++) emit(i_lw(4 + i, 4 * i, 1));
    run_program("full_lsq");
    `EXPECT(max_lsq_count == LSQ_DEPTH && seen_lsq_full_stall, "LSQ never full/stalled")
  endtask

  task automatic t_cdb_contention();
    init_state();
    emit(i_mul(1, 2, 3)); emit(i_lw(4, 0, 0));
    emit(i_nop()); emit(i_nop());
    emit(i_add(5, 6, 7));
    run_program("cdb_contention");
    `EXPECT(seen_cdb_contention, "no CDB contention observed")
    `EXPECT(e_cdb[0] < e_cdb[4], "older MUL should win the CDB")
  endtask

  task automatic t_add_oldest_first();
    init_state();
    emit(i_add(1, 2, 3));          // occupies the adder
    emit(i_add(4, 2, 2));          // older waiting
    emit(i_add(5, 3, 3));          // younger waiting
    run_program("add_oldest_first");
    `EXPECT(e_issue[1] < e_issue[2], "ADD RS not oldest-first")
  endtask

  task automatic t_mul_oldest_first();
    init_state();
    emit(i_lw(1, 0, 0));
    emit(i_mul(4, 1, 2));          // older, waits for load
    emit(i_mul(5, 2, 3));          // younger, ready
    emit(i_mul(6, 1, 3));          // waits for load
    emit(i_mul(7, 3, 3));          // ready
    run_program("mul_oldest_first");
    `EXPECT(e_issue[2] < e_issue[4], "MUL RS not oldest-first among ready")
    `EXPECT(e_issue[1] < e_issue[3], "MUL RS not oldest-first among woken")
  endtask

  task automatic t_lsq_fifo();
    init_state();
    init_regs[2] = 2; init_regs[3] = 4;
    emit(i_mul(1, 2, 3));          // x1 = 8 (slow)
    emit(i_lw(4, 0, 1));           // blocked on x1
    emit(i_lw(5, 4, 0));           // ready, must not bypass
    run_program("lsq_fifo");
    `EXPECT(e_issue[2] > e_issue[1], "younger load bypassed LSQ head")
  endtask

  task automatic t_store_then_load();
    init_state();
    init_regs[5] = 32'h1234_5678;
    emit(i_sw(5, 16, 0)); emit(i_lw(6, 16, 0));
    run_program("store_then_load");
    `EXPECT(e_issue[1] > e_wr[0], "load issued before store write")
    `EXPECT(dut.arch_regs[6] == 32'h1234_5678, "load did not see stored value")
  endtask

  task automatic t_iq_shifts();
    init_state();
    emit(i_add(1, 2, 3)); emit(i_add(4, 5, 6));     // 2
    emit(i_add(7, 1, 1)); emit(i_add(8, 1, 1));
    emit(i_add(9, 1, 1)); emit(i_add(10, 1, 1));
    emit(i_add(11, 1, 1));                          // RS full -> 0, then 1
    run_program("iq_shifts");
    `EXPECT(seen_disp[0] && seen_disp[1] && seen_disp[2], "did not see 0/1/2 dispatch")
  endtask

  task automatic t_rob_head_blocking();
    init_state();
    emit(i_mul(1, 2, 3)); emit(i_add(4, 5, 6));
    run_program("rob_head_blocking");
    `EXPECT(e_cdb[1] < e_cdb[0], "ADD should complete first")
    `EXPECT(e_commit[1] >= e_commit[0], "ADD retired before older MUL")
  endtask

  task automatic t_mixed_drain();
    init_state();
    init_regs[10] = 32; init_regs[11] = -5;
    emit(i_lw(1, 0, 10));  emit(i_mul(2, 1, 11));
    emit(i_add(3, 2, 1));  emit(i_sw(3, 4, 10));
    emit(i_lw(4, 4, 10));  emit(i_add(5, 4, 4));
    emit(i_nop());         emit(i_mul(6, 5, 2));
    emit(i_sw(6, -8, 10)); emit(i_add(7, 6, 3));
    emit(i_lw(8, -8, 10)); emit(i_add(1, 8, 7));
    emit(i_mul(9, 1, 1));  emit(i_sw(9, 0, 0));
    emit(i_nop());         emit(i_add(12, 9, 11));
    run_program("mixed_drain");
  endtask

  // ---- additional correctness gates ----

  task automatic t_dispatch_on_cdb();
    init_state();
    emit(i_lw(1, 0, 0)); emit(i_nop());
    emit(i_nop()); emit(i_nop());
    emit(i_nop()); emit(i_nop());
    emit(i_add(2, 1, 1));
    run_program("dispatch_on_cdb");
    `EXPECT(e_disp[6] == e_cdb[0], "consumer dispatch did not coincide with producer CDB")
    `EXPECT(seen_disp_on_cdb, "consumer did not capture the CDB value")
  endtask

  task automatic t_ready_in_rob();
    init_state();
    emit(i_mul(1, 2, 3)); emit(i_mul(4, 2, 3));
    emit(i_lw(5, 0, 0));
    for (int i = 0; i < 5; i++) emit(i_nop());
    emit(i_add(6, 5, 5));
    run_program("ready_in_rob");
    `EXPECT(e_disp[8] > e_cdb[2] && e_disp[8] <= e_commit[2],
            "consumer not dispatched while producer complete but unretired")
  endtask

  task automatic t_tag_reuse();
    init_state();
    emit(i_mul(1, 2, 3));
    for (int i = 0; i < 7; i++) emit(i_nop());
    emit(i_add(1, 4, 5)); emit(i_add(6, 1, 1));    // reuse tags 0/1 on the commit edge
    run_program("tag_reuse");
    `EXPECT(seen_tag_reuse, "no same-edge commit and tag reuse")
    `EXPECT(e_disp[8] == e_disp[9], "pair not dispatched together")
  endtask

  task automatic t_wraparound();
    init_state();
    for (int i = 0; i < 4; i++) begin
      emit(i_lw(1 + i, 4 * i, 0));
      emit(i_sw(1 + i, 64 + 4 * i, 0));
      emit(i_mul(10 + i, 1 + i, 1 + i));
      if (i < 2) emit(i_add(20 + i, 10 + i, 1));
    end
    run_program("wraparound");
    `EXPECT(seen_rob_wrap && seen_lsq_wrap, "pointers did not wrap")
  endtask

  task automatic t_fu_turnover();
    init_state();
    emit(i_add(1, 2, 3)); emit(i_add(4, 5, 6));
    run_program("fu_turnover");
    `EXPECT(e_issue[1] == e_cdb[0], "adder did not turn over on grant edge")
  endtask

  task automatic t_store_pulse_reuse();
    init_state();
    init_regs[5] = 32'hcafe_f00d;
    emit(i_sw(5, 16, 0)); emit(i_lw(6, 16, 0));
    emit(i_sw(6, 20, 0)); emit(i_lw(7, 20, 0));
    run_program("store_pulse_reuse");
    `EXPECT(e_issue[1] == e_wr[0] + 1, "load did not reuse LSU right after store")
    `EXPECT(dut.arch_regs[7] == 32'hcafe_f00d, "store/load chain")
  endtask

  task automatic t_x0_and_edges();
    init_state();
    init_regs[1] = 32'h7fff_ffff; init_regs[2] = 1;
    init_regs[3] = -7;            init_regs[4] = 32'h8000_0000;
    init_regs[5] = 64;
    emit(i_add(0, 1, 2));         // x0 target: executes, no write
    emit(i_add(6, 1, 2));         // overflow
    emit(i_mul(7, 3, 3));         // (-7)*(-7)
    emit(i_mul(8, 4, 3));         // low bits of large product
    emit(i_mul(9, 1, 1));
    emit(i_lw(10, -4, 5));        // negative immediate
    emit(i_sw(3, -64, 5));        // negative immediate, address 0
    emit(i_add(11, 0, 0));
    emit(i_lw(0, 0, 0));          // x0 load
    emit(i_add(12, 0, 3));
    run_program("x0_and_edges");
  endtask

  task automatic t_waw_raw_chains();
    init_state();
    for (int i = 0; i < 16; i++) begin
      if (i % 3 == 2) emit(i_mul(1, 1, 2));
      else            emit(i_add(1, 1, 1));
    end
    run_program("waw_raw_chains");
  endtask

  // ------------------------------------------------------------------
  // Microbenchmarks (16 instructions each, checked like every other test)
  // ------------------------------------------------------------------
  task automatic b_mul_throughput();
    init_state();
    for (int i = 0; i < 16; i++) emit(i_mul(1 + i, 20, 21));
  endtask

  task automatic b_add_raw_chain();
    init_state();
    for (int i = 0; i < 16; i++) emit(i_add(1, 1, 2));
  endtask

  // A store behind a long MUL, with loads and adds behind the store.
  task automatic b_store_blocked();
    init_state();
    for (int i = 0; i < 4; i++) begin
      emit(i_mul(10 + i, 20, 21));
      emit(i_sw(22, 4 * i, 0));
      emit(i_lw(1 + i, 64 + 4 * i, 0));
      emit(i_add(5 + i, 1 + i, 22));
    end
  endtask

  // Independent ADD/MUL/LW that finish close together.
  task automatic b_cdb_pressure();
    init_state();
    for (int i = 0; i < 4; i++) begin
      emit(i_mul(1 + i, 20, 21));
      emit(i_add(5 + i, 20, 21));
      emit(i_lw(9 + i, 4 * i, 0));
      emit(i_lw(13 + i, 16 + 4 * i, 0));
    end
  endtask

  task automatic b_mixed_workload();
    init_state();
    init_regs[10] = 32; init_regs[11] = -5;
    emit(i_lw(1, 0, 10));  emit(i_mul(2, 1, 11));
    emit(i_add(3, 20, 21)); emit(i_sw(3, 4, 10));
    emit(i_lw(4, 8, 10));  emit(i_mul(5, 20, 4));
    emit(i_add(6, 3, 4));  emit(i_sw(6, 12, 10));
    emit(i_mul(7, 21, 22)); emit(i_lw(8, -8, 10));
    emit(i_add(9, 8, 7));  emit(i_sw(9, 16, 10));
    emit(i_mul(12, 2, 5)); emit(i_lw(13, 20, 10));
    emit(i_add(14, 13, 12)); emit(i_sw(14, 24, 10));
  endtask

  `define BENCH(b) \
    if (test == "all" || test == "bench" || test == `"b`") begin \
      stats_reset(); b_``b(); run_program(`"b`"); finish_test(`"b`"); stats_report(`"b`"); ran++; \
    end

  // ------------------------------------------------------------------
  // Random legal programs
  // ------------------------------------------------------------------
  logic [31:0] rng;

  function automatic logic [31:0] next_rand();
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return rng;
  endfunction

  function automatic int rand_range(int lo, int hi);
    return lo + int'(next_rand() % 32'(hi - lo + 1));
  endfunction

  function automatic word_t rand_value();
    case (rand_range(0, 3))
      0:       return word_t'(rand_range(0, 63)) << 2;   // aligned address
      1:       return word_t'(rand_range(-8, 8));
      default: return next_rand();
    endcase
  endfunction

  // Builds a random program using a shadow register file so every memory
  // access is legal. A small register pool makes dependency chains common.
  task automatic gen_random(int id, int seed);
    word_t sregs [REG_COUNT];
    int pool, rd, rs1, rs2, kind, addr, imm, cands [REG_COUNT], nc;
    rng = 32'(seed) * 32'h9E37_79B9 ^ 32'(id) * 32'h85EB_CA6B ^ 32'h1234_5678;
    if (rng == 0) rng = 32'h1;
    for (int i = 0; i < 4; i++) void'(next_rand());

    init_regs[0] = '0;
    for (int r = 1; r < REG_COUNT; r++) init_regs[r] = rand_value();
    for (int m = 0; m < DMEM_DEPTH; m++) init_mem[m] = rand_value();
    for (int r = 0; r < REG_COUNT; r++) sregs[r] = init_regs[r];

    n = rand_range(0, MAXI);
    pool = rand_range(3, 12);
    for (int i = 0; i < MAXI; i++) prog[i] = i_nop();
    for (int i = 0; i < n; i++) begin
      kind = rand_range(0, 9);
      rd  = rand_range(0, pool);
      rs1 = rand_range(0, pool);
      rs2 = rand_range(0, pool);
      if (kind <= 2) begin
        prog[i] = i_add(rd, rs1, rs2);
        if (rd != 0) sregs[rd] = sregs[rs1] + sregs[rs2];
      end else if (kind <= 4) begin
        prog[i] = i_mul(rd, rs1, rs2);
        if (rd != 0) sregs[rd] = word_t'($signed(sregs[rs1]) * $signed(sregs[rs2]));
      end else if (kind <= 8) begin
        // pick a base register that can reach a random aligned address
        addr = rand_range(0, 63) * 4;
        nc = 0;
        for (int r = 0; r <= pool; r++)
          if ($signed(32'(addr) - sregs[r]) >= -2048 && $signed(32'(addr) - sregs[r]) <= 2047) begin
            cands[nc] = r; nc++;
          end
        rs1 = cands[rand_range(0, nc - 1)];
        imm = int'($signed(32'(addr) - sregs[rs1]));
        if (kind <= 6) begin
          prog[i] = i_lw(rd, imm, rs1);
        end else begin
          prog[i] = i_sw(rs2, imm, rs1);
        end
      end else begin
        prog[i] = i_nop();
      end
      // Update the shadow register file with the reference model.
      begin
        int save_n = n;
        n = i + 1;
        ref_run();
        for (int r = 0; r < REG_COUNT; r++) sregs[r] = ref_regs[r];
        n = save_n;
      end
    end
  endtask

  // ------------------------------------------------------------------
  // Main
  // ------------------------------------------------------------------
  `define RUN(t) \
    if (test == "all" || test == "directed" || test == `"t`") begin \
      t_``t(); finish_test(`"t`"); ran++; \
    end

  initial begin
    string test;
    int seed, nrand, rand_id, ran;
    if (!$value$plusargs("TEST=%s", test)) test = "all";
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    if (!$value$plusargs("NRAND=%d", nrand)) nrand = 1000;
    if (!$value$plusargs("RAND_ID=%d", rand_id)) rand_id = -1;
    verbose = $test$plusargs("VERBOSE");
    csv_fd = 0;
    begin
      string csv;
      if ($value$plusargs("CSV=%s", csv)) begin
        csv_fd = $fopen(csv, "a");
        if (csv_fd == 0) $fatal(1, "cannot open %s", csv);
      end
    end
    errors = 0; ran = 0; total_cycles = 0;

    $display("Config: STORE_EARLY=%0d FAST_STORE_READY=%0d MUL_PIPELINED=%0d",
             OPT_STORE_EARLY, OPT_FAST_STORE_READY, OPT_MUL_PIPELINED);

    `RUN(reset_empty)
    `RUN(add_latency)
    `RUN(mul_latency)
    `RUN(nop)
    `RUN(lw_latency)
    `RUN(sw_timing)
    `RUN(two_wide_dispatch)
    `RUN(older_blocked)
    `RUN(intra_pair_raw)
    `RUN(intra_pair_waw)
    `RUN(war)
    `RUN(full_rob)
    `RUN(full_add_rs)
    `RUN(full_mul_rs)
    `RUN(full_lsq)
    `RUN(cdb_contention)
    `RUN(add_oldest_first)
    `RUN(mul_oldest_first)
    `RUN(lsq_fifo)
    `RUN(store_then_load)
    `RUN(iq_shifts)
    `RUN(rob_head_blocking)
    `RUN(mixed_drain)
    `RUN(dispatch_on_cdb)
    `RUN(ready_in_rob)
    `RUN(tag_reuse)
    `RUN(wraparound)
    `RUN(fu_turnover)
    `RUN(store_pulse_reuse)
    `RUN(x0_and_edges)
    `RUN(waw_raw_chains)

    `BENCH(mul_throughput)
    `BENCH(add_raw_chain)
    `BENCH(store_blocked)
    `BENCH(cdb_pressure)
    `BENCH(mixed_workload)

    if (test == "all" || test == "random") begin
      int rand_cycles, rand_fail, lo, hi;
      rand_cycles = 0;
      rand_fail   = 0;
      lo = (rand_id >= 0) ? rand_id : 0;
      hi = (rand_id >= 0) ? rand_id : nrand - 1;
      stats_reset();
      for (int id = lo; id <= hi; id++) begin
        gen_random(id, seed);
        run_program("random");
        rand_cycles += edge_n;
        if (test_errors != 0) begin
          rand_fail++;
          $display("FAIL  random seed=%0d id=%0d (%0d errors)", seed, id, test_errors);
          dump_timeline();
        end
        errors += test_errors;
        ran++;
      end
      $display("%s  random: %0d programs, seed %0d, %0d failed, %0d total cycles",
               rand_fail == 0 ? "PASS" : "FAIL", hi - lo + 1, seed, rand_fail, rand_cycles);
      stats_report("random");
    end

    if (ran == 0) $fatal(1, "unknown test '%s'", test);
    if (csv_fd != 0) $fclose(csv_fd);
    if (errors != 0) $fatal(1, "TESTS FAILED (%0d errors)", errors);
    $display("ALL TESTS PASSED (%0d runs)", ran);
    $finish;
  end

endmodule
