`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// accel_link_core : PC <-> FPGA link around the Day 3 conv layer engine
// ELCT918 project, Level B. Everything runs on the 50 MHz RMII clock.
//
//   PC --UDP/Ethernet--> RMII -> udp_rx -> eth_loader --> ifmap / weight / bias buffers
//   PC <-----UART------> uart_rx / uart_tx <-> cmd_unit --> config registers, RUN,
//                                                          read any buffer back
//   conv_layer_engine (64 Lab 5 PEs) reads the buffers and writes the output buffer.
//
// Status reply ('S', 21 bytes, big endian):
//   [0]      flags: bit0 engine busy, bit1 done (since the last RUN)
//   [1-4]    packets written into the buffers
//   [5-6]    packets with a CRC error         [7-8]  packets with a bad header
//   [9-10]   sequence gaps (lost packets)     [11-12] packets dropped (FIFO full)
//   [13-16]  sum of all data bytes received   [17-20] cycles of the last run
//   [21]     DDR2: bit0 calibrated, bit1 timeout, bit2 copy busy
//   [22]     DDR2 write FIFO fill / 8           [23-24] DDR2 write FIFO overflows
// Buffers are on-chip here (DEPTH words each): enough for small layers and for
// testing the link. Full AlexNet layers need the DDR2 (next step).
// -----------------------------------------------------------------------------
module accel_link_core #(
    parameter [47:0]  MY_MAC         = 48'h02_00_00_00_09_18,
    parameter [15:0]  UDP_PORT       = 16'd5005,
    parameter integer PHY_RST_CYCLES = 1_000_000,   // 20 ms at 50 MHz
    parameter integer CLKS_PER_BIT   = 434,         // 50 MHz / 115200
    parameter integer DEPTH          = 4096,        // words per buffer
    parameter integer MAW            = 12,          // log2(DEPTH)
    parameter integer ROWS           = 8            // PE array rows (8 x 8 = 64 PEs, 4 x 8 = 32 PEs)
)(
    input         clk,          // 50 MHz
    input         rst_n,        // synchronous, active low
    input         locked,
    output [15:0] led,
    // PHY
    output reg    eth_rstn,
    input         eth_crsdv,
    input  [1:0]  eth_rxd,
    // UART (USB-UART bridge on the board)
    input         uart_rx_pin,
    output        uart_tx_pin,
    // DDR2, user side of Lab 7's ddr_if (four-phase req/ack, 16-bit words)
    output        ddr_req,
    output        ddr_we,
    output [25:0] ddr_addr,
    output [15:0] ddr_wdata,
    input  [15:0] ddr_rdata,
    input         ddr_ack,
    input         ddr_ready,      // MIG calibration complete
    input         ddr_timeout
);
    localparam AW = 20;

    // ---------------- PHY reset
    reg [20:0] rst_cnt;
    always @(posedge clk)
        if (!locked)                       begin rst_cnt <= 0; eth_rstn <= 1'b0; end
        else if (rst_cnt != PHY_RST_CYCLES) begin rst_cnt <= rst_cnt + 1; eth_rstn <= 1'b0; end
        else                                eth_rstn <= 1'b1;

    // ---------------- Ethernet receive path (Lab 6, unchanged modules)
    (* IOB = "TRUE" *) reg       crsdv_r;
    (* IOB = "TRUE" *) reg [1:0] rxd_r;
    always @(posedge clk) begin crsdv_r <= eth_crsdv; rxd_r <= eth_rxd; end

    wire [7:0] rx_data;  wire rx_valid, rm_success;
    RMII u_rmii (.clk50(clk), .rst(~rst_n),   // Lab 6 module, active-high reset, unchanged
        .data_in(rxd_r), .ready(crsdv_r),
                 .data_out(rx_data), .valid(rx_valid), .success(rm_success), .error());
    reg in_frame;
    always @(posedge clk)
        if (!rst_n | rm_success) in_frame <= 1'b0;
        else if (rx_valid)    in_frame <= 1'b1;

    wire [7:0]  pl_data;  wire pl_valid;  wire [10:0] pl_addr, pkt_len;
    wire        pkt_good, pkt_bad, pkt_other;
    udp_rx #(.MY_MAC(MY_MAC), .UDP_PORT(UDP_PORT)) u_udp (   // Lab 6 module, active-high reset, unchanged
        .clk(clk), .rst(~rst_n), .rx_data(rx_data), .rx_valid(rx_valid),
        .rx_sof(rx_valid & ~in_frame), .rx_eof(rm_success), .rx_err(1'b0),
        .pl_data(pl_data), .pl_valid(pl_valid), .pl_addr(pl_addr),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad), .pkt_other(pkt_other), .pkt_len(pkt_len));

    // ---------------- loader: good packets -> buffers
    wire        clr;
    wire        ld_we;  wire [1:0] ld_buf;  wire [23:0] ld_addr;  wire [31:0] ld_data;
    wire [31:0] n_pkts, csum;  wire [15:0] n_badhdr, n_seqgap, n_drop;
    eth_loader u_ld (
        .clk(clk), .rst_n(rst_n), .clr(clr),
        .pl_data(pl_data), .pl_valid(pl_valid), .pl_addr(pl_addr),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad), .pkt_other(pkt_other), .pkt_len(pkt_len),
        .wr_en(ld_we), .wr_buf(ld_buf), .wr_addr(ld_addr), .wr_data(ld_data),
        .n_pkts(n_pkts), .n_badhdr(n_badhdr), .n_seqgap(n_seqgap), .n_drop(n_drop), .csum(csum));

    reg [15:0] n_badcrc;  reg bad_seen, toggle;
    always @(posedge clk)
        if (!rst_n | clr) begin n_badcrc <= 0; bad_seen <= 0; if (!rst_n) toggle <= 0; end
        else begin
            if (pkt_bad) begin n_badcrc <= n_badcrc + 1; bad_seen <= 1'b1; end
            if (pkt_good) toggle <= ~toggle;
        end

    // ---------------- UART + command unit
    wire [7:0] urx_data, utx_data;  wire urx_valid, utx_start, utx_busy;
    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_urx (.clk(clk), .rst_n(rst_n), .rx(uart_rx_pin),
        .data(urx_data), .valid(urx_valid));
    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_utx (.clk(clk), .rst_n(rst_n), .data(utx_data),
        .start(utx_start), .tx(uart_tx_pin), .busy(utx_busy));

    wire        cfg_we, run;  wire [3:0] cfg_idx;  wire [15:0] cfg_val;
    wire [1:0]  rd_buf;  wire [23:0] rd_addr;  reg [31:0] rd_data;
    wire        e_busy, e_done;  wire [31:0] e_cycles;
    reg         done_flag;
    wire        copy_go, copy_dst, copy_busy;  wire [23:0] copy_src;  wire [15:0] copy_n;
    wire [15:0] n_ovf;  wire [10:0] wf_used;
    wire [8*25-1:0] status = {6'd0, done_flag, e_busy, n_pkts, n_badcrc, n_badhdr,
                              n_seqgap, n_drop, csum, e_cycles,
                              5'd0, copy_busy, ddr_timeout, ddr_ready, wf_used[10:3], n_ovf};
    cmd_unit #(.STATUS_BYTES(25)) u_cmd (
        .clk(clk), .rst_n(rst_n),
        .rx_data(urx_data), .rx_valid(urx_valid),
        .tx_data(utx_data), .tx_start(utx_start), .tx_busy(utx_busy),
        .clr(clr), .cfg_we(cfg_we), .cfg_idx(cfg_idx), .cfg_val(cfg_val),
        .run(run), .acc_busy(e_busy), .status(status),
        .rd_buf(rd_buf), .rd_addr(rd_addr), .rd_data(rd_data),
        .copy_go(copy_go), .copy_dst(copy_dst), .copy_src(copy_src), .copy_n(copy_n),
        .copy_busy(copy_busy));

    // ---------------- DDR2: Ethernet buffer 3 -> DDR2, and 'D' copies DDR2 -> buffers
    wire        mv_we, mv_sel;  wire [15:0] mv_addr, mv_data;
    ddr_mover u_mv (
        .clk(clk), .rst_n(rst_n), .clr(clr),
        .in_we(ld_we && ld_buf == 2'd3), .in_addr(ld_addr), .in_data(ld_data[15:0]),
        .copy_go(copy_go), .copy_dst(copy_dst), .copy_src(copy_src), .copy_n(copy_n),
        .copy_busy(copy_busy),
        .buf_we(mv_we), .buf_sel(mv_sel), .buf_addr(mv_addr), .buf_data(mv_data),
        .ddr_req(ddr_req), .ddr_we(ddr_we), .ddr_addr(ddr_addr), .ddr_wdata(ddr_wdata),
        .ddr_rdata(ddr_rdata), .ddr_ack(ddr_ack),
        .n_ovf(n_ovf), .fifo_used(wf_used));

    // ---------------- configuration registers (same order as tb_cfg.hex)
    reg [15:0] cfg [0:15];
    integer i;
    always @(posedge clk)
        if (!rst_n) for (i = 0; i < 16; i = i + 1) cfg[i] <= 16'd0;
        else if (cfg_we) cfg[cfg_idx] <= cfg_val;

    always @(posedge clk)
        if (!rst_n | run) done_flag <= 1'b0;
        else if (e_done) done_flag <= 1'b1;

    // ---------------- buffers
    wire [ROWS*AW-1:0] if_raddr, w_raddr;
    wire [AW-1:0]      b_raddr, o_waddr;
    wire               o_we;  wire [15:0] o_wdata;

    // read port 0 of the ifmap / weight copies is shared with the host (when idle)
    wire [ROWS*MAW-1:0] if_ra, w_ra;
    genvar g;
    generate for (g = 0; g < ROWS; g = g + 1) begin : ra
        if (g == 0) begin : p0
            assign if_ra[MAW-1:0] = e_busy ? if_raddr[MAW-1:0] : rd_addr[MAW-1:0];
            assign w_ra [MAW-1:0] = e_busy ? w_raddr [MAW-1:0] : rd_addr[MAW-1:0];
        end else begin : pk
            assign if_ra[g*MAW +: MAW] = if_raddr[g*AW +: MAW];
            assign w_ra [g*MAW +: MAW] = w_raddr [g*AW +: MAW];
        end
    end endgenerate

    wire [ROWS*16-1:0] if_rdata, w_rdata;
    // write port: Ethernet loader, or the DDR2 copier ('D')
    wire           in_we = (ld_we && ld_buf == 2'd0) || (mv_we && !mv_sel);
    wire           w_we  = (ld_we && ld_buf == 2'd1) || (mv_we &&  mv_sel);
    wire [MAW-1:0] bw_a  = mv_we ? mv_addr[MAW-1:0] : ld_addr[MAW-1:0];
    wire [15:0]    bw_d  = mv_we ? mv_data : ld_data[15:0];
    rep_ram #(.NRD(ROWS), .DEPTH(DEPTH), .AW(MAW)) u_in (
        .clk(clk), .we(in_we), .waddr(bw_a), .wdata(bw_d),
        .raddr(if_ra), .rdata(if_rdata));
    rep_ram #(.NRD(ROWS), .DEPTH(DEPTH), .AW(MAW)) u_w (
        .clk(clk), .we(w_we), .waddr(bw_a), .wdata(bw_d),
        .raddr(w_ra), .rdata(w_rdata));

    (* ram_style = "block" *) reg [31:0] b_mem [0:511];
    reg [31:0] b_rdata;
    wire [8:0] b_ra = e_busy ? b_raddr[8:0] : rd_addr[8:0];
    always @(posedge clk) begin
        if (ld_we && ld_buf == 2'd2) b_mem[ld_addr[8:0]] <= ld_data;
        b_rdata <= b_mem[b_ra];
    end

    // output buffer: the RAW 20-bit accumulator of every output.
    // cfg[15] bit 0 = 1 ("continue"): add to what is there (mod 2^20) instead of
    // overwriting. The host runs a big layer as several channel chunks; the
    // first chunk (with the bias) overwrites, the later ones (zero bias) add.
    // Because the accumulator wraps mod 2^20, the sum is the same in any order,
    // so the chunked layer is bit-exact. ReLU / out_shift / saturation are
    // applied when the host reads the buffer back (buffer 3).
    wire [19:0]        o_wacc;
    reg                p_we;  reg [MAW-1:0] p_addr;  reg [19:0] p_val;
    (* ram_style = "block" *) reg [19:0] o_mem [0:DEPTH-1];
    reg [19:0] o_q;
    wire [MAW-1:0] o_ra = e_busy ? o_waddr[MAW-1:0] : rd_addr[MAW-1:0];
    always @(posedge clk) begin
        p_we   <= o_we;                          // stage 1: read the old value
        p_addr <= o_waddr[MAW-1:0];
        p_val  <= o_wacc;
        o_q    <= o_mem[o_ra];
        if (p_we)                                // stage 2: write old + new
            o_mem[p_addr] <= cfg[15][0] ? o_q + p_val : p_val;
    end

    // post-processing on read-back: ReLU -> >>> out_shift -> saturate 16 bit
    wire signed [19:0] o_s   = o_q;
    wire signed [19:0] o_shr = o_s >>> cfg[12][4:0];
    wire [15:0] o_post = o_s[19] ? 16'd0 : (o_shr > 20'sd32767) ? 16'h7FFF : o_shr[15:0];

    // host read data: 1 clock RAM + 1 clock mux = 2 clocks after rd_addr
    always @(posedge clk)
        case (rd_buf)
            2'd0: rd_data <= {{16{if_rdata[15]}}, if_rdata[15:0]};
            2'd1: rd_data <= {{16{w_rdata[15]}},  w_rdata[15:0]};
            2'd2: rd_data <= b_rdata;
            2'd3: rd_data <= {16'd0, o_post};
        endcase

    // ---------------- the accelerator (Day 3, unchanged)
    conv_layer_engine #(.ROWS(ROWS), .COLS(8), .AW(AW)) u_eng (
        .clk(clk), .rst_n(rst_n),
        .cfg_C(cfg[0][8:0]), .cfg_M(cfg[1][8:0]), .cfg_R(cfg[2][3:0]),
        .cfg_U(cfg[3][2:0]), .cfg_nph(cfg[4][2:0]), .cfg_pad(cfg[5][1:0]),
        .cfg_H(cfg[6][7:0]), .cfg_E(cfg[7][7:0]), .cfg_p(cfg[8][4:0]),
        .cfg_Su(cfg[9][3:0]), .cfg_L(cfg[10][6:0]),
        .cfg_shift(cfg[11][4:0]), .cfg_out_shift(cfg[12][4:0]),
        .start(run), .busy(e_busy), .done(e_done), .cycle_count(e_cycles),
        .if_raddr(if_raddr), .if_rdata(if_rdata),
        .w_raddr(w_raddr), .w_rdata(w_rdata),
        .b_raddr(b_raddr), .b_rdata(b_rdata),
        .o_we(o_we), .o_waddr(o_waddr), .o_wdata(o_wdata), .o_wacc(o_wacc));

    // ---------------- LEDs
    reg [19:0] act_cnt;
    always @(posedge clk)
        if (eth_crsdv) act_cnt <= {20{1'b1}};
        else if (act_cnt != 0) act_cnt <= act_cnt - 1;
    assign led = {locked, eth_rstn, bad_seen, (act_cnt != 0), toggle, ddr_ready, ddr_timeout, copy_busy, 3'd0,
                  e_busy, done_flag, 3'd0};
endmodule
