`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// uart_rx : 8N1 receiver (8 data bits, no parity, 1 stop bit), LSB first
// CLKS_PER_BIT = f_clk / baud   (50 MHz / 115200 = 434)
// The line is synchronised with two flip-flops, the start bit is checked in
// its middle, then every bit is sampled once in its middle.
// -----------------------------------------------------------------------------
module uart_rx #(
    parameter integer CLKS_PER_BIT = 434
)(
    input            clk,
    input            rst_n,   // synchronous, active low
    input            rx,          // serial line, idle high
    output reg [7:0] data,
    output reg       valid        // one clock per received byte
);
    reg [1:0]  sync = 2'b11;
    always @(posedge clk) sync <= {sync[0], rx};
    wire line = sync[1];

    localparam IDLE = 2'd0, START = 2'd1, BITS = 2'd2, STOP = 2'd3;
    reg [1:0]  state;
    reg [15:0] cnt;
    reg [2:0]  nbit;
    reg [7:0]  sh;

    always @(posedge clk) begin
        valid <= 1'b0;
        if (!rst_n) begin
            state <= IDLE; cnt <= 0; nbit <= 0;
        end else case (state)
            IDLE:  if (!line) begin state <= START; cnt <= 0; end
            START: if (cnt == CLKS_PER_BIT/2 - 1) begin
                       cnt   <= 0;
                       state <= line ? IDLE : BITS;      // glitch -> back to idle
                       nbit  <= 0;
                   end else cnt <= cnt + 1;
            BITS:  if (cnt == CLKS_PER_BIT - 1) begin
                       cnt <= 0;
                       sh  <= {line, sh[7:1]};
                       nbit <= nbit + 1;
                       if (nbit == 3'd7) state <= STOP;
                   end else cnt <= cnt + 1;
            STOP:  if (cnt == CLKS_PER_BIT - 1) begin
                       state <= IDLE;
                       if (line) begin data <= sh; valid <= 1'b1; end   // framing error: drop
                   end else cnt <= cnt + 1;
        endcase
    end
endmodule
