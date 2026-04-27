// cache_top.sv
// Direct-mapped write-back, write-allocate cache controller
// 8 KiB cache, 512 lines, 4 words per line, 128-bit memory block
// 32-bit processor interface, 128-bit memory interface
// FSM: IDLE -> COMPARE -> (WRITEBACK ->) ALLOCATE -> COMPARE -> IDLE

module cache_top (
    input  logic        clk,
    input  logic        rst_n,
    // Processor interface
    input  logic        proc_valid,
    input  logic        proc_rw,        // 0=read, 1=write
    input  logic [31:0] proc_addr,
    input  logic [31:0] proc_wdata,
    output logic [31:0] proc_rdata,
    output logic        proc_ready,
    // Memory interface
    output logic        mem_valid,
    output logic        mem_rw,         // 0=read, 1=write
    output logic [31:0] mem_addr,
    output logic [127:0] mem_wdata,
    input  logic [127:0] mem_rdata,
    input  logic        mem_ready
);

    // FSM states
    typedef enum logic [1:0] {
        IDLE      = 2'b00,
        COMPARE   = 2'b01,
        WRITEBACK = 2'b10,
        ALLOCATE  = 2'b11
    } state_t;
    
    state_t state, next_state;
    
    // Address breakdown: [31:13]=tag, [12:4]=index, [3:2]=block_offset, [1:0]=byte_offset
    logic [18:0] tag;
    logic [8:0]  index;
    logic [1:0]  block_offset;
    
    // Latched signals
    logic [31:0] addr_reg;
    logic [31:0] wdata_reg;
    logic        rw_reg;
    
    // Use latched address
    assign tag          = addr_reg[31:13];
    assign index        = addr_reg[12:4];
    assign block_offset = addr_reg[3:2];
    
    // Storage arrays
    logic [18:0]  tag_array   [0:511];
    logic         valid_array [0:511];
    logic         dirty_array [0:511];
    logic [127:0] data_array  [0:511];
    
    // Read from arrays
    logic [18:0]  stored_tag;
    logic         valid_bit;
    logic         dirty_bit;
    logic [127:0] stored_block;
    
    assign stored_tag   = tag_array[index];
    assign valid_bit    = valid_array[index];
    assign dirty_bit    = dirty_array[index];
    assign stored_block = data_array[index];
    
    // Hit/miss logic
    logic hit;
    assign hit = valid_bit && (stored_tag == tag);
    
    // Word selection from block
    always_comb begin
        case (block_offset)
            2'b00: proc_rdata = stored_block[31:0];
            2'b01: proc_rdata = stored_block[63:32];
            2'b10: proc_rdata = stored_block[95:64];
            2'b11: proc_rdata = stored_block[127:96];
        endcase
    end
    
    // Memory address generation
    assign mem_wdata = stored_block;
    assign mem_addr  = (state == WRITEBACK) ? {stored_tag, index, 4'b0000} : {tag, index, 4'b0000};
    
    // State register
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end
    
    // Latch inputs at the END of IDLE (so they're ready for COMPARE)
    always_ff @(posedge clk) begin
        if (state == IDLE && proc_valid) begin
            addr_reg  <= proc_addr;
            wdata_reg <= proc_wdata;
            rw_reg    <= proc_rw;
        end
    end
    
    // Next state logic (per FSM diagram)
    // Note: In COMPARE state, we use the LATCHED addr_reg which was set at end of IDLE
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (proc_valid)
                    next_state = COMPARE;
            end
            COMPARE: begin
                if (hit)
                    next_state = IDLE;  // Cache Hit -> Idle
                else if (valid_bit && dirty_bit)
                    next_state = WRITEBACK;  // Miss, old block dirty
                else
                    next_state = ALLOCATE;   // Miss, old block clean
            end
            WRITEBACK: begin
                if (mem_ready)
                    next_state = ALLOCATE;  // Memory Ready -> Allocate
                // else stay (Memory not Ready)
            end
            ALLOCATE: begin
                if (mem_ready)
                    next_state = COMPARE;   // Memory Ready -> Compare Tag (NOT Idle!)
                // else stay (Memory not Ready)
            end
        endcase
    end
    
    // Datapath control
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 512; i++) begin
                valid_array[i] <= 1'b0;
                dirty_array[i] <= 1'b0;
            end
        end else begin
            case (state)
                COMPARE: begin
                    if (hit) begin
                        // "If Valid && Hit, Set Valid, SetTag, if Write Set Dirty"
                        valid_array[index] <= 1'b1;
                        tag_array[index]   <= tag;
                        if (rw_reg) begin
                            dirty_array[index] <= 1'b1;
                            case (block_offset)
                                2'b00: data_array[index][31:0]    <= wdata_reg;
                                2'b01: data_array[index][63:32]   <= wdata_reg;
                                2'b10: data_array[index][95:64]   <= wdata_reg;
                                2'b11: data_array[index][127:96]  <= wdata_reg;
                            endcase
                        end
                    end
                end
                ALLOCATE: begin
                    if (mem_ready) begin
                        // Read new block from Memory
                        data_array[index]  <= mem_rdata;
                        tag_array[index]   <= tag;
                        valid_array[index] <= 1'b1;
                        dirty_array[index] <= 1'b0;  // Fresh block is clean
                    end
                end
            endcase
        end
    end
    
    // Output signals
    always_comb begin
        proc_ready = 1'b0;
        mem_valid  = 1'b0;
        mem_rw     = 1'b0;
        
        case (state)
            COMPARE: begin
                if (hit)
                    proc_ready = 1'b1;  // Cache Hit, Mark Cache Ready
            end
            WRITEBACK: begin
                mem_valid = 1'b1;
                mem_rw    = 1'b1;  // Write Old Block to Memory
            end
            ALLOCATE: begin
                mem_valid = 1'b1;
                mem_rw    = 1'b0;  // Read new block from Memory
            end
        endcase
    end

endmodule