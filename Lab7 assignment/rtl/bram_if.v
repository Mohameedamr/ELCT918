//============================================================================
// bram_if.v -- four-phase handshake wrapper around the block RAM
// ELCT918 Lab Assignment 7, Task 2.3
//
// mem_ctrl speaks the same request/acknowledge protocol to both memories.
// ram2ddr already provides it; the block RAM does not, so this thin adapter
// gives it one. That is what lets a single controller drive a 1-cycle BRAM
// and a DDR2 that takes tens of cycles, with no change to the controller.
//
// The BRAM output register makes data valid exactly one cycle after the
// address is applied, so ack is simply req delayed by one clock. The write
// enable is qualified with ~ack so the word is written once per request and
// not repeatedly while req is still held.
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module bram_if #(
    parameter integer DATA_W    = 32,
    parameter integer DEPTH     = 16384,
    parameter         INIT_FILE = ""
) (
    input  wire                     clk,
    input  wire                     rst,

    input  wire                     req,
    input  wire                     we,
    input  wire [$clog2(DEPTH)-1:0] addr,
    input  wire [DATA_W-1:0]        wdata,
    output wire [DATA_W-1:0]        rdata,
    output reg                      ack
);

    always @(posedge clk) begin
        if (rst) ack <= 1'b0;
        else     ack <= req;
    end

    wire w_en = req & we & ~ack;

    bram #(
        .DATA_W   (DATA_W),
        .DEPTH    (DEPTH),
        .INIT_FILE(INIT_FILE)
    ) u_bram (
        .clk      (clk),
        .w_en     (w_en),
        .addr     (addr),
        .data_in  (wdata),
        .data_out (rdata)
    );

endmodule

`default_nettype wire
