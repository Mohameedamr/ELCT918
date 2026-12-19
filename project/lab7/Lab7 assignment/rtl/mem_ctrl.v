//============================================================================
// mem_ctrl.v -- generic memory traffic controller
// ELCT918 Lab Assignment 7, Tasks 1.2, 2.3 and 3
//
// One controller, used three times:
//   Task 2.3  point it at the block RAM, sweep, count mismatches
//   Task 1.2  point it at the ram2ddr wrapper, sweep 128 MiB, count mismatches
//   Task 3    set loop = 1 and let it run forever while power is measured
//
// It talks to memory through a four-phase request/acknowledge handshake, the
// same protocol ram2ddr uses. Nothing here waits a fixed number of cycles, so
// the identical controller drives a 1-cycle block RAM and a DDR2 that takes
// tens of cycles per access.
//
//   req  ___|-----------|_______      controller asserts, holds until ack
//   ack  _______|-----------|___      memory answers, drops after req drops
//
// Data patterns, selected at run time so that every Task 3 case runs on the
// same netlist:
//   0  all zeros          3  0x5555 / 0xAAAA alternating per word
//   1  all ones           4  pseudo-random (LFSR)
//   2  all-zeros / all-ones alternating per word
//   5  the address itself (best correctness test: catches stuck address bits)
//============================================================================

`timescale 1ns / 1ps
`default_nettype none

module mem_ctrl #(
    parameter integer DATA_W = 32,
    parameter integer ADDR_W = 14
) (
    input  wire                 clk,
    input  wire                 rst,        // synchronous, active high
    input  wire                 start,

    input  wire [2:0]           pattern,
    input  wire                 op_write,   // include a write pass
    input  wire                 op_read,    // include a read pass
    input  wire                 loop,       // 1 = never finish (Task 3)

    input  wire [ADDR_W-1:0]    a_start,
    input  wire [ADDR_W-1:0]    a_end,

    // ---- generic memory port, four-phase handshake ----
    output reg                  mem_req,
    output reg                  mem_we,
    output reg  [ADDR_W-1:0]    mem_addr,
    output reg  [DATA_W-1:0]    mem_wdata,
    input  wire [DATA_W-1:0]    mem_rdata,
    input  wire                 mem_ack,

    // ---- status ----
    output reg                  busy,
    output reg                  done,
    output reg                  pass,
    output reg  [31:0]          err_count,
    output reg  [31:0]          wr_cycles,
    output reg  [31:0]          rd_cycles
);

    localparam [2:0] S_IDLE   = 3'd0,
                     S_WR_REQ = 3'd1,
                     S_WR_ACK = 3'd2,
                     S_WR_FIN = 3'd3,
                     S_RD_REQ = 3'd4,
                     S_RD_ACK = 3'd5,
                     S_RD_FIN = 3'd6,
                     S_DONE   = 3'd7;

    reg [2:0]        st;
    reg [ADDR_W-1:0] a;
    reg [31:0]       lfsr;
    reg              check;      // only compare when we know what we wrote

    localparam [31:0] LFSR_SEED = 32'hACE1_2345;

    // 32-bit maximal-length LFSR, taps 32, 22, 2, 1. The low DATA_W bits are
    // used, so every width gets a different but repeatable sequence.
    function [31:0] lfsr_next;
        input [31:0] s;
        begin
            lfsr_next = {s[30:0], s[31] ^ s[21] ^ s[1] ^ s[0]};
        end
    endfunction

    function [DATA_W-1:0] pat;
        input [ADDR_W-1:0] ad;
        input [2:0]        sel;
        input [31:0]       lf;
        begin
            case (sel)
                3'd0:    pat = {DATA_W{1'b0}};
                3'd1:    pat = {DATA_W{1'b1}};
                3'd2:    pat = ad[0] ? {DATA_W{1'b1}} : {DATA_W{1'b0}};
                3'd3:    pat = ad[0] ? {(DATA_W/2){2'b10}}   // 0xAA..
                                     : {(DATA_W/2){2'b01}};  // 0x55..
                3'd4:    pat = lf[DATA_W-1:0];
                default: pat = ad;                            // address itself
            endcase
        end
    endfunction

    wire last = (a == a_end);

    always @(posedge clk) begin
        if (rst) begin
            st        <= S_IDLE;
            a         <= {ADDR_W{1'b0}};
            lfsr      <= LFSR_SEED;
            mem_req   <= 1'b0;
            mem_we    <= 1'b0;
            mem_addr  <= {ADDR_W{1'b0}};
            mem_wdata <= {DATA_W{1'b0}};
            busy      <= 1'b0;
            done      <= 1'b0;
            pass      <= 1'b0;
            check     <= 1'b0;
            err_count <= 32'd0;
            wr_cycles <= 32'd0;
            rd_cycles <= 32'd0;
        end else begin
            case (st)

            //--------------------------------------------------------------
            S_IDLE: begin
                mem_req <= 1'b0;
                busy    <= 1'b0;
                if (start) begin
                    a         <= a_start;
                    lfsr      <= LFSR_SEED;
                    err_count <= 32'd0;
                    wr_cycles <= 32'd0;
                    rd_cycles <= 32'd0;
                    done      <= 1'b0;
                    pass      <= 1'b0;
                    busy      <= 1'b1;
                    // Comparison only means something when this run wrote the
                    // data itself. A read-only power sweep skips it.
                    check     <= op_write & op_read;
                    st        <= op_write ? S_WR_REQ : S_RD_REQ;
                end
            end

            //-------------------------------------------------- write pass
            S_WR_REQ: begin
                wr_cycles <= wr_cycles + 32'd1;
                mem_addr  <= a;
                mem_wdata <= pat(a, pattern, lfsr);
                mem_we    <= 1'b1;
                mem_req   <= 1'b1;
                if (mem_ack) begin
                    mem_req <= 1'b0;
                    st      <= S_WR_ACK;
                end
            end

            S_WR_ACK: begin                     // req released, wait for ack low
                wr_cycles <= wr_cycles + 32'd1;
                mem_req   <= 1'b0;
                if (!mem_ack)
                    st <= S_WR_FIN;
            end

            S_WR_FIN: begin
                wr_cycles <= wr_cycles + 32'd1;
                lfsr      <= lfsr_next(lfsr);
                if (last) begin
                    a    <= a_start;
                    lfsr <= LFSR_SEED;          // read pass regenerates the
                    st   <= op_read ? S_RD_REQ  // same sequence
                                    : (loop ? S_WR_REQ : S_DONE);
                end else begin
                    a  <= a + 1'b1;
                    st <= S_WR_REQ;
                end
            end

            //--------------------------------------------------- read pass
            S_RD_REQ: begin
                rd_cycles <= rd_cycles + 32'd1;
                mem_addr  <= a;
                mem_we    <= 1'b0;
                mem_req   <= 1'b1;
                if (mem_ack) begin
                    if (check && (mem_rdata !== pat(a, pattern, lfsr)))
                        err_count <= err_count + 32'd1;
                    mem_req <= 1'b0;
                    st      <= S_RD_ACK;
                end
            end

            S_RD_ACK: begin
                rd_cycles <= rd_cycles + 32'd1;
                mem_req   <= 1'b0;
                if (!mem_ack)
                    st <= S_RD_FIN;
            end

            S_RD_FIN: begin
                rd_cycles <= rd_cycles + 32'd1;
                lfsr      <= lfsr_next(lfsr);
                if (last) begin
                    a    <= a_start;
                    lfsr <= LFSR_SEED;
                    if (loop) st <= op_write ? S_WR_REQ : S_RD_REQ;
                    else      st <= S_DONE;
                end else begin
                    a  <= a + 1'b1;
                    st <= S_RD_REQ;
                end
            end

            //--------------------------------------------------------------
            S_DONE: begin
                busy    <= 1'b0;
                done    <= 1'b1;
                pass    <= (err_count == 32'd0);
                mem_req <= 1'b0;
                // A fresh start restarts immediately rather than dropping
                // back to idle, so one button press is one new run.
                if (start) begin
                    a         <= a_start;
                    lfsr      <= LFSR_SEED;
                    err_count <= 32'd0;
                    wr_cycles <= 32'd0;
                    rd_cycles <= 32'd0;
                    done      <= 1'b0;
                    pass      <= 1'b0;
                    busy      <= 1'b1;
                    check     <= op_write & op_read;
                    st        <= op_write ? S_WR_REQ : S_RD_REQ;
                end
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
