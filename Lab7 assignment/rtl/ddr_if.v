//============================================================================
// ddr_if.v -- req/ack adapter between mem_ctrl and the ram2ddr wrapper
// ELCT918 Lab Assignment 7, Task 1.2
//
// This is the DDR2 counterpart of bram_if.v. Both present mem_ctrl with the
// same four-phase request/acknowledge port, so the identical controller, the
// identical data patterns and the identical cycle counters drive a 1-cycle
// block RAM and a DDR2 that takes tens of cycles. That is what makes the
// Task 2.4 / Task 1.4 bandwidth comparison a measurement of the memories
// rather than of two different controllers.
//
// Two things make this harder than bram_if:
//
// 1. CLOCK DOMAIN CROSSING. ram2ddr runs its state machine in the MIG's
//    ui_clk domain (150 MHz for a 300 MHz memory clock at a 2:1 PHY ratio),
//    not in our 100 MHz domain. Its own header says ram_ack_o must be
//    synchronised with two flops before use. calib_o likewise. The wrapper
//    already synchronises the signals going the other way -- it registers
//    ram_a, ram_dq_i and the enables through its own 2-flop synchroniser as
//    one bus, so they cannot skew relative to each other.
//    ram_dq_o is not synchronised here and does not need to be: it is stable
//    long before ack rises and stays stable until the access is released, so
//    the synchronised ack is a safe qualifier for sampling it.
//
// 2. THE WRAPPER'S OWN PROTOCOL is not the same four-phase handshake.
//    It wants the address and data presented with all enables inactive for a
//    setup period, and only then the enables asserted:
//
//      setup : drive ram_a / ram_dq_i, CEN = OEN = WEN = 1,
//              wait GAP cycles and until ack is low
//      access: assert CEN and (WEN for a write | OEN for a read),
//              hold until ack rises; for a read, sample ram_dq_o now
//      release: enables back to 1
//
//    This module runs that sequence internally and shows mem_ctrl the plain
//    handshake it expects, so mem_ctrl needs no knowledge of either memory.
//
// A stuck access is caught rather than hung on: if ack never arrives within
// TIMEOUT cycles the bus is released and `timeout` is raised, which the top
// level shows on an LED. A hung DDR2 is the single most common failure in
// this lab, and a design that freezes silently tells you nothing.
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module ddr_if #(
    parameter integer ADDR_W  = 26,          // 2^26 words of 16 bits = 128 MiB
    parameter integer DATA_W  = 16,
    parameter integer GAP     = 4,           // 40 ns address/data setup
    parameter [15:0]  TIMEOUT = 16'hFFFF     // ~655 us before giving up
) (
    input  wire                 clk,         // 100 MHz user clock
    input  wire                 rst,

    // ---- user side: identical in shape to bram_if ----
    input  wire                 req,
    input  wire                 we,
    input  wire [ADDR_W-1:0]    addr,
    input  wire [DATA_W-1:0]    wdata,
    output reg  [DATA_W-1:0]    rdata,
    output reg                  ack,
    output wire                 ready,       // MIG calibration complete
    output reg                  timeout,
    output reg  [1:0]           timeout_in,  // 1 = SETUP (ack stuck high), 2 = ACCESS (ack never rose)

    // ---- ram2ddr side ----
    output reg  [26:0]          ram_a,
    output reg  [15:0]          ram_dq_i,
    input  wire [15:0]          ram_dq_o,
    output reg                  ram_cen,
    output reg                  ram_oen,
    output reg                  ram_wen,
    input  wire                 ram_ack_raw, // ui_clk domain -- synchronised here
    input  wire                 calib_raw    // ui_clk domain -- synchronised here
);

    //------------------------------------------------- clock domain crossing
    reg [1:0] ack_sync = 2'b00;
    reg [1:0] cal_sync = 2'b00;
    always @(posedge clk) begin
        ack_sync <= {ack_sync[0], ram_ack_raw};
        cal_sync <= {cal_sync[0], calib_raw};
    end
    wire ack_s = ack_sync[1];
    wire cal_s = cal_sync[1];
    assign ready = cal_s;

    // word address -> byte address: the DDR2 is byte addressed and every
    // access here is one 16-bit word, so the word index is shifted up by one
    // and ram_ub / ram_lb are both held low at the top level.
    wire [26:0] byte_addr = {{(27-ADDR_W){1'b0}}, addr} << 1;

    //--------------------------------------------------------------- the FSM
    localparam [2:0] S_IDLE    = 3'd0,
                     S_SETUP   = 3'd1,
                     S_ACCESS  = 3'd2,
                     S_RELEASE = 3'd3,
                     S_TIMEOUT = 3'd4;

    reg [2:0]  st  = S_IDLE;
    reg [15:0] cnt = 16'd0;
    reg        we_r = 1'b0;

    always @(posedge clk) begin
        if (rst) begin
            st       <= S_IDLE;
            cnt      <= 16'd0;
            ack      <= 1'b0;
            timeout  <= 1'b0;
            timeout_in <= 2'd0;
            rdata    <= {DATA_W{1'b0}};
            ram_a    <= 27'd0;
            ram_dq_i <= 16'd0;
            ram_cen  <= 1'b1;
            ram_oen  <= 1'b1;
            ram_wen  <= 1'b1;
            we_r     <= 1'b0;
        end else begin
            case (st)

            S_IDLE: begin
                ack     <= 1'b0;
                ram_cen <= 1'b1;
                ram_oen <= 1'b1;
                ram_wen <= 1'b1;
                // Nothing is attempted before calibration completes. The top
                // level also holds mem_ctrl's start until ready, so the
                // cycle counters never include calibration time -- that
                // would corrupt the bandwidth figure by milliseconds.
                if (req && cal_s) begin
                    ram_a    <= byte_addr;
                    ram_dq_i <= wdata;
                    we_r     <= we;
                    cnt      <= 16'd0;
                    st       <= S_SETUP;
                end
            end

            S_SETUP: begin                      // address valid, enables idle
                if (cnt >= GAP && !ack_s) begin
                    ram_cen <= 1'b0;
                    if (we_r) ram_wen <= 1'b0;
                    else      ram_oen <= 1'b0;
                    cnt <= 16'd0;
                    st  <= S_ACCESS;
                end else if (cnt != TIMEOUT) begin
                    cnt <= cnt + 16'd1;
                end else begin
                    timeout_in <= 2'd1;
                    st <= S_TIMEOUT;
                end
            end

            S_ACCESS: begin                     // hold until the wrapper acks
                if (ack_s) begin
                    rdata   <= ram_dq_o;        // valid now, for a read
                    ram_cen <= 1'b1;
                    ram_oen <= 1'b1;
                    ram_wen <= 1'b1;
                    ack     <= 1'b1;
                    st      <= S_RELEASE;
                end else if (cnt != TIMEOUT) begin
                    cnt <= cnt + 16'd1;
                end else begin
                    timeout_in <= 2'd2;
                    st <= S_TIMEOUT;
                end
            end

            S_RELEASE: begin                    // four-phase: ack falls after req
                if (!req) begin
                    ack <= 1'b0;
                    st  <= S_IDLE;
                end
            end

            S_TIMEOUT: begin                    // release the bus and latch it
                ram_cen <= 1'b1;
                ram_oen <= 1'b1;
                ram_wen <= 1'b1;
                ack     <= 1'b0;
                timeout <= 1'b1;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
