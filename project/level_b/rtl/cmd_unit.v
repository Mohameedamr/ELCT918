`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// cmd_unit : our own small instruction set over UART (control path)
// ELCT918 project, Level B (host link)
//
// Every command is one opcode byte plus fixed arguments (big endian).
// Every command gets a reply, so the PC always knows the board is alive.
//
//   'P' 50                     ping          -> "E918"
//   'S' 53                     status        -> 21 bytes (see accel_link_core)
//   'Z' 5A                     clear counters-> 'K'
//   'C' 43 idx val[15:0]       set config register idx (0..15)        -> 'K'
//   'R' 52                     run the layer -> 'K', or 'B' if it is busy
//   'M' 4D buf addr[23:0] n[15:0]
//                              read n words of buffer buf (0 ifmap, 1 weights,
//                              2 bias, 3 output) starting at addr -> n words,
//                              little endian, 2 bytes each (4 for the bias)
//   'D' 44 dst src[23:0] n[15:0]
//                              copy n words from DDR2 word address src into the
//                              ifmap (dst 0) or weight (dst 1) buffer, from address 0
//                              -> 'K' when the copy is finished
//   anything else              -> '?'
// -----------------------------------------------------------------------------
module cmd_unit #(
    parameter integer STATUS_BYTES = 25
)(
    input             clk,
    input             rst_n,   // synchronous, active low
    // UART
    input      [7:0]  rx_data,
    input             rx_valid,
    output reg [7:0]  tx_data,
    output reg        tx_start,
    input             tx_busy,
    // to the rest of the design
    output reg        clr,              // clear counters (pulse)
    output reg        cfg_we,
    output reg [3:0]  cfg_idx,
    output reg [15:0] cfg_val,
    output reg        run,              // start the layer (pulse)
    input             acc_busy,
    input  [8*STATUS_BYTES-1:0] status,
    output reg [1:0]  rd_buf,
    output reg [23:0] rd_addr,
    input      [31:0] rd_data,          // valid 2 clocks after rd_addr / rd_buf
    output reg        copy_go,          // 'D': start a DDR2 -> buffer copy (pulse)
    output reg        copy_dst,
    output reg [23:0] copy_src,
    output reg [15:0] copy_n,
    input             copy_busy
);
    localparam S_OP = 3'd0, S_ARG = 3'd1, S_EXEC = 3'd2, S_SEND = 3'd3,
               S_SENT = 3'd4, S_RD = 3'd5, S_RDW = 3'd6, S_CPY = 3'd7;
    reg [2:0]  state;
    reg [7:0]  op;
    reg [47:0] arg;
    reg [2:0]  nargs;
    reg [8*STATUS_BYTES-1:0] txbuf;      // bytes to send, first byte on top
    reg [4:0]  txn;                       // bytes left in txbuf
    reg        reading;                   // S_SEND returns to the 'M' loop
    reg [15:0] rcount;
    reg [1:0]  wait_c;

    function [2:0] n_args;
        input [7:0] o;
        case (o)
            8'h43: n_args = 3'd3;   // C
            8'h4D: n_args = 3'd6;   // M
            8'h44: n_args = 3'd6;   // D
            default: n_args = 3'd0;
        endcase
    endfunction

    // put a short reply at the top of txbuf
    task reply1(input [7:0] b);
        begin txbuf <= {b, {(8*STATUS_BYTES-8){1'b0}}}; txn <= 1; state <= S_SEND; end
    endtask

    always @(posedge clk) begin
        tx_start <= 1'b0;
        clr      <= 1'b0;
        cfg_we   <= 1'b0;
        run      <= 1'b0;
        copy_go  <= 1'b0;
        if (!rst_n) begin
            state <= S_OP; reading <= 1'b0; txn <= 0;
        end else case (state)
            S_OP: if (rx_valid) begin
                op    <= rx_data;
                nargs <= n_args(rx_data);
                arg   <= 0;
                state <= (n_args(rx_data) == 0) ? S_EXEC : S_ARG;
            end
            S_ARG: if (rx_valid) begin
                arg   <= {arg[39:0], rx_data};
                nargs <= nargs - 1;
                if (nargs == 1) state <= S_EXEC;
            end
            S_EXEC: case (op)
                8'h50: begin txbuf <= {"E918", {(8*STATUS_BYTES-32){1'b0}}}; txn <= 4; state <= S_SEND; end
                8'h53: begin txbuf <= status; txn <= STATUS_BYTES; state <= S_SEND; end
                8'h5A: begin clr <= 1'b1; reply1("K"); end
                8'h43: begin
                    cfg_we <= 1'b1; cfg_idx <= arg[19:16]; cfg_val <= arg[15:0];
                    reply1("K");
                end
                8'h52: if (acc_busy) reply1("B");
                       else begin run <= 1'b1; reply1("K"); end
                8'h4D: begin
                    rd_buf  <= arg[41:40];
                    rd_addr <= arg[39:16];
                    rcount  <= arg[15:0];
                    reading <= 1'b1;
                    state   <= (arg[15:0] == 0) ? S_OP : S_RD;
                    if (arg[15:0] == 0) reading <= 1'b0;
                end
                8'h44: begin
                    copy_dst <= arg[40];
                    copy_src <= arg[39:16];
                    copy_n   <= arg[15:0];
                    copy_go  <= 1'b1;
                    wait_c   <= 0;
                    state    <= S_CPY;
                end
                default: reply1("?");
            endcase
            // ---- 'D': wait until the copy has finished
            S_CPY: if (wait_c != 2'd3) wait_c <= wait_c + 1;   // copy_busy rises first
                   else if (!copy_busy) reply1("K");
            // ---- 'M': read one word, then send its bytes
            S_RD:  begin wait_c <= 0; state <= S_RDW; end
            S_RDW: if (wait_c == 2'd2) begin
                       if (rd_buf == 2'd2) begin
                           txbuf <= {rd_data[7:0], rd_data[15:8], rd_data[23:16], rd_data[31:24],
                                     {(8*STATUS_BYTES-32){1'b0}}};
                           txn <= 4;
                       end else begin
                           txbuf <= {rd_data[7:0], rd_data[15:8], {(8*STATUS_BYTES-16){1'b0}}};
                           txn <= 2;
                       end
                       state <= S_SEND;
                   end else wait_c <= wait_c + 1;
            // ---- send txbuf, one byte at a time
            S_SEND: if (txn == 0) begin
                        if (reading) begin
                            if (rcount == 1) begin reading <= 1'b0; state <= S_OP; end
                            else begin rcount <= rcount - 1; rd_addr <= rd_addr + 1; state <= S_RD; end
                        end else state <= S_OP;
                    end else if (!tx_busy) begin
                        tx_data  <= txbuf[8*STATUS_BYTES-1 -: 8];
                        tx_start <= 1'b1;
                        txbuf    <= txbuf << 8;
                        txn      <= txn - 1;
                        state    <= S_SENT;
                    end
            S_SENT: state <= S_SEND;            // give uart_tx one clock to raise busy
            default: state <= S_OP;
        endcase
    end
endmodule
