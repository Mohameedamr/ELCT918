//============================================================================
// bram.v -- parameterised block RAM
// ELCT918 Lab Assignment 7, Task 2.1
//
// A single-port block RAM with a registered (1-cycle) read, read-first
// behaviour during a write, and optional preloading from a hex file.
//
// Read-first means that when w_en is high, data_out shows the OLD contents of
// that address, not the value being written. This is the natural behaviour of
// a Xilinx block RAM in WRITE_FIRST=0 / READ_FIRST mode and it is what the
// starter testbench checks for, so it is kept deliberately.
//
// INIT_FILE is a parameter rather than a hardcoded name because Task 4.1
// sweeps DATA_W over 8, 16, 18, 32 and 36, and each width needs its own
// preload file. Passing an empty string skips preloading entirely, which is
// what the very large sweep points need.
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module bram #(
    parameter integer DATA_W    = 16,
    parameter integer DEPTH     = 4096,
    parameter         INIT_FILE = ""
) (
    input  wire                     clk,
    input  wire                     w_en,
    input  wire [$clog2(DEPTH)-1:0] addr,
    input  wire [DATA_W-1:0]        data_in,
    output reg  [DATA_W-1:0]        data_out
);

    // The address width is not a free choice: it follows from the depth.
    // Deriving it here makes an inconsistent pair impossible.
    localparam integer ADDR_W = $clog2(DEPTH);

    // Without this attribute Vivado is free to build distributed RAM, and
    // Task 4.1 is specifically about block RAM limits.
    (* ram_style = "block" *) reg [DATA_W-1:0] mem [0:DEPTH-1];

    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        if (w_en)
            mem[addr] <= data_in;
        data_out <= mem[addr];   // registered read, read-first
    end

endmodule

`default_nettype wire
