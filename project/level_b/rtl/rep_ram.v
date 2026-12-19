`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// rep_ram : one write port, NRD read ports (1 clock latency), 16-bit words.
// Built as NRD identical copies, each a simple dual-port block RAM: every copy
// gets the same writes. This is how 8 array rows read 8 different addresses
// in the same clock (8 copies x 4K x 16 = 16 RAMB18 per buffer).
// -----------------------------------------------------------------------------
module rep_ram #(
    parameter integer NRD   = 8,
    parameter integer DEPTH = 4096,
    parameter integer AW    = 12,       // log2(DEPTH)
    parameter integer W     = 16
)(
    input                   clk,
    input                   we,
    input      [AW-1:0]     waddr,
    input      [W-1:0]      wdata,
    input      [NRD*AW-1:0] raddr,
    output     [NRD*W-1:0]  rdata
);
    genvar g;
    generate for (g = 0; g < NRD; g = g + 1) begin : copy
        (* ram_style = "block" *) reg [W-1:0] mem [0:DEPTH-1];
        reg [W-1:0] q;
        always @(posedge clk) begin
            if (we) mem[waddr] <= wdata;
            q <= mem[raddr[g*AW +: AW]];
        end
        assign rdata[g*W +: W] = q;
    end endgenerate
endmodule
