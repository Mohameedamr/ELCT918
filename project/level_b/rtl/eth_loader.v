`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// eth_loader : puts the payload of good UDP packets into the accelerator buffers
// ELCT918 project, Level B (host link)
//
// Our packet format (the UDP payload, all made by host_run.py):
//   byte 0      magic 0xE9
//   byte 1      buffer id: 0 ifmap, 1 weights (16-bit words), 2 bias (32-bit words),
//               3 DDR2 (16-bit words; the address is a DDR2 word address)
//   byte 2-3    sequence number (big endian), +1 per packet
//   byte 4-6    word address of the first data word (big endian)
//   byte 7      reserved (0)
//   byte 8 ...  data words, little endian, 2 bytes (buffers 0, 1) or 4 bytes (2)
//
// The Lab 6 problem: udp_rx streams the payload out BEFORE the CRC is known.
// Fix used here: a 4 KiB byte FIFO with a TENTATIVE write side.
//   * payload bytes are written at  wr_commit + pl_addr  (not yet visible)
//   * pkt_good : wr_commit += length, and the length goes into a small queue
//   * pkt_bad  : nothing to undo; the next packet simply overwrites the bytes
// A reader takes committed packets out of the FIFO (1 byte per clock, 4 times
// faster than Ethernet delivers them), checks the header and writes the words.
// A packet that does not fit in the free space is dropped and counted.
// -----------------------------------------------------------------------------
module eth_loader (
    input             clk,
    input             rst_n,   // synchronous, active low
    input             clr,          // clear the counters
    // from udp_rx
    input      [7:0]  pl_data,
    input             pl_valid,
    input      [10:0] pl_addr,
    input             pkt_good,
    input             pkt_bad,
    input             pkt_other,
    input      [10:0] pkt_len,
    // to the buffers
    output reg        wr_en,
    output reg [1:0]  wr_buf,
    output reg [23:0] wr_addr,
    output reg [31:0] wr_data,
    // counters
    output reg [31:0] n_pkts,       // packets written into the buffers
    output reg [15:0] n_badhdr,     // good CRC but wrong magic / too short
    output reg [15:0] n_seqgap,     // sequence number not the expected one
    output reg [15:0] n_drop,       // no room in the FIFO
    output reg [31:0] csum          // sum of all data bytes written
);
    // ---------------- byte FIFO (block RAM), tentative write side ----------
    (* ram_style = "block" *) reg [7:0] fifo [0:4095];
    reg [12:0] wr_commit, rd_ptr;              // 13 bits: full/empty differ
    wire [12:0] used = wr_commit - rd_ptr;
    wire [12:0] free = 13'd4096 - used;
    reg         ovf;                           // this packet did not fit

    always @(posedge clk)
        if (pl_valid && !ovf && ({2'b00, pl_addr} < free))
            fifo[wr_commit[11:0] + {1'b0, pl_addr}] <= pl_data;

    // ---------------- queue of committed packet lengths (depth 8) ----------
    reg [10:0] lq [0:7];
    reg [3:0]  lq_w, lq_r;
    wire       lq_empty = (lq_w == lq_r);
    wire       lq_full  = (lq_w - lq_r) == 4'd8;

    // ---------------- reader state -------------------------------------
    reg        rbusy;          // a packet is being read
    reg [10:0] plen, issue;    // its length, next byte index to read
    reg        rv;             // fifo_q holds byte number ridx
    reg [10:0] ridx;
    reg [7:0]  fifo_q;
    reg        hok;
    reg [1:0]  hbuf;
    reg [15:0] hseq, exp_seq;
    reg [23:0] haddr;
    reg [1:0]  bpos;
    reg [23:0] widx;
    reg [31:0] wacc;
    reg        seq_valid;
    reg        rdone;          // last byte processed, free the space next clock

    wire [1:0] wlast = (hbuf == 2'd2) ? 2'd3 : 2'd1;   // last byte of a word

    always @(posedge clk) begin
        wr_en <= 1'b0;
        rv    <= 1'b0;
        rdone <= 1'b0;
        if (!rst_n) begin
            wr_commit <= 0; rd_ptr <= 0; ovf <= 0;
            lq_w <= 0; lq_r <= 0; rbusy <= 0; seq_valid <= 0;
            n_pkts <= 0; n_badhdr <= 0; n_seqgap <= 0; n_drop <= 0; csum <= 0;
        end else begin
            if (clr) begin
                n_pkts <= 0; n_badhdr <= 0; n_seqgap <= 0; n_drop <= 0; csum <= 0;
                seq_valid <= 0;
            end

            // ---- write side: decide at the end of the frame
            if (pl_valid && !({2'b00, pl_addr} < free)) ovf <= 1'b1;
            if (pkt_good) begin
                if (ovf || lq_full || ({2'b00, pkt_len} > free))
                    n_drop <= n_drop + 1;
                else if (pkt_len != 0) begin
                    wr_commit   <= wr_commit + pkt_len;
                    lq[lq_w[2:0]] <= pkt_len;
                    lq_w        <= lq_w + 1;
                end
            end
            if (pkt_good | pkt_bad | pkt_other) ovf <= 1'b0;

            // ---- read side: issue one read per clock
            if (!rbusy && !lq_empty && !rdone) begin
                rbusy <= 1'b1;
                plen  <= lq[lq_r[2:0]];
                lq_r  <= lq_r + 1;
                issue <= 0;
            end else if (rbusy && issue != plen) begin
                fifo_q <= fifo[rd_ptr[11:0] + {1'b0, issue}];
                rv     <= 1'b1;
                ridx   <= issue;
                issue  <= issue + 1;
            end

            // ---- process the byte read in the previous clock
            if (rv) begin
                case (ridx)
                    11'd0: begin hok <= (fifo_q == 8'hE9); bpos <= 0; widx <= 0; wacc <= 0; end
                    11'd1: begin hbuf <= fifo_q[1:0]; if (fifo_q > 8'd3) hok <= 1'b0; end
                    11'd2: hseq[15:8]   <= fifo_q;
                    11'd3: hseq[7:0]    <= fifo_q;
                    11'd4: haddr[23:16] <= fifo_q;
                    11'd5: haddr[15:8]  <= fifo_q;
                    11'd6: haddr[7:0]   <= fifo_q;
                    11'd7: ;
                    default: if (hok) begin
                        // little-endian word assembly
                        case (bpos)
                            2'd0: wacc[7:0]   <= fifo_q;
                            2'd1: wacc[15:8]  <= fifo_q;
                            2'd2: wacc[23:16] <= fifo_q;
                            2'd3: wacc[31:24] <= fifo_q;
                        endcase
                        csum <= csum + fifo_q;
                        if (bpos == wlast) begin
                            wr_en   <= 1'b1;
                            wr_buf  <= hbuf;
                            wr_addr <= haddr + widx;
                            wr_data <= (bpos == 2'd1) ? {16'd0, fifo_q, wacc[7:0]}
                                                      : {fifo_q, wacc[23:0]};
                            widx    <= widx + 1;
                            bpos    <= 0;
                        end else
                            bpos <= bpos + 1;
                    end
                endcase

                if (ridx == plen - 1) begin          // last byte of this packet
                    rdone <= 1'b1;
                    if (hok && plen >= 11'd8) begin
                        n_pkts <= n_pkts + 1;
                        if (seq_valid && hseq != exp_seq) n_seqgap <= n_seqgap + 1;
                        exp_seq   <= hseq + 1;
                        seq_valid <= 1'b1;
                    end else
                        n_badhdr <= n_badhdr + 1;
                end
            end
            if (rdone) begin                         // give the space back
                rd_ptr <= rd_ptr + plen;
                rbusy  <= 1'b0;
            end
        end
    end
endmodule
