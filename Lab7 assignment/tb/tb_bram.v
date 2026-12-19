//============================================================================
// tb_bram.v -- self-checking testbench for the parameterised block RAM
// ELCT918 Lab Assignment 7, Task 2.2
//
// Width- and depth-agnostic: change DATA_W / DEPTH / INIT_FILE below (or
// override them with -g on the command line) and the same four tests run.
//
//   Test 1  every preloaded address matches the generator rule
//   Test 2  write then read back at several addresses
//   Test 3  read-first: during a write, data_out shows the OLD value
//   Test 4  neighbouring addresses are not disturbed by a write
//
// Plain Verilog-2001 so it compiles in any simulator, including ModelSim
// editions without SystemVerilog support.
//============================================================================

`timescale 1ns / 1ps

module tb_bram;

    parameter integer DATA_W    = 16;
    parameter integer DEPTH     = 4096;
    parameter         INIT_FILE = "../mem/init_w16_d4096.mem";

    localparam integer ADDR_W = (DEPTH <= 2) ? 1 : $clog2(DEPTH);

    reg                 clk = 1'b0;
    reg                 w_en = 1'b0;
    reg  [ADDR_W-1:0]   addr = {ADDR_W{1'b0}};
    reg  [DATA_W-1:0]   data_in = {DATA_W{1'b0}};
    wire [DATA_W-1:0]   data_out;

    bram #(.DATA_W(DATA_W), .DEPTH(DEPTH), .INIT_FILE(INIT_FILE)) dut (
        .clk(clk), .w_en(w_en), .addr(addr),
        .data_in(data_in), .data_out(data_out)
    );

    always #5 clk = ~clk;          // 100 MHz

    integer errors = 0;
    integer i;
    reg [DATA_W-1:0] tmp;

    //------------------------------------------------------------------
    // The same rule scripts/gen_init.py uses, so the testbench and the
    // preload file can never silently disagree.
    //------------------------------------------------------------------
    function [DATA_W-1:0] init_val;
        input integer a;
        begin
            if (a == 0)      init_val = 'hBEEF;
            else if (a == 1) init_val = 'hCAFE;
            else             init_val = a;
        end
    endfunction

    //------------------------------------------------------------------
    task read_check;
        input integer a;
        input [DATA_W-1:0] expected;
        begin
            @(negedge clk);
            w_en = 1'b0;
            addr = a[ADDR_W-1:0];
            @(posedge clk);        // the RAM latches the address here
            #1;                    // let the output register settle
            if (data_out !== expected) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("  ERROR @%0t: addr %0d read %h, expected %h",
                             $time, a, data_out, expected);
            end
        end
    endtask

    task write_word;
        input integer a;
        input [DATA_W-1:0] d;
        begin
            @(negedge clk);
            w_en    = 1'b1;
            addr    = a[ADDR_W-1:0];
            data_in = d;
            @(posedge clk);
            #1;
            @(negedge clk);
            w_en = 1'b0;
        end
    endtask

    //------------------------------------------------------------------
    initial begin
        $display("================================================");
        $display(" tb_bram  --  DATA_W=%0d  DEPTH=%0d  ADDR_W=%0d",
                 DATA_W, DEPTH, ADDR_W);
        $display(" init file: %0s", INIT_FILE);
        $display("================================================");
        repeat (3) @(posedge clk);

        $display("Test 1: preloaded contents, all %0d addresses", DEPTH);
        for (i = 0; i < DEPTH; i = i + 1)
            read_check(i, init_val(i));

        $display("Test 2: write then read back");
        write_word(5,         'h1234);
        write_word(DEPTH/2,   'hA5A5);
        write_word(DEPTH-1,   {DATA_W{1'b1}});
        read_check(5,         'h1234);
        read_check(DEPTH/2,   'hA5A5);
        read_check(DEPTH-1,   {DATA_W{1'b1}});

        $display("Test 3: read-first behaviour during a write");
        tmp = init_val(10);
        @(negedge clk);
        w_en = 1'b1; addr = 10; data_in = 'hDEAD;
        @(posedge clk); #1;
        if (data_out !== tmp) begin
            errors = errors + 1;
            $display("  ERROR: during write data_out = %h, expected old value %h",
                     data_out, tmp);
        end
        @(negedge clk); w_en = 1'b0;
        read_check(10, 'hDEAD);        // the new value is readable now

        $display("Test 4: neighbouring addresses unchanged");
        read_check(4,  init_val(4));
        read_check(6,  init_val(6));
        read_check(9,  init_val(9));
        read_check(11, init_val(11));

        $display("================================================");
        if (errors == 0) $display(" PASS -- all checks OK");
        else             $display(" FAIL -- %0d errors", errors);
        $display("================================================");
        $finish;
    end

endmodule
