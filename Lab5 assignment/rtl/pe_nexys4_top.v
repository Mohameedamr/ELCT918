//============================================================================
// pe_nexys4_top.v -- Nexys 4 DDR demonstration wrapper
// ELCT918 Lab Assignment 5, Topic 1
//
// Runs the row-stationary PE on the board with the worked example from the
// report, so the displayed results can be checked against a hand calculation:
//
//     ifmap   x  = [1, 2, 0, 3, 4]
//     filter0 w0 = [1, 2, 3]
//     filter1 w1 = [10, 20, 30]
//     expected psums: 5, 50, 11, 110, 18, 180
//
// Controls
//   CPU_RESETN   reset (active low, the red button)
//   BTNC         re-run the convolution
//   SW[2:0]      which of the six results to display
//   SW[7]        zero gating enable
//
// Display
//   digits 3..0  the selected partial sum, in hex
//   digit  4     the index of the result being shown
//   LED[0]       busy
//   LED[1]       done
//   LED[2]       all six results match the expected values
//   LED[3]       gating enabled
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module pe_nexys4_top (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,
    input  wire        BTNC,
    input  wire [7:0]  SW,
    output reg  [3:0]  LED,
    output wire        CA, CB, CC, CD, CE, CF, CG, DP,
    output reg  [7:0]  AN
);

    localparam integer DW    = 16;
    localparam integer S_VAL = 3;
    localparam integer P_VAL = 2;
    localparam integer W_VAL = 5;
    localparam integer E_VAL = W_VAL - S_VAL + 1;   // 3 windows
    localparam integer NRES  = E_VAL * P_VAL;       // 6 results

    //------------------------------------------------------------------
    // Reset synchroniser. CPU_RESETN is already active low.
    //------------------------------------------------------------------
    reg [2:0] rst_sync;
    wire      rst_n = rst_sync[2];
    always @(posedge CLK100MHZ)
        rst_sync <= {rst_sync[1:0], CPU_RESETN};

    //------------------------------------------------------------------
    // Button debounce, about 10 ms at 100 MHz
    //------------------------------------------------------------------
    reg [19:0] db_cnt;
    reg        btn_meta, btn_sync, btn_stable, btn_prev;

    always @(posedge CLK100MHZ) begin
        btn_meta <= BTNC;
        btn_sync <= btn_meta;
        if (btn_sync != btn_stable) begin
            db_cnt <= db_cnt + 20'd1;
            if (&db_cnt) btn_stable <= btn_sync;
        end else begin
            db_cnt <= 20'd0;
        end
        btn_prev <= btn_stable;
    end

    wire btn_rise = btn_stable & ~btn_prev;

    //------------------------------------------------------------------
    // Constant data. Vivado turns these into initialised LUT ROMs.
    //------------------------------------------------------------------
    reg signed [DW-1:0] ifmap_rom [0:W_VAL-1];
    reg signed [DW-1:0] filt_rom  [0:P_VAL*S_VAL-1];
    reg signed [DW-1:0] exp_rom   [0:NRES-1];

    initial begin
        ifmap_rom[0] = 16'sd1;
        ifmap_rom[1] = 16'sd2;
        ifmap_rom[2] = 16'sd0;      // the zero that exercises gating
        ifmap_rom[3] = 16'sd3;
        ifmap_rom[4] = 16'sd4;

        filt_rom[0]  = 16'sd1;      // w(0,0..2)
        filt_rom[1]  = 16'sd2;
        filt_rom[2]  = 16'sd3;
        filt_rom[3]  = 16'sd10;     // w(1,0..2)
        filt_rom[4]  = 16'sd20;
        filt_rom[5]  = 16'sd30;

        exp_rom[0]   = 16'sd5;
        exp_rom[1]   = 16'sd50;
        exp_rom[2]   = 16'sd11;
        exp_rom[3]   = 16'sd110;
        exp_rom[4]   = 16'sd18;
        exp_rom[5]   = 16'sd180;
    end

    //------------------------------------------------------------------
    // PE interface
    //------------------------------------------------------------------
    reg                  filt_we;
    reg  [7:0]           filt_waddr;
    reg  signed [DW-1:0] filt_wdata;
    reg                  start;
    wire                 busy, done;
    wire                 ifmap_req;
    reg  signed [DW-1:0] ifmap_data;
    wire                 psum_valid;
    wire [4:0]           psum_k;
    wire signed [DW-1:0] psum_out;

    reg [3:0] src_idx;
    reg [3:0] res_idx;
    reg [3:0] load_idx;

    always @(*) ifmap_data = ifmap_rom[src_idx];

    eyeriss_rs_pe #(.DW(DW)) pe (
        .clk        (CLK100MHZ),
        .rst_n      (rst_n),
        .cfg_s      (S_VAL[4:0]),
        .cfg_p      (P_VAL[4:0]),
        .cfg_e      (E_VAL[7:0]),
        .cfg_shift  (5'd0),
        .cfg_gate_en(SW[7]),
        .filt_we    (filt_we),
        .filt_waddr (filt_waddr),
        .filt_wdata (filt_wdata),
        .start      (start),
        .busy       (busy),
        .done       (done),
        .ifmap_req  (ifmap_req),
        .ifmap_valid(1'b1),
        .ifmap_data (ifmap_data),
        .psum_valid (psum_valid),
        .psum_k     (psum_k),
        .psum_out   (psum_out)
    );

    //------------------------------------------------------------------
    // Sequencer: load the filter scratchpad, run, collect the results
    //------------------------------------------------------------------
    localparam [1:0] T_IDLE = 2'd0,
                     T_LOAD = 2'd1,
                     T_RUN  = 2'd2,
                     T_DONE = 2'd3;

    reg [1:0]  tstate;
    reg        all_match;
    reg        ran_once;
    reg signed [DW-1:0] res_mem [0:7];

    integer j;

    always @(posedge CLK100MHZ) begin
        if (!rst_n) begin
            tstate     <= T_IDLE;
            filt_we    <= 1'b0;
            filt_waddr <= 8'd0;
            filt_wdata <= {DW{1'b0}};
            start      <= 1'b0;
            src_idx    <= 4'd0;
            res_idx    <= 4'd0;
            load_idx   <= 4'd0;
            all_match  <= 1'b1;
            ran_once   <= 1'b0;
            for (j = 0; j < 8; j = j + 1)
                res_mem[j] <= {DW{1'b0}};
        end else begin
            start   <= 1'b0;
            filt_we <= 1'b0;

            // The PE pulls one ifmap value per request.
            if (ifmap_req)
                src_idx <= src_idx + 4'd1;

            // Capture each partial sum and check it as it arrives.
            if (psum_valid) begin
                res_mem[res_idx[2:0]] <= psum_out;
                if (psum_out != exp_rom[res_idx])
                    all_match <= 1'b0;
                res_idx <= res_idx + 4'd1;
            end

            case (tstate)
                T_IDLE: begin
                    // Run once automatically after reset, then on BTNC.
                    if (!ran_once || btn_rise) begin
                        src_idx   <= 4'd0;
                        res_idx   <= 4'd0;
                        load_idx  <= 4'd0;
                        all_match <= 1'b1;
                        ran_once  <= 1'b1;
                        tstate    <= T_LOAD;
                    end
                end

                T_LOAD: begin
                    filt_we    <= 1'b1;
                    filt_waddr <= {4'd0, load_idx};
                    filt_wdata <= filt_rom[load_idx];
                    load_idx   <= load_idx + 4'd1;
                    if (load_idx == P_VAL*S_VAL - 1) begin
                        start  <= 1'b1;
                        tstate <= T_RUN;
                    end
                end

                T_RUN: begin
                    if (done)
                        tstate <= T_DONE;
                end

                T_DONE: begin
                    if (btn_rise)
                        tstate <= T_IDLE;
                end

                default: tstate <= T_IDLE;
            endcase
        end
    end

    //------------------------------------------------------------------
    // Status LEDs
    //------------------------------------------------------------------
    always @(*) begin
        LED[0] = busy;
        LED[1] = (tstate == T_DONE);
        LED[2] = (tstate == T_DONE) & all_match;
        LED[3] = SW[7];
    end

    //------------------------------------------------------------------
    // Seven-segment display, scanned at about 1.5 kHz per digit
    //------------------------------------------------------------------
    reg [17:0] refresh;
    always @(posedge CLK100MHZ)
        refresh <= refresh + 18'd1;

    wire [2:0] digit = refresh[17:15];
    wire [2:0] sel   = SW[2:0];

    wire signed [DW-1:0] shown = res_mem[sel];

    reg [3:0] nib;
    always @(*) begin
        case (digit)
            3'd0: nib = shown[3:0];
            3'd1: nib = shown[7:4];
            3'd2: nib = shown[11:8];
            3'd3: nib = shown[15:12];
            3'd4: nib = {1'b0, sel};
            default: nib = 4'h0;
        endcase
        // Digits 5 to 7 are left blank rather than showing leading zeros.
        AN = (digit > 3'd4) ? 8'hFF : ~(8'd1 << digit);
    end

    reg [6:0] seg;
    always @(*) begin
        case (nib)                 // common anode: a lit segment is 0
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

    // seg[0] is segment a and seg[6] is segment g, so the concatenation must
    // run from CG down to CA. Writing it the other way round mirrors every
    // glyph and the display becomes unreadable.
    assign {CG, CF, CE, CD, CC, CB, CA} = seg;
    assign DP = 1'b1;

endmodule

`default_nettype wire
