//============================================================================
// bram_sweep_top.v -- Nexys 4 DDR top level for the block RAM sweep
// ELCT918 Lab Assignment 7, Tasks 2.3, 2.4 and 3 (BRAM half)
//
// Sweeps a 32-bit wide block RAM with a selectable data pattern, reads it
// back, counts mismatches, and shows the result on the LEDs. The cycle count
// of each pass appears in hex on the eight seven-segment digits, which is
// where the bandwidth number of Task 2.4 comes from.
//
// Switches
//   SW[2:0]  data pattern  0 zeros · 1 ones · 2 alternating · 3 55/AA
//                          4 LFSR  · 5 address
//   SW[3]    write pass enabled        (both on = the Task 2.3 self test)
//   SW[4]    read pass enabled
//   SW[5]    loop forever              (Task 3 power measurement)
//   SW[8]    display  0 = write cycles · 1 = read cycles
//
// LEDs
//   LED[0] busy · LED[1] done · LED[2] PASS · LED[15:8] error count
//
// Buttons
//   CPU_RESETN  reset, the sweep then starts once automatically
//   BTNC        run again
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module bram_sweep_top #(
    parameter integer DATA_W = 32,
    parameter integer DEPTH  = 16384
) (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,
    input  wire        BTNC,
    input  wire [15:0] SW,
    output reg  [15:0] LED,
    output wire        CA, CB, CC, CD, CE, CF, CG, DP,
    output reg  [7:0]  AN
);

    localparam integer ADDR_W = $clog2(DEPTH);

    //------------------------------------------------------------------ reset
    reg [2:0] rst_sync = 3'b111;
    always @(posedge CLK100MHZ)
        rst_sync <= {rst_sync[1:0], ~CPU_RESETN};
    wire rst = rst_sync[2];

    //------------------------------------------------------------------ button
    // run once after reset, then once per button press
    reg  ran = 1'b0;
    wire btn_rise;
    wire start = (~ran | btn_rise) & ~rst;

    always @(posedge CLK100MHZ)
        if (rst)        ran <= 1'b0;
        else if (start) ran <= 1'b1;

    reg [19:0] db       = 20'd0;
    reg        b_meta   = 1'b0;
    reg        b_sync   = 1'b0;
    reg        b_stable = 1'b0;
    reg        b_prev   = 1'b0;
    always @(posedge CLK100MHZ) begin
        b_meta <= BTNC;
        b_sync <= b_meta;
        if (b_sync != b_stable) begin
            db <= db + 20'd1;
            if (&db) b_stable <= b_sync;
        end else
            db <= 20'd0;
        b_prev <= b_stable;
    end
    assign btn_rise = b_stable & ~b_prev;

    //------------------------------------------------------------------ memory
    wire                mem_req, mem_we, mem_ack;
    wire [ADDR_W-1:0]   mem_addr;
    wire [DATA_W-1:0]   mem_wdata, mem_rdata;

    bram_if #(.DATA_W(DATA_W), .DEPTH(DEPTH), .INIT_FILE("")) u_mem (
        .clk(CLK100MHZ), .rst(rst),
        .req(mem_req), .we(mem_we), .addr(mem_addr),
        .wdata(mem_wdata), .rdata(mem_rdata), .ack(mem_ack)
    );

    wire        busy, done, pass;
    wire [31:0] err_count, wr_cycles, rd_cycles;

    mem_ctrl #(.DATA_W(DATA_W), .ADDR_W(ADDR_W)) u_ctrl (
        .clk(CLK100MHZ), .rst(rst), .start(start),
        .pattern (SW[2:0]),
        .op_write(SW[3]), .op_read(SW[4]), .loop(SW[5]),
        .a_start ({ADDR_W{1'b0}}), .a_end({ADDR_W{1'b1}}),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
        .busy(busy), .done(done), .pass(pass),
        .err_count(err_count), .wr_cycles(wr_cycles), .rd_cycles(rd_cycles)
    );

    always @(*) begin
        LED        = 16'd0;
        LED[0]     = busy;
        LED[1]     = done;
        LED[2]     = pass;
        LED[15:8]  = err_count[7:0];
    end

    //------------------------------------------------- seven-segment display
    wire [31:0] shown = SW[8] ? rd_cycles : wr_cycles;

    reg [17:0] refresh = 18'd0;
    always @(posedge CLK100MHZ) refresh <= refresh + 18'd1;
    wire [2:0] digit = refresh[17:15];

    reg [3:0] nib;
    always @(*) begin
        case (digit)
            3'd0: nib = shown[3:0];
            3'd1: nib = shown[7:4];
            3'd2: nib = shown[11:8];
            3'd3: nib = shown[15:12];
            3'd4: nib = shown[19:16];
            3'd5: nib = shown[23:20];
            3'd6: nib = shown[27:24];
            default: nib = shown[31:28];
        endcase
        AN = ~(8'd1 << digit);
    end

    reg [6:0] seg;
    always @(*) begin
        case (nib)                  // common anode, a lit segment is 0
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            4'hA: seg = 7'b0001000;
            4'hB: seg = 7'b0000011;
            4'hC: seg = 7'b1000110;
            4'hD: seg = 7'b0100001;
            4'hE: seg = 7'b0000110;
            default: seg = 7'b0001110;
        endcase
    end

    // seg[0] is segment a and seg[6] is segment g, so CG comes first.
    assign {CG, CF, CE, CD, CC, CB, CA} = seg;
    assign DP = 1'b1;

endmodule

`default_nettype wire
