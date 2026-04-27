// testbench.sv
`timescale 1ns/1ps

module testbench;

    logic        clk, rst_n;
    logic        proc_valid, proc_rw, proc_ready;
    logic [31:0] proc_addr, proc_wdata, proc_rdata;
    logic        mem_valid, mem_rw, mem_ready;
    logic [31:0] mem_addr;
    logic [127:0] mem_wdata, mem_rdata;
    
    // DUT
    cache_top dut (.*);
    
    // Clock: 50MHz
    initial begin
        clk = 0;
        forever #10 clk = ~clk;
    end
    
    // Simple memory model
    logic [127:0] memory [0:4095];
    integer mem_cnt;
    logic mem_pending;
    logic mem_is_write;
    logic [11:0] mem_idx;
    logic [127:0] mem_wr_data;
    
    // Memory FSM
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_ready <= 0;
            mem_cnt <= 0;
            mem_pending <= 0;
            // Initialize memory on reset
            for (int i = 0; i < 4096; i++)
                memory[i] <= {32'h0, 32'h0, 32'h0, i[31:0]};
        end else begin
            mem_ready <= 0;
            
            if (mem_valid && !mem_pending && mem_cnt == 0) begin
                // Start new transaction
                mem_pending <= 1;
                mem_cnt <= 3;
                mem_is_write <= mem_rw;
                mem_idx <= mem_addr[15:4];
                mem_wr_data <= mem_wdata;
            end else if (mem_cnt > 1) begin
                mem_cnt <= mem_cnt - 1;
            end else if (mem_cnt == 1) begin
                mem_cnt <= 0;
                mem_pending <= 0;
                mem_ready <= 1;
                if (mem_is_write)
                    memory[mem_idx] <= mem_wr_data;
                else
                    mem_rdata <= memory[mem_idx];
            end
        end
    end
    
    // Test tasks
    task automatic cache_read(input [31:0] addr, output [31:0] data);
        @(posedge clk);
        proc_valid = 1; proc_rw = 0; proc_addr = addr;
        @(posedge clk);
        while (!proc_ready) @(posedge clk);
        proc_valid = 0;
        data = proc_rdata;
        @(posedge clk);
    endtask
    
    task automatic cache_write(input [31:0] addr, input [31:0] data);
        @(posedge clk);
        proc_valid = 1; proc_rw = 1; proc_addr = addr; proc_wdata = data;
        @(posedge clk);
        while (!proc_ready) @(posedge clk);
        proc_valid = 0;
        @(posedge clk);
    endtask
    
    // Test
    logic [31:0] rd;
    integer pass, fail;
    
    initial begin
        pass = 0;
        fail = 0;
        
        // Reset
        rst_n = 0; proc_valid = 0; proc_rw = 0; proc_addr = 0; proc_wdata = 0;
        repeat(5) @(posedge clk);
        rst_n = 1;
        repeat(2) @(posedge clk);
        
        $display("=== Cache Test Start ===");
        
        // Test 1: Read miss
        $display("\nTest 1: Read miss");
        cache_read(32'h0000_1000, rd);
        $display("Read addr=0x1000, data=0x%h", rd);
        
        // Test 2: Read hit (same block)
        $display("\nTest 2: Read hit");
        cache_read(32'h0000_1004, rd);
        $display("Read addr=0x1004, data=0x%h", rd);
        
        // Test 3: Write hit
        $display("\nTest 3: Write hit");
        cache_write(32'h0000_1000, 32'hDEAD_BEEF);
        $display("Write addr=0x1000, data=0xDEAD_BEEF");
        
        // Test 4: Read back
        $display("\nTest 4: Read back");
        cache_read(32'h0000_1000, rd);
        if (rd == 32'hDEAD_BEEF) begin
            $display("PASS: Read 0x%h", rd); pass = pass + 1;
        end else begin
            $display("FAIL: Expected 0xDEAD_BEEF, got 0x%h", rd); fail = fail + 1;
        end
        
        // Test 5: Conflict miss with writeback
        // addr 0x0020_1000 has same index as 0x0000_1000 but different tag
        $display("\nTest 5: Conflict miss (writeback + allocate)");
        cache_write(32'h0020_1000, 32'h1234_5678);
        $display("Write addr=0x00201000, data=0x12345678");
        
        // Test 6: Verify writeback - read original address
        $display("\nTest 6: Verify writeback");
        cache_read(32'h0000_1000, rd);
        if (rd == 32'hDEAD_BEEF) begin
            $display("PASS: Writeback correct, read 0x%h", rd); pass = pass + 1;
        end else begin
            $display("FAIL: Expected 0xDEAD_BEEF, got 0x%h", rd); fail = fail + 1;
        end
        
        // Test 7: All words in block
        $display("\nTest 7: Write/read all words in block");
        cache_write(32'h0000_2000, 32'hAAAA_AAAA);
        cache_write(32'h0000_2004, 32'hBBBB_BBBB);
        cache_write(32'h0000_2008, 32'hCCCC_CCCC);
        cache_write(32'h0000_200C, 32'hDDDD_DDDD);
        
        cache_read(32'h0000_2000, rd);
        if (rd == 32'hAAAA_AAAA) begin pass = pass + 1; end else begin fail = fail + 1; $display("FAIL word0"); end
        cache_read(32'h0000_2004, rd);
        if (rd == 32'hBBBB_BBBB) begin pass = pass + 1; end else begin fail = fail + 1; $display("FAIL word1"); end
        cache_read(32'h0000_2008, rd);
        if (rd == 32'hCCCC_CCCC) begin pass = pass + 1; end else begin fail = fail + 1; $display("FAIL word2"); end
        cache_read(32'h0000_200C, rd);
        if (rd == 32'hDDDD_DDDD) begin pass = pass + 1; end else begin fail = fail + 1; $display("FAIL word3"); end
        
        repeat(5) @(posedge clk);
        $display("\n=== Test Complete: %0d passed, %0d failed ===", pass, fail);
        $finish;
    end
    
    // Timeout
    initial begin
        #50000;
        $display("TIMEOUT");
        $finish;
    end

endmodule