//============================================================================
// ddr_sweep_top.v -- Nexys 4 DDR top level for the DDR2 sweep
// ELCT918 Lab Assignment 7, Tasks 1.3, 1.4 and 3 (DDR2 half)
//
// Sweeps all 2^26 sixteen-bit words (128 MiB) of the on-board DDR2 with a
// selectable data pattern, reads the range back, counts mismatches, and
// shows the cycle count of each pass in hex on the seven-segment display.
//
// The structure is deliberately identical to bram_sweep_top:
//
//     mem_ctrl  ->  ddr_if   ->  ram2ddr  ->  MIG  ->  DDR2
//     mem_ctrl  ->  bram_if  ->  bram
//
// Same controller, same patterns, same counters. Only the adapter differs.
//
// Switches
//   SW[2:0]  data pattern  0 zeros · 1 ones · 2 alternating · 3 55/AA
//                          4 LFSR  · 5 address
//   SW[3]    write pass enabled        (both on = the Task 1.3 self test)
//   SW[4]    read pass enabled
//   SW[5]    loop forever              (Task 3 power measurement)
//   SW[8]    display  0 = write cycles · 1 = read cycles
//   SW[9]    range    0 = 2^20 words (2 MiB, <1 s) · 1 = full 2^26 (128 MiB)
//
// LEDs
//   LED[0] busy · LED[1] done · LED[2] PASS · LED[3] MIG calibrated
//   LED[4] TIMEOUT (an access never completed) · LED[15:8] error count
//
// Buttons
//   CPU_RESETN  reset; the sweep starts by itself once the MIG calibrates
//   BTNC        run again
//
// IP this design needs, generated in the Vivado GUI (see docs/TASK1_howto.md):
//   clk_wiz_0   clk_in1 100 MHz, clk_out1 200 MHz, clk_out2 100 MHz, locked
//   ddr         MIG 7-series for MT47H64M16HR-25E
// plus rtl/ram2ddr_fixed.vhd from the tutorial, added as a VHDL source.
//
// A full pass is 2^26 accesses at roughly 30 cycles each, so expect about
// 20 seconds per pass and 40 seconds for write-then-read. The board is not
// hung; watch LED[0].
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module ddr_sweep_top #(
    parameter integer ADDR_W = 26,          // 2^26 words x 16 bits = 128 MiB
    parameter integer DATA_W = 16
) (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,
    input  wire        BTNC,
    input  wire [15:0] SW,
    output reg  [15:0] LED,
    output wire        CA, CB, CC, CD, CE, CF, CG, DP,
    output reg  [7:0]  AN,

    // ---- DDR2 pins: constrained by the MIG's own generated XDC ----
    output wire [12:0] ddr2_addr,
    output wire [2:0]  ddr2_ba,
    output wire        ddr2_ras_n,
    output wire        ddr2_cas_n,
    output wire        ddr2_we_n,
    output wire [0:0]  ddr2_ck_p,
    output wire [0:0]  ddr2_ck_n,
    output wire [0:0]  ddr2_cke,
    output wire [0:0]  ddr2_cs_n,
    output wire [1:0]  ddr2_dm,
    output wire [0:0]  ddr2_odt,
    inout  wire [15:0] ddr2_dq,
    inout  wire [1:0]  ddr2_dqs_p,
    inout  wire [1:0]  ddr2_dqs_n
);

    //------------------------------------------------------------- clocking
    // clk_out1 MUST be 200 MHz. The MIG's internal PLL multiplies up from
    // sys_clk_i, and at 100 MHz in it cannot reach the 800 MHz minimum VCO
    // frequency -- implementation fails with a PLL error that does not
    // mention the clock at all. 200 MHz is also what IDELAYCTRL needs, since
    // the MIG is configured to take its reference clock from the system clock.
    wire clk200, clk100, locked;

    clk_wiz_0 u_clk (
        .clk_in1  (CLK100MHZ),
        .reset    (~CPU_RESETN),
        .clk_out1 (clk200),
        .clk_out2 (clk100),
        .locked   (locked)
    );

    reg [3:0] rst_sync = 4'hF;
    always @(posedge clk100 or negedge locked) begin
        if (!locked) rst_sync <= 4'hF;
        else         rst_sync <= {rst_sync[2:0], ~CPU_RESETN};
    end
    wire rst = rst_sync[3];

    //------------------------------------------------------- the DDR2 wrapper
    wire [26:0] ram_a;
    wire [15:0] ram_dq_i, ram_dq_o;
    wire        ram_cen, ram_oen, ram_wen;
    wire        ram_ack_raw, calib_raw;
    wire [7:0]  ram_dbg;                // wrapper FSM + MIG ready flags, for LEDs

    ram2ddr u_ram (
        .clk_200MHz_i  (clk200),
        .rst_i         (~locked),       // active high
        .device_temp_i (12'd0),         // no temperature compensation on the bench

        .ram_a         (ram_a),
        .ram_dq_i      (ram_dq_i),
        .ram_dq_o      (ram_dq_o),
        .ram_cen       (ram_cen),
        .ram_oen       (ram_oen),
        .ram_wen       (ram_wen),
        .ram_ub        (1'b0),          // 16-bit accesses: both bytes enabled
        .ram_lb        (1'b0),

        .calib_o       (calib_raw),
        .ram_ack_o     (ram_ack_raw),
        .dbg_o         (ram_dbg),

        .ddr2_addr     (ddr2_addr),
        .ddr2_ba       (ddr2_ba),
        .ddr2_ras_n    (ddr2_ras_n),
        .ddr2_cas_n    (ddr2_cas_n),
        .ddr2_we_n     (ddr2_we_n),
        .ddr2_ck_p     (ddr2_ck_p),
        .ddr2_ck_n     (ddr2_ck_n),
        .ddr2_cke      (ddr2_cke),
        .ddr2_cs_n     (ddr2_cs_n),
        .ddr2_dm       (ddr2_dm),
        .ddr2_odt      (ddr2_odt),
        .ddr2_dq       (ddr2_dq),
        .ddr2_dqs_p    (ddr2_dqs_p),
        .ddr2_dqs_n    (ddr2_dqs_n)
    );

    //--------------------------------------------------------- the adapter
    wire                mem_req, mem_we, mem_ack;
    wire [ADDR_W-1:0]   mem_addr;
    wire [DATA_W-1:0]   mem_wdata, mem_rdata;
    wire                ddr_ready, ddr_timeout;
    wire [1:0]          ddr_timeout_in;

    ddr_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W)) u_if (
        .clk         (clk100),
        .rst         (rst),
        .req         (mem_req),
        .we          (mem_we),
        .addr        (mem_addr),
        .wdata       (mem_wdata),
        .rdata       (mem_rdata),
        .ack         (mem_ack),
        .ready       (ddr_ready),
        .timeout     (ddr_timeout),
        .timeout_in  (ddr_timeout_in),
        .ram_a       (ram_a),
        .ram_dq_i    (ram_dq_i),
        .ram_dq_o    (ram_dq_o),
        .ram_cen     (ram_cen),
        .ram_oen     (ram_oen),
        .ram_wen     (ram_wen),
        .ram_ack_raw (ram_ack_raw),
        .calib_raw   (calib_raw)
    );

    //------------------------------------------------------------- button
    reg  [19:0] db       = 20'd0;
    reg         b_meta   = 1'b0;
    reg         b_sync   = 1'b0;
    reg         b_stable = 1'b0;
    reg         b_prev   = 1'b0;
    always @(posedge clk100) begin
        b_meta <= BTNC;
        b_sync <= b_meta;
        if (b_sync != b_stable) begin
            db <= db + 20'd1;
            if (&db) b_stable <= b_sync;
        end else begin
            db <= 20'd0;
        end
        b_prev <= b_stable;
    end
    wire btn_rise = b_stable & ~b_prev;

    // Start only once the MIG reports calibrated, so the cycle counters --
    // and therefore the bandwidth -- never include calibration time.
    //
    // "Calibrated" must be FRESH, i.e. seen low and then high again after
    // reset. CPU_RESETN also resets clk_wiz_0, which stops every clock,
    // including the MIG's ui_clk. The MIG's reset asserts, but its
    // init_calib_complete register clears synchronously and so stays HIGH
    // until ui_clk restarts (the MIG's PLL has to relock first). Our 100 MHz
    // clock comes back sooner, sees the stale '1', and starts the sweep while
    // the MIG is re-calibrating. The first access then outlasts ddr_if's
    // ~655 us timeout. Measured on the board: timeout at address 0, wrapper
    // idle, MIG ready afterwards. It only happened after CPU RESET, never
    // straight after programming, when every register starts at 0.
    reg  cal_seen_low = 1'b0;
    always @(posedge clk100) begin
        if (rst)             cal_seen_low <= 1'b0;
        else if (!ddr_ready) cal_seen_low <= 1'b1;
    end
    wire ddr_ready_fresh = ddr_ready & cal_seen_low;

    reg  ran = 1'b0;
    wire start = ((~ran | btn_rise) & ddr_ready_fresh) & ~rst;
    always @(posedge clk100) begin
        if (rst)        ran <= 1'b0;
        else if (start) ran <= 1'b1;
    end

    //---------------------------------------------------------- the controller
    // SW[9] picks the address range. A full 128 MiB pass is about 20 seconds,
    // which is painful to debug against; the short range is 2^20 words
    // (2 MiB) and finishes in well under a second. Measure cycles-per-access
    // on the short range first, then switch to the full sweep for Task 1.3.
    //
    // It also guards the counters. wr_cycles and rd_cycles are 32 bits, so a
    // full pass overflows above roughly 64 cycles per access. Knowing the
    // real figure from the short range tells you whether the full-sweep
    // number can be trusted or has wrapped.
    localparam integer SHORT_W = 20;
    wire [ADDR_W-1:0] a_end = SW[9] ? {ADDR_W{1'b1}}
                                    : {{(ADDR_W-SHORT_W){1'b0}}, {SHORT_W{1'b1}}};

    wire        busy, done, pass;
    wire [31:0] err_count, wr_cycles, rd_cycles;

    mem_ctrl #(.DATA_W(DATA_W), .ADDR_W(ADDR_W)) u_ctrl (
        .clk       (clk100),
        .rst       (rst),
        .start     (start),
        .pattern   (SW[2:0]),
        .op_write  (SW[3]),
        .op_read   (SW[4]),
        .loop      (SW[5]),
        .a_start   ({ADDR_W{1'b0}}),
        .a_end     (a_end),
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
        LED[1]    = done;
        LED[2]    = pass;
        LED[3]    = ddr_ready_fresh;
        LED[4]    = ddr_timeout;
        // DEBUG: after a timeout the error count means nothing (the sweep never
        // finished), so the LEDs show where the access got stuck instead:
        //   LED[6:5]  1 = ack stuck high (SETUP), 2 = ack never rose (ACCESS)
        //   LED[10:8] wrapper FSM state  0 Idle 1 WrD0 2 WrD1 3 WrCmd
        //                                4 RdCmd 5 RdWait 6 WaitCen
        //   LED[11] app_rdy  LED[12] app_wdf_rdy  LED[13] CEN seen by wrapper
        //   LED[14] wrapper ack  LED[15] MIG ui_clk_sync_rst
        LED[6:5]  = ddr_timeout ? ddr_timeout_in : 2'b00;
        LED[15:8] = ddr_timeout ? ram_dbg : err_count[7:0];
    end

    //------------------------------------------------- seven-segment display
    // After a timeout the display shows the word address that got stuck.
    wire [31:0] shown = ddr_timeout ? {{(32-ADDR_W){1'b0}}, mem_addr}
                      : (SW[8] ? rd_cycles : wr_cycles);

    reg [17:0] refresh = 18'd0;
    always @(posedge clk100) refresh <= refresh + 18'd1;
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
