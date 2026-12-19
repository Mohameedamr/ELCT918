//============================================================================
// tb_mem_ctrl_bram.v -- controller + block RAM, every data pattern
// ELCT918 Lab Assignment 7, Task 2.3
//
// This is the simulation that proves the whole datapath before anything is
// put on the board: the controller writes the chosen pattern across the
// address range, reads it back, compares, and reports. Any mismatch is a real
// bug, because the controller regenerates the expected value from the same
// function it used to write.
//
// It also prints the cycle count of each pass, which is the number Task 2.4
// turns into bandwidth. The board gives the same figure on the seven-segment
// display; having both means the hardware measurement can be trusted.
//
// Plain Verilog-2001.
//============================================================================

`timescale 1ns / 1ps

module tb_mem_ctrl_bram;

    parameter integer DATA_W = 32;
    parameter integer DEPTH  = 1024;        // small, so all 6 patterns are quick
    localparam integer ADDR_W = $clog2(DEPTH);

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg start = 1'b0;
    reg [2:0] pattern = 3'd0;

    wire                mem_req, mem_we, mem_ack;
    wire [ADDR_W-1:0]   mem_addr;
    wire [DATA_W-1:0]   mem_wdata, mem_rdata;
    wire                busy, done, pass;
    wire [31:0]         err_count, wr_cycles, rd_cycles;

    mem_ctrl #(.DATA_W(DATA_W), .ADDR_W(ADDR_W)) u_ctrl (
        .clk(clk), .rst(rst), .start(start),
        .pattern(pattern), .op_write(1'b1), .op_read(1'b1), .loop(1'b0),
        .a_start({ADDR_W{1'b0}}), .a_end({ADDR_W{1'b1}}),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
        .busy(busy), .done(done), .pass(pass),
        .err_count(err_count), .wr_cycles(wr_cycles), .rd_cycles(rd_cycles)
    );

    bram_if #(.DATA_W(DATA_W), .DEPTH(DEPTH), .INIT_FILE("")) u_mem (
        .clk(clk), .rst(rst),
        .req(mem_req), .we(mem_we), .addr(mem_addr),
        .wdata(mem_wdata), .rdata(mem_rdata), .ack(mem_ack)
    );

    always #5 clk = ~clk;                   // 100 MHz

    integer p;
    integer fails = 0;
    integer total;
    real    bw;

    task run_pattern;
        input [2:0] sel;
        begin
            pattern = sel;
            @(negedge clk); start = 1'b1;
            @(negedge clk); start = 1'b0;
            wait (done);
            @(posedge clk); #1;

            total = wr_cycles + rd_cycles;
            // 32 bits per word, 100 MHz -> bytes/s = words*4 / (cycles*10ns)
            bw = (DEPTH * (DATA_W/8) * 100.0e6) / rd_cycles / 1.0e6;

            if (pass && err_count == 0)
                $display("  pattern %0d : PASS   wr=%0d rd=%0d total=%0d cycles   read BW = %0.1f MB/s",
                         sel, wr_cycles, rd_cycles, total, bw);
            else begin
                fails = fails + 1;
                $display("  pattern %0d : FAIL   %0d mismatches", sel, err_count);
            end

            // release the controller so the next start is seen
            @(negedge clk); start = 1'b1;
            @(negedge clk); start = 1'b0;
            wait (!done);
        end
    endtask

    initial begin
        $display("==================================================================");
        $display(" tb_mem_ctrl_bram   DATA_W=%0d  DEPTH=%0d  ADDR_W=%0d",
                 DATA_W, DEPTH, ADDR_W);
        $display("==================================================================");
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 1'b0;
        repeat (3) @(posedge clk);

        for (p = 0; p <= 5; p = p + 1)
            run_pattern(p[2:0]);

        $display("==================================================================");
        if (fails == 0) $display(" ALL PATTERNS PASS");
        else            $display(" %0d PATTERN(S) FAILED", fails);
        $display("==================================================================");
        $finish;
    end

    // safety net: never hang the regression
    initial begin
        #20_000_000;
        $display(" TIMEOUT");
        $finish;
    end

endmodule
