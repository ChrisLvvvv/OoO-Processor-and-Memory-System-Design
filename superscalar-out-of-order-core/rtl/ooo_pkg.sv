// Shared parameters and types for the two-wide out-of-order core.
package ooo_pkg;

  localparam int XLEN        = 32;
  localparam int REG_COUNT   = 32;
  localparam int REG_IDX_W   = 5;
  localparam int IQ_DEPTH    = 16;
  localparam int IQ_COUNT_W  = 5;
  localparam int ROB_DEPTH   = 8;
  localparam int ROB_TAG_W   = 3;
  localparam int ROB_COUNT_W = 4;
  localparam int RS_DEPTH    = 4;
  localparam int RS_IDX_W    = 2;
  localparam int RS_COUNT_W  = 3;
  localparam int LSQ_DEPTH   = 4;
  localparam int LSQ_IDX_W   = 2;
  localparam int LSQ_COUNT_W = 3;
  localparam int ADD_LAT     = 4;
  localparam int MUL_LAT     = 6;
  localparam int LSU_LAT     = 2;
  localparam int DMEM_DEPTH  = 64;
  localparam int DMEM_IDX_W  = 6;

  typedef logic [XLEN-1:0]      word_t;
  typedef logic [ROB_TAG_W-1:0] tag_t;
  typedef logic [REG_IDX_W-1:0] reg_t;

  typedef enum logic [2:0] {
    OP_NOP = 3'd0,
    OP_ADD = 3'd1,
    OP_MUL = 3'd2,
    OP_LW  = 3'd3,
    OP_SW  = 3'd4
  } op_t;

  // Decoded micro-op
  typedef struct packed {
    logic  valid;
    op_t   op;
    reg_t  rd;
    reg_t  rs1;
    reg_t  rs2;
    word_t imm;
    logic  writes_rd;
    logic  uses_rs1;
    logic  uses_rs2;
    logic  is_mem;
    logic  is_store;
  } uop_t;

  // Source operand: value when ready, otherwise the producer ROB tag
  typedef struct packed {
    logic  ready;
    word_t value;
    tag_t  tag;
  } operand_t;

  typedef struct packed {
    logic     valid;
    tag_t     rob_tag;
    operand_t j;
    operand_t k;
  } rs_entry_t;

  typedef struct packed {
    logic     valid;
    logic     is_store;
    tag_t     rob_tag;
    word_t    imm;
    operand_t base;
    operand_t data;
  } lsq_entry_t;

  typedef struct packed {
    logic  valid;
    logic  ready;
    op_t   op;
    reg_t  rd;
    logic  writes_rd;
    word_t value;
  } rob_entry_t;

  typedef struct packed {
    logic  valid;
    tag_t  tag;
    word_t value;
  } cdb_t;

  typedef struct packed {
    logic  valid;
    tag_t  tag;
    reg_t  rd;
    logic  writes_rd;
    word_t value;
  } commit_t;

  typedef struct packed {
    logic  valid;
    logic  writes_rd;
    reg_t  rd;
    tag_t  tag;
  } rename_t;

  // Distance from the ROB head; smaller means older.
  function automatic tag_t rob_age(tag_t t, tag_t head);
    return t - head;
  endfunction

  // Capture a CDB broadcast into a waiting operand.
  function automatic operand_t wakeup(operand_t o, cdb_t c);
    operand_t r = o;
    if (!o.ready && c.valid && c.tag == o.tag) begin
      r.ready = 1'b1;
      r.value = c.value;
    end
    return r;
  endfunction

endpackage
