// Combinational decoder for the five supported instructions.
module decoder
  import ooo_pkg::*;
(
  input  word_t instr,
  output uop_t  uop
);
  logic [6:0] opcode;
  logic [2:0] funct3;
  logic [6:0] funct7;

  assign opcode = instr[6:0];
  assign funct3 = instr[14:12];
  assign funct7 = instr[31:25];

  always_comb begin
    uop       = '0;
    uop.rd    = instr[11:7];
    uop.rs1   = instr[19:15];
    uop.rs2   = instr[24:20];

    if (instr == 32'h0000_0013) begin
      uop.valid = 1'b1;
      uop.op    = OP_NOP;
    end else if (opcode == 7'b0110011 && funct3 == 3'b000 && funct7 == 7'b0000000) begin
      uop.valid    = 1'b1;
      uop.op       = OP_ADD;
      uop.uses_rs1 = 1'b1;
      uop.uses_rs2 = 1'b1;
    end else if (opcode == 7'b0110011 && funct3 == 3'b000 && funct7 == 7'b0000001) begin
      uop.valid    = 1'b1;
      uop.op       = OP_MUL;
      uop.uses_rs1 = 1'b1;
      uop.uses_rs2 = 1'b1;
    end else if (opcode == 7'b0000011 && funct3 == 3'b010) begin
      uop.valid    = 1'b1;
      uop.op       = OP_LW;
      uop.uses_rs1 = 1'b1;
      uop.is_mem   = 1'b1;
      uop.imm      = {{20{instr[31]}}, instr[31:20]};
    end else if (opcode == 7'b0100011 && funct3 == 3'b010) begin
      uop.valid    = 1'b1;
      uop.op       = OP_SW;
      uop.uses_rs1 = 1'b1;
      uop.uses_rs2 = 1'b1;
      uop.is_mem   = 1'b1;
      uop.is_store = 1'b1;
      uop.imm      = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    end

    uop.writes_rd = uop.valid && (uop.op inside {OP_ADD, OP_MUL, OP_LW}) && (uop.rd != '0);
    if (!uop.uses_rs1) uop.rs1 = '0;
    if (!uop.uses_rs2) uop.rs2 = '0;
  end
endmodule
