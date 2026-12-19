`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// ram2ddr_model : SIMULATION ONLY. Stands in for Lab 7's ram2ddr wrapper + MIG
// + DDR2 chip so the REAL ddr_if.v (with its 2-flop clock-domain crossing) can
// be simulated. Runs on its own ui_clk (150 MHz in Lab 7), asynchronous to
// the 50 MHz core clock. Protocol, as ddr_if expects it:
//   enables low (CEN and WEN or OEN) -> after LAT ui_clk cycles: do the access,
//   raise ram_ack_o (ram_dq_o valid) -> enables back high -> ack falls.
// Inputs pass through a 2-flop synchroniser, like the real wrapper.
// -----------------------------------------------------------------------------
module ram2ddr_model #(
    parameter integer AW  = 16,   // words modelled (2^AW)
    parameter integer LAT = 30,   // ui_clk cycles per access (~200 ns, Lab 7 order)
    parameter integer CAL = 300,  // ui_clk cycles of "calibration"
    parameter real    UI_HALF = 3.333
)(
    input             rst_i,
    input      [26:0] ram_a,
    input      [15:0] ram_dq_i,
    output reg [15:0] ram_dq_o,
    input             ram_cen, ram_oen, ram_wen,
    output reg        calib_o,
    output reg        ram_ack_o
);
    reg ui_clk = 0;
    always #(UI_HALF) ui_clk = ~ui_clk;
    reg [15:0] mem [0:(1<<AW)-1];
    reg [26:0] a1, a2; reg [15:0] d1, d2; reg [2:0] e1, e2;   // {cen,oen,wen}
    reg [15:0] cal_cnt = 0, cnt = 0;
    initial begin calib_o = 0; ram_ack_o = 0; ram_dq_o = 0; end
    always @(posedge ui_clk) begin
        a1 <= ram_a; d1 <= ram_dq_i; e1 <= {ram_cen, ram_oen, ram_wen};
        a2 <= a1;    d2 <= d1;       e2 <= e1;
        if (rst_i) begin calib_o <= 0; cal_cnt <= 0; ram_ack_o <= 0; cnt <= 0; end
        else begin
            if (!calib_o) begin cal_cnt <= cal_cnt + 1; if (cal_cnt == CAL) calib_o <= 1; end
            if (!e2[2] && (!e2[1] || !e2[0])) begin          // access requested
                if (!ram_ack_o) begin
                    cnt <= cnt + 1;
                    if (cnt == LAT) begin
                        if (!e2[0]) mem[a2[AW:1]] <= d2;     // byte address -> word
                        else        ram_dq_o <= mem[a2[AW:1]];
                        ram_ack_o <= 1; cnt <= 0;
                    end
                end
            end else begin ram_ack_o <= 0; cnt <= 0; end
        end
    end
endmodule
