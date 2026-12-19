`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// ddr_model : SIMULATION ONLY. Behaves like Lab 7's ddr_if (+ ram2ddr + MIG +
// DDR2) on its user side: four-phase req/ack, one 16-bit word per access,
// ack after LAT clocks, 'ready' after CAL clocks (calibration).
// Lab 7 measured about 18 cycles per write and 35 per read at 100 MHz; at our
// 50 MHz that is roughly 10 and 18 clocks, plus the 4-clock address setup.
// -----------------------------------------------------------------------------
module ddr_model #(
    parameter integer AW    = 16,       // words held by the model (2^AW)
    parameter integer WLAT  = 14,
    parameter integer RLAT  = 22,
    parameter integer CAL   = 200
)(
    input             clk,
    input             rst,
    input             req,
    input             we,
    input      [25:0] addr,
    input      [15:0] wdata,
    output reg [15:0] rdata,
    output reg        ack,
    output            ready,
    output            timeout
);
    reg [15:0] mem [0:(1<<AW)-1];
    reg [15:0] cal_cnt = 0;
    assign ready   = (cal_cnt >= CAL);
    assign timeout = 1'b0;
    reg [7:0] cnt;
    reg       busy;
    always @(posedge clk) begin
        if (rst) begin ack <= 0; busy <= 0; cnt <= 0; end
        else begin
            if (!ready) cal_cnt <= cal_cnt + 1;
            if (!busy && !ack && req && ready) begin busy <= 1; cnt <= 0; end
            else if (busy) begin
                cnt <= cnt + 1;
                if (cnt == (we ? WLAT : RLAT)) begin
                    if (we) mem[addr[AW-1:0]] <= wdata;
                    else    rdata <= mem[addr[AW-1:0]];
                    ack <= 1; busy <= 0;
                end
            end else if (ack && !req) ack <= 0;
        end
    end
endmodule
