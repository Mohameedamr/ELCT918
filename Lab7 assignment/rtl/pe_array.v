//============================================================================
// pe_array.v -- N_PE copies of the Lab 5 Eyeriss PE, for the device-limit sweep
// ELCT918 Lab Assignment 7, Task 4.2
//
// The only hard requirement of this module is that **synthesis must not be
// able to delete a single PE**. Three things make that true:
//
//   1. Every PE gets its own LFSR, seeded differently from the generate
//      index. Identical instances with identical inputs would be merged into
//      one by resource sharing, and the sweep would measure nothing.
//   2. Every PE's outputs feed an XOR reduction that reaches a top-level
//      port. An output that goes nowhere is an output that gets trimmed.
//   3. busy, done and psum_valid are folded into the reduction too, so the
//      control path survives as well as the datapath.
//
// Parameters
//   N_PE       how many PEs to build. This is what the sweep varies.
//   USE_DSP    1 = eyeriss_rs_pe      (multiply maps to DSP48E1)
//              0 = eyeriss_rs_pe_lut  (multiply forced into LUTs)
//   WITH_SPAD  1 = give every PE a private 1 Ki x 16 block RAM scratchpad,
//              which is step 5 of the task: the combined exploration.
//
// Shared versus per-PE logic: the filter-load counter and the start pulse are
// generated once at the top and broadcast, so the per-PE overhead is one
// LFSR and nothing else. Keeping the harness small matters, because every
// LUT it spends is a LUT the measurement wrongly attributes to the PEs.
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module pe_array #(
    parameter integer N_PE      = 4,
    parameter integer USE_DSP   = 1,
    parameter integer WITH_SPAD = 0,
    parameter integer DW        = 16
) (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,
    input  wire [15:0] SW,
    output wire [15:0] LED
);

    //------------------------------------------------------------------ reset
    reg [2:0] rst_sync = 3'b111;
    always @(posedge CLK100MHZ)
        rst_sync <= {rst_sync[1:0], ~CPU_RESETN};
    wire rst   = rst_sync[2];
    wire rst_n = ~rst;

    //---------------------------------------------------------- array signals
    wire [N_PE*DW-1:0] psum_bus;
    wire [N_PE-1:0]    valid_bus;
    wire [N_PE-1:0]    busy_bus;
    wire [N_PE-1:0]    done_bus;
    wire [N_PE*DW-1:0] spad_bus;

    //------------------------------------------------------- shared control
    // Phase 1: 256 cycles of filter loading. Phase 2: run, and restart the
    // moment the PEs report done, so the array never falls idle -- a PE that
    // has finished draws only leakage, which would make the Task 3 power
    // figure meaningless.
    reg [8:0] load_cnt = 9'd0;
    reg       loading  = 1'b1;

    always @(posedge CLK100MHZ) begin
        if (rst) begin
            load_cnt <= 9'd0;
            loading  <= 1'b1;
        end else if (loading) begin
            load_cnt <= load_cnt + 9'd1;
            if (load_cnt == 9'd255) loading <= 1'b0;
        end
    end

    wire       filt_we    = loading;
    wire [7:0] filt_waddr = load_cnt[7:0];

    // one kick when loading ends ...
    reg started = 1'b0;
    always @(posedge CLK100MHZ) begin
        if (rst)           started <= 1'b0;
        else if (~loading) started <= 1'b1;
    end
    wire first_start = ~loading & ~started;

    // ... then re-kick whenever the array finishes. done stays asserted until
    // start is seen, so redo self-clears one cycle after the restart.
    reg redo = 1'b0;
    always @(posedge CLK100MHZ) begin
        if (rst) redo <= 1'b0;
        else     redo <= ~loading & (|done_bus);
    end

    wire start = first_start | redo;

    //------------------------------------------- configuration from switches
    // Held constant during a run. Zero on the switches means "use the
    // default", so a board with all switches down still runs a full-size
    // 1-D convolution: S = 12, p = 4, E = 16.
    wire [4:0] cfg_s     = (SW[4:0] == 5'd0) ? 5'd12 : SW[4:0];
    wire [4:0] cfg_p     = (SW[9:5] == 5'd0) ? 5'd4  : SW[9:5];
    wire [7:0] cfg_e     = 8'd16;
    wire [4:0] cfg_shift = SW[14:10];
    wire       cfg_gate  = SW[15];

    //------------------------------------------------------------- the array
    genvar g;
    generate
        for (g = 0; g < N_PE; g = g + 1) begin : g_pe

            //---------------------------------------------------------- LFSR
            // 32-bit maximal-length LFSR, taps 32/22/2/1. The seed is mixed
            // with the index so no two PEs ever see the same stream. Bit 0
            // is forced high because an all-zero LFSR is a stuck state, and
            // the XOR mixing can otherwise land on zero for one index.
            localparam [31:0] SEED =
                (32'hACE1_2345 ^ (32'h9E37_79B9 * (g + 1))) | 32'h1;

            reg [31:0] lfsr = SEED;
            always @(posedge CLK100MHZ) begin
                if (rst) lfsr <= SEED;
                else     lfsr <= {lfsr[30:0],
                                  lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
            end

            wire signed [DW-1:0] rnd = lfsr[DW-1:0];

            //----------------------------------------------------------- PE
            wire                 pe_ifmap_req;   // the PE pulls; we always have data
            wire                 pe_busy, pe_done, pe_pvalid;
            wire [4:0]           pe_pk;
            wire signed [DW-1:0] pe_psum;

            if (USE_DSP != 0) begin : g_dsp
                eyeriss_rs_pe #(.DW(DW)) u_pe (
                    .clk(CLK100MHZ), .rst_n(rst_n),
                    .cfg_s(cfg_s), .cfg_p(cfg_p), .cfg_e(cfg_e),
                    .cfg_shift(cfg_shift), .cfg_gate_en(cfg_gate),
                    .filt_we(filt_we), .filt_waddr(filt_waddr),
                    .filt_wdata(rnd),
                    .start(start), .busy(pe_busy), .done(pe_done),
                    .ifmap_req(pe_ifmap_req), .ifmap_valid(1'b1),
                    .ifmap_data(rnd),
                    .psum_valid(pe_pvalid), .psum_k(pe_pk), .psum_out(pe_psum)
                );
            end else begin : g_lut
                eyeriss_rs_pe_lut #(.DW(DW)) u_pe (
                    .clk(CLK100MHZ), .rst_n(rst_n),
                    .cfg_s(cfg_s), .cfg_p(cfg_p), .cfg_e(cfg_e),
                    .cfg_shift(cfg_shift), .cfg_gate_en(cfg_gate),
                    .filt_we(filt_we), .filt_waddr(filt_waddr),
                    .filt_wdata(rnd),
                    .start(start), .busy(pe_busy), .done(pe_done),
                    .ifmap_req(pe_ifmap_req), .ifmap_valid(1'b1),
                    .ifmap_data(rnd),
                    .psum_valid(pe_pvalid), .psum_k(pe_pk), .psum_out(pe_psum)
                );
            end

            assign psum_bus[g*DW +: DW] = pe_psum ^ {{(DW-5){1'b0}}, pe_pk};
            assign valid_bus[g]         = pe_pvalid;
            assign busy_bus[g]          = pe_busy;
            assign done_bus[g]          = pe_done;

            //------------------------------------- private scratchpad (step 5)
            if (WITH_SPAD != 0) begin : g_spad
                wire [DW-1:0] spad_q;
                bram #(.DATA_W(DW), .DEPTH(1024), .INIT_FILE("")) u_spad (
                    .clk      (CLK100MHZ),
                    .w_en     (pe_pvalid),
                    .addr     (lfsr[9:0]),
                    .data_in  (pe_psum),
                    .data_out (spad_q)
                );
                assign spad_bus[g*DW +: DW] = spad_q;
            end else begin : g_nospad
                assign spad_bus[g*DW +: DW] = {DW{1'b0}};
            end

        end
    endgenerate

    //--------------------------------------------------------- XOR reduction
    // Everything the PEs produce collapses into one register that drives the
    // LEDs. This is the anchor that stops synthesis deleting PEs whose
    // outputs would otherwise be unobserved.
    integer j;
    reg [DW-1:0] mix;
    always @(*) begin
        mix = {DW{1'b0}};
        for (j = 0; j < N_PE; j = j + 1) begin
            mix = mix ^ psum_bus[j*DW +: DW] ^ spad_bus[j*DW +: DW];
        end
    end

    reg [DW-1:0] xor_acc = {DW{1'b0}};
    always @(posedge CLK100MHZ) begin
        if (rst)
            xor_acc <= {DW{1'b0}};
        else
            xor_acc <= xor_acc ^ mix
                       ^ {{(DW-3){1'b0}}, ^valid_bus, ^busy_bus, ^done_bus};
    end

    assign LED = xor_acc;

endmodule

`default_nettype wire
