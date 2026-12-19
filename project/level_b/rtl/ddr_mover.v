`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// ddr_mover : the DDR2 side of accel_link_core (Level B, weights in DDR2)
//
//  * Ethernet packets for buffer 3 go into DDR2: eth_loader hands over
//    {word address, word}; a 1024-entry FIFO absorbs a packet while the DDR2
//    (about 12 clocks per single-word write) catches up. If the PC sends too
//    fast the FIFO overflows and n_ovf counts it (the PC then sends slower).
//  * 'D' command: copy n words from DDR2 (from word address src) into the
//    ifmap (dst 0) or weight (dst 1) buffer, starting at buffer address 0.
//    One word at a time through Lab 7's ddr_if (four-phase req/ack).
// The DDR2 port has the same shape as Lab 7's ddr_if user port.
// -----------------------------------------------------------------------------
module ddr_mover (
    input             clk,
    input             rst_n,   // synchronous, active low
    input             clr,
    // from eth_loader (buffer 3 words)
    input             in_we,
    input      [23:0] in_addr,
    input      [15:0] in_data,
    // copy command
    input             copy_go,
    input             copy_dst,       // 0 ifmap, 1 weights
    input      [23:0] copy_src,
    input      [15:0] copy_n,
    output reg        copy_busy,
    // write port into the on-chip buffers
    output reg        buf_we,
    output reg        buf_sel,        // 0 ifmap, 1 weights
    output reg [15:0] buf_addr,
    output reg [15:0] buf_data,
    // DDR2 (ddr_if user side)
    output reg        ddr_req,
    output reg        ddr_we,
    output reg [25:0] ddr_addr,
    output reg [15:0] ddr_wdata,
    input      [15:0] ddr_rdata,
    input             ddr_ack,
    // status
    output reg [15:0] n_ovf,
    output     [10:0] fifo_used
);
    // ---------------- write FIFO: {addr, data}
    (* ram_style = "block" *) reg [39:0] fifo [0:1023];
    reg [10:0] wp, rp;
    assign fifo_used = wp - rp;
    wire full  = (fifo_used == 11'd1024);
    wire empty = (wp == rp);
    reg  [39:0] fq;
    always @(posedge clk) begin
        if (in_we && !full) fifo[wp[9:0]] <= {in_addr, in_data};
        fq <= fifo[rp[9:0]];
    end

    localparam IDLE = 3'd0, W_LOOK = 3'd1, W_REQ = 3'd2, W_DONE = 3'd3,
               C_REQ = 3'd4, C_DONE = 3'd5;
    reg [2:0]  st;
    reg [15:0] left, idx;

    always @(posedge clk) begin
        buf_we <= 1'b0;
        if (!rst_n) begin
            wp <= 0; rp <= 0; st <= IDLE; ddr_req <= 0; copy_busy <= 0; n_ovf <= 0;
        end else begin
            if (clr) n_ovf <= 0;
            if (in_we) begin
                if (full) n_ovf <= n_ovf + 1;
                else      wp <= wp + 1;
            end
            case (st)
            IDLE:
                if (copy_go) begin
                    copy_busy <= 1'b1; buf_sel <= copy_dst;
                    ddr_addr <= {2'b00, copy_src}; left <= copy_n; idx <= 0;
                    st <= (copy_n == 0) ? C_DONE : C_REQ;
                end else if (!empty) st <= W_LOOK;      // fq valid next clock
            W_LOOK: begin
                ddr_addr  <= {2'b00, fq[39:16]};
                ddr_wdata <= fq[15:0];
                ddr_we    <= 1'b1;
                ddr_req   <= 1'b1;
                st <= W_REQ;
            end
            W_REQ: if (ddr_ack) begin ddr_req <= 1'b0; st <= W_DONE; end
            W_DONE: if (!ddr_ack) begin rp <= rp + 1; st <= IDLE; end
            // ---- copy DDR2 -> buffer
            C_REQ: begin
                ddr_we <= 1'b0; ddr_req <= 1'b1;
                if (ddr_ack && ddr_req) begin
                    ddr_req  <= 1'b0;
                    buf_we   <= 1'b1;
                    buf_addr <= idx;
                    buf_data <= ddr_rdata;
                    st <= C_DONE;
                end
            end
            C_DONE: if (!ddr_ack) begin
                if (left <= 1) begin copy_busy <= 1'b0; st <= IDLE; end
                else begin
                    left <= left - 1; idx <= idx + 1; ddr_addr <= ddr_addr + 1; st <= C_REQ;
                end
            end
            default: st <= IDLE;
            endcase
        end
    end
endmodule
