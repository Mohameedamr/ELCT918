//============================================================================
// bram_power_top.v -- the BRAM test design for Task 3
// ELCT918 Lab Assignment 7, Task 3
//
// Task 3 requires "one test design per memory with a traffic generator that
// loops forever over every address", with the operation and the data pattern
// chosen by the slide switches "so that all cases run on the same netlist".
// That last clause is the important one: ten cases measured on ten different
// netlists would be comparing placements, not data patterns. One netlist,
// ten sets of switch values, ten SAIF files.
//
// This is bram_sweep_top with the seven-segment display removed and looping
// forced on. The display is dropped deliberately: its scanner toggles eight
// anodes and seven cathodes continuously regardless of what the memory is
// doing, and that constant activity would land in the logic and I/O rows of
// every power report and dilute exactly the differences Task 3 is trying to
// measure. What is left is the memory path and nothing else.
//
// Switches
//   SW[2:0]  data pattern  0 zeros · 1 ones · 2 alternating · 3 55/AA
//                          4 LFSR  · 5 address
//   SW[3]    write pass enabled   } the two Task 3 operations are
//   SW[4]    read pass enabled    } write-only (1,0) and read-only (0,1)
//
// LEDs
//   LED[0] busy · LED[15:8] error count
//
// Note on read-only: mem_ctrl only compares when it wrote the data itself
// (check = op_write & op_read), so a read-only run reports no errors by
// construction. That is correct here -- Task 3 measures power, not
// correctness, and correctness was already established in Task 2.
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module bram_power_top #(
    parameter integer DATA_W = 32,
    parameter integer DEPTH  = 16384
) (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,
    input  wire [15:0] SW,
    output reg  [15:0] LED
);

    localparam integer ADDR_W = $clog2(DEPTH);

    //------------------------------------------------------------------ reset
    reg [2:0] rst_sync = 3'b111;
    always @(posedge CLK100MHZ)
        rst_sync <= {rst_sync[1:0], ~CPU_RESETN};
    wire rst = rst_sync[2];

    // run once after reset and never stop: loop is tied high, so the traffic
    // generator wraps from the last address back to the first forever. The
    // SAIF window can then be taken anywhere after start-up without catching
    // an idle tail.
    reg  ran = 1'b0;
    wire start = ~ran & ~rst;
    always @(posedge CLK100MHZ) begin
        if (rst)        ran <= 1'b0;
        else if (start) ran <= 1'b1;
    end

    //----------------------------------------------------------------- memory
    wire                mem_req, mem_we, mem_ack;
    wire [ADDR_W-1:0]   mem_addr;
    wire [DATA_W-1:0]   mem_wdata, mem_rdata;

    bram_if #(.DATA_W(DATA_W), .DEPTH(DEPTH), .INIT_FILE("")) u_mem (
        .clk   (CLK100MHZ),
        .rst   (rst),
        .req   (mem_req),
        .we    (mem_we),
        .addr  (mem_addr),
        .wdata (mem_wdata),
        .rdata (mem_rdata),
        .ack   (mem_ack)
    );

    wire        busy, done, pass;
    wire [31:0] err_count, wr_cycles, rd_cycles;

    mem_ctrl #(.DATA_W(DATA_W), .ADDR_W(ADDR_W)) u_ctrl (
        .clk       (CLK100MHZ),
        .rst       (rst),
        .start     (start),
        .pattern   (SW[2:0]),
        .op_write  (SW[3]),
        .op_read   (SW[4]),
        .loop      (1'b1),                  // never stop
        .a_start   ({ADDR_W{1'b0}}),
        .a_end     ({ADDR_W{1'b1}}),
        .mem_req   (mem_req),
        .mem_we    (mem_we),
        .mem_addr  (mem_addr),
        .mem_wdata (mem_wdata),
        .mem_rdata (mem_rdata),
        .mem_ack   (mem_ack),
        .busy      (busy),
        .done      (done),
        .pass      (pass),
        .err_count (err_count),
        .wr_cycles (wr_cycles),
        .rd_cycles (rd_cycles)
    );

    always @(*) begin
        LED       = 16'd0;
        LED[0]    = busy;
        LED[15:8] = err_count[7:0];
    end

endmodule

`default_nettype wire
