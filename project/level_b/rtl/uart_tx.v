`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// uart_tx : 8N1 transmitter. Pulse 'start' with 'data' while busy = 0.
// -----------------------------------------------------------------------------
module uart_tx #(
    parameter integer CLKS_PER_BIT = 434
)(
    input        clk,
    input        rst_n,   // synchronous, active low
    input  [7:0] data,
    input        start,
    output reg   tx,
    output       busy
);
    reg [9:0]  sh;          // {stop, data, start}, sent LSB first
    reg [3:0]  nbit;        // bits left
    reg [15:0] cnt;
    assign busy = (nbit != 0);

    always @(posedge clk) begin
        if (!rst_n) begin
            tx <= 1'b1; nbit <= 0; cnt <= 0;
        end else if (nbit == 0) begin
            tx <= 1'b1;
            if (start) begin
                sh   <= {1'b1, data, 1'b0};
                nbit <= 4'd10;
                cnt  <= 0;
                tx   <= 1'b0;                 // start bit goes out now
            end
        end else if (cnt == CLKS_PER_BIT - 1) begin
            cnt  <= 0;
            nbit <= nbit - 1;
            sh   <= {1'b1, sh[9:1]};
            tx   <= (nbit == 1) ? 1'b1 : sh[1];
        end else
            cnt <= cnt + 1;
    end
endmodule
