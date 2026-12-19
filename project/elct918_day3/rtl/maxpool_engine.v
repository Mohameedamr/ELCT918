//============================================================================
// maxpool_engine.v -- 3x3, stride-2 max pooling over a whole feature map
// ELCT918 Course Project, Day 3
//
// Reads the layer output (C x E x E, 16-bit, already ReLU'd and requantized)
// through one read port with 1-cycle latency and writes C x Eo x Eo, with
// Eo = (E - 3) / 2 + 1. Ten cycles per output: nine reads, one write.
// Pooling never overflows, so this is exact by construction.
//============================================================================
`timescale 1ns / 1ps
`default_nettype none

module maxpool_engine #(
    parameter integer AW = 20
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire [8:0]         cfg_C,
    input  wire [7:0]         cfg_E,      // input size
    input  wire [7:0]         cfg_Eo,     // output size
    input  wire               start,
    output reg                busy,
    output reg                done,
    output wire [AW-1:0]      r_addr,
    input  wire signed [15:0] r_data,
    output reg                w_en,
    output reg  [AW-1:0]      w_addr,
    output reg  signed [15:0] w_data
);
    reg [8:0] c;
    reg [7:0] oy, ox;
    reg [1:0] dy, dx;
    reg [3:0] n;              // reads issued for this output (0..9)
    reg       v_d;            // a read issued last cycle -> data valid now
    reg signed [15:0] mx;

    assign r_addr = (c * cfg_E + (oy * 2 + dy)) * cfg_E + (ox * 2 + dx);

    always @(posedge clk) begin
        if (!rst_n) begin
            busy <= 1'b0; done <= 1'b0; w_en <= 1'b0;
            c <= 9'd0; oy <= 8'd0; ox <= 8'd0; dy <= 2'd0; dx <= 2'd0;
            n <= 4'd0; v_d <= 1'b0; mx <= 16'sh8000;
            w_addr <= {AW{1'b0}}; w_data <= 16'd0;
        end else begin
            done <= 1'b0;
            w_en <= 1'b0;
            if (!busy) begin
                if (start) begin
                    busy <= 1'b1;
                    c <= 9'd0; oy <= 8'd0; ox <= 8'd0; dy <= 2'd0; dx <= 2'd0;
                    n <= 4'd0; v_d <= 1'b0; mx <= 16'sh8000;
                end
            end else begin
                // compare the value read last cycle
                v_d <= (n < 4'd9);
                if (v_d && r_data > mx) mx <= r_data;
                if (n < 4'd9) begin
                    n <= n + 4'd1;
                    if (dx == 2'd2) begin
                        dx <= 2'd0;
                        dy <= dy + 2'd1;
                    end else
                        dx <= dx + 2'd1;
                end else begin
                    // all nine reads done and the last one compared: write
                    if (!v_d) begin
                        w_en   <= 1'b1;
                        w_addr <= (c * cfg_Eo + oy) * cfg_Eo + ox;
                        w_data <= mx;
                        mx <= 16'sh8000;
                        n  <= 4'd0; dy <= 2'd0; dx <= 2'd0;
                        if (ox == cfg_Eo - 8'd1) begin
                            ox <= 8'd0;
                            if (oy == cfg_Eo - 8'd1) begin
                                oy <= 8'd0;
                                if (c == cfg_C - 9'd1) begin
                                    busy <= 1'b0;
                                    done <= 1'b1;
                                end else
                                    c <= c + 9'd1;
                            end else
                                oy <= oy + 8'd1;
                        end else
                            ox <= ox + 8'd1;
                    end
                end
            end
        end
    end
endmodule

`default_nettype wire
