//============================================================================
// conv_layer_engine.v -- one convolution layer on an 8 x 8 array of Lab 5 PEs
// ELCT918 Course Project, Eyeriss (row-stationary), Day 3
//
// Mapping (see project/elct918_day2/TASK2_architecture_plan.md):
//   * array ROW i    holds one ROW UNIT (channel c, filter row r, phase ph):
//                    the same p filter rows are written into all 8 PEs of the
//                    row (horizontal filter reuse).
//   * array COLUMN j computes output row e0 + j. The 8 PEs of a column add
//                    psums of the SAME outputs, so a column adder tree sums
//                    them and one 20-bit accumulator per column adds that.
//   * stride 4 (conv1) is polyphase: unit = (c, r, ph), taps ph, ph+4, ph+8
//                    on the ifmap columns ph, ph+4, ... so the PE stays stride 1.
//
// The Lab 5 PE is used UNCHANGED. All 64 PEs get the same configuration and
// the same start pulse, and the Lab 5 cycle count is data independent, so
// they run in lockstep: one shared ifmap pointer, one shared psum timing.
// Every PE's ifmap row is preloaded into its own small buffer before start,
// so ifmap_valid is always 1 and no PE can fall out of step.
//
// Loop order:  m-group (p filters) -> e-group (8 output rows) -> unit-group
//              (8 row units). After the last unit-group the accumulators hold
//              finished outputs: ReLU -> >> out_shift -> saturate -> write.
//
// Memories are outside (one read port per array row for ifmap and weights,
// 1-cycle read latency), so the same engine works with testbench models now
// and BRAM / DDR2-fed buffers later.
//
// Plain Verilog-2001.
//============================================================================
`timescale 1ns / 1ps
`default_nettype none

module conv_layer_engine #(
    parameter integer ROWS       = 8,
    parameter integer COLS       = 8,
    parameter integer AW         = 20,     // memory address width
    parameter integer ACC_W      = 20,     // Day 1 result: 20-bit accumulator
    parameter integer ACC_DEPTH  = 1024,   // >= p*E  (conv1: 16*55 = 880)
    parameter integer IBUF_DEPTH = 64      // >= E+Su-1 (conv1: 57)
) (
    input  wire                 clk,
    input  wire                 rst_n,          // synchronous, active low

    // ---- layer configuration (computed by the host, held during the run)
    input  wire [8:0]           cfg_C,          // input channels
    input  wire [8:0]           cfg_M,          // output channels (filters)
    input  wire [3:0]           cfg_R,          // filter size R = S
    input  wire [2:0]           cfg_U,          // stride
    input  wire [2:0]           cfg_nph,        // phases per filter row (U if polyphase, else 1)
    input  wire [1:0]           cfg_pad,
    input  wire [7:0]           cfg_H,          // input height = width (unpadded)
    input  wire [7:0]           cfg_E,          // output height = width
    input  wire [4:0]           cfg_p,          // filters per PE pass
    input  wire [3:0]           cfg_Su,         // taps per PE job = ceil(R / nph)
    input  wire [6:0]           cfg_L,          // ifmap values per job = E + Su - 1
    input  wire [4:0]           cfg_shift,      // PE truncation
    input  wire [4:0]           cfg_out_shift,  // requantization

    input  wire                 start,
    output reg                  busy,
    output reg                  done,
    output reg  [31:0]          cycle_count,

    // ---- ifmap memory: one read port per array row, data 1 cycle later
    output wire [ROWS*AW-1:0]   if_raddr,
    input  wire [ROWS*16-1:0]   if_rdata,
    // ---- weight memory: one read port per array row, data 1 cycle later
    output wire [ROWS*AW-1:0]   w_raddr,
    input  wire [ROWS*16-1:0]   w_rdata,
    // ---- bias memory (accumulator format), data 1 cycle later
    output wire [AW-1:0]        b_raddr,
    input  wire [31:0]          b_rdata,
    // ---- output feature map (after ReLU and requantization)
    output reg                  o_we,
    output reg  [AW-1:0]        o_waddr,
    output reg  signed [15:0]   o_wdata,
    output reg  [ACC_W-1:0]     o_wacc          // the raw accumulator of the same output
                                                // (Level B tiling: summed over channel chunks)
);

    //------------------------------------------------------------------
    // Controller states
    //------------------------------------------------------------------
    localparam [2:0] S_IDLE   = 3'd0,
                     S_ASSIGN = 3'd1,   // give the next 8 row units to the 8 rows
                     S_LOAD   = 3'd2,   // filters, ifmap rows, biases
                     S_RUN    = 3'd3,   // 64 PEs compute, columns accumulate
                     S_POST   = 3'd4,   // ReLU, requantize, write outputs
                     S_DONE   = 3'd5;

    reg [2:0]  state;

    reg [8:0]  m0;                  // first filter of this m-group
    reg [7:0]  e0;                  // first output row of this e-group
    reg        first_ug;            // first unit-group of this (m, e) group

    // running unit counter: unit = (u_c, u_r, u_ph), u_idx = linear index
    reg [8:0]  u_c;
    reg [3:0]  u_r;
    reg [2:0]  u_ph;
    reg [11:0] u_idx;
    reg [11:0] n_units_w;
    reg [3:0]  as_cnt;              // row being assigned

    // per array row: its row unit
    reg [8:0]  row_c   [0:ROWS-1];
    reg [3:0]  row_r   [0:ROWS-1];
    reg [2:0]  row_ph  [0:ROWS-1];
    reg        row_ok  [0:ROWS-1];

    // loaders
    reg [7:0]  fl_a;                // filter word 0 .. p*Su-1
    reg [4:0]  fl_k;
    reg [3:0]  fl_s;
    reg        fl_busy;
    reg        fl_v_d;
    reg [7:0]  fl_a_d;
    reg [ROWS-1:0] fl_zero_d;

    reg [2:0]  il_j;                // ifmap: column 0..7
    reg [6:0]  il_t;                // ifmap: position 0..L-1
    reg        il_busy;
    reg        il_v_d;
    reg [2:0]  il_j_d;
    reg [6:0]  il_t_d;
    reg [ROWS-1:0] il_zero_d;

    reg [4:0]  bl_k;
    reg        bl_busy;
    reg        bl_v_d;
    reg [4:0]  bl_k_d;
    reg        bl_zero_d;
    reg signed [ACC_W-1:0] bias_reg [0:23];

    // run
    reg        pe_start;
    reg [6:0]  iptr;                // shared ifmap pointer (lockstep)
    reg [7:0]  xw;                  // current output column (window)

    // post-processing
    reg [2:0]  pj;
    reg [4:0]  pk;
    reg [7:0]  px;

    integer i;

    //------------------------------------------------------------------
    // PE array
    //------------------------------------------------------------------
    wire [ROWS*COLS-1:0]    pe_done, pe_req, pe_pvalid;
    wire [ROWS*COLS*5-1:0]  pe_pk;
    wire [ROWS*COLS*16-1:0] pe_psum;

    wire        run_req    = pe_req[0];          // PE(0,0) is the timing reference
    wire        run_pvalid = pe_pvalid[0];
    wire [4:0]  run_k      = pe_pk[4:0];
    wire        run_done   = pe_done[0];

    // filter write bus, one per row (broadcast to the row)
    reg  [ROWS-1:0]    fw_we;
    reg  [7:0]         fw_addr;
    reg  [ROWS*16-1:0] fw_data;

    // ifmap buffer write bus, one per row (one column at a time)
    reg  [ROWS-1:0]    ib_we;
    reg  [2:0]         ib_col;
    reg  [6:0]         ib_addr;
    reg  [ROWS*16-1:0] ib_data;

    genvar gi, gj;
    generate
        for (gi = 0; gi < ROWS; gi = gi + 1) begin : g_row
            for (gj = 0; gj < COLS; gj = gj + 1) begin : g_col
                // this PE's ifmap row, preloaded before start
                reg signed [15:0] ibuf [0:IBUF_DEPTH-1];
                always @(posedge clk)
                    if (ib_we[gi] && ib_col == gj)
                        ibuf[ib_addr] <= ib_data[gi*16 +: 16];

                eyeriss_rs_pe #(.DW(16)) u_pe (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .cfg_s      ({1'b0, cfg_Su}),
                    .cfg_p      (cfg_p),
                    .cfg_e      (cfg_E),
                    .cfg_shift  (cfg_shift),
                    .cfg_gate_en(1'b1),
                    .filt_we    (fw_we[gi]),
                    .filt_waddr (fw_addr),
                    .filt_wdata (fw_data[gi*16 +: 16]),
                    .start      (pe_start),
                    .busy       (),
                    .done       (pe_done[(gi*COLS+gj)]),
                    .ifmap_req  (pe_req[(gi*COLS+gj)]),
                    .ifmap_valid(1'b1),
                    .ifmap_data (ibuf[iptr]),
                    .psum_valid (pe_pvalid[(gi*COLS+gj)]),
                    .psum_k     (pe_pk[(gi*COLS+gj)*5 +: 5]),
                    .psum_out   (pe_psum[(gi*COLS+gj)*16 +: 16])
                );
            end
        end
    endgenerate

    //------------------------------------------------------------------
    // Column adder trees and 20-bit accumulators
    //------------------------------------------------------------------
    wire [9:0]  acc_waddr = run_k * cfg_E + xw;          // k*E + x
    wire [9:0]  acc_raddr = pk * cfg_E + px;
    wire [COLS*ACC_W-1:0] acc_rd;

    generate
        for (gj = 0; gj < COLS; gj = gj + 1) begin : g_acc
            // sum of the 8 PEs in this column, sign-extended to ACC_W
            reg signed [ACC_W-1:0] colsum;
            integer r;
            always @(*) begin
                colsum = {ACC_W{1'b0}};
                for (r = 0; r < ROWS; r = r + 1)
                    colsum = colsum + {{(ACC_W-16){pe_psum[(r*COLS+gj)*16+15]}},
                                       pe_psum[(r*COLS+gj)*16 +: 16]};
            end

            reg [ACC_W-1:0] acc [0:ACC_DEPTH-1];
            always @(posedge clk)
                if (state == S_RUN && run_pvalid)
                    acc[acc_waddr] <= (first_ug ? bias_reg[run_k] : acc[acc_waddr])
                                      + colsum;            // wraps mod 2^ACC_W

            assign acc_rd[gj*ACC_W +: ACC_W] = acc[acc_raddr];
        end
    endgenerate

    //------------------------------------------------------------------
    // Address generation for the loaders (combinational, per row)
    //------------------------------------------------------------------
    // filter tap s = ph + nph*fl_s ; weight address ((m*C + c)*R + r)*R + s
    reg [ROWS*AW-1:0] w_raddr_c;
    reg [ROWS-1:0]    w_zero_c;
    // ifmap h = (e0+il_j)*U + r - pad ; w = il_t*nph + ph - pad
    reg [ROWS*AW-1:0] if_raddr_c;
    reg [ROWS-1:0]    if_zero_c;

    reg [9:0]  tap;
    reg [9:0]  mk;
    reg signed [11:0] hh, ww;
    always @(*) begin
        for (i = 0; i < ROWS; i = i + 1) begin
            tap = row_ph[i] + cfg_nph * fl_s;
            mk  = m0 + fl_k;
            w_raddr_c[i*AW +: AW] = ((mk * cfg_C + row_c[i]) * cfg_R + row_r[i]) * cfg_R + tap;
            w_zero_c[i] = !row_ok[i] || (tap >= cfg_R) || (mk >= cfg_M);

            hh = (e0 + il_j) * cfg_U + row_r[i] - cfg_pad;
            ww = il_t * cfg_nph + row_ph[i] - cfg_pad;
            if_raddr_c[i*AW +: AW] = (row_c[i] * cfg_H + hh[7:0]) * cfg_H + ww[7:0];
            if_zero_c[i] = !row_ok[i] || hh < 0 || hh >= cfg_H || ww < 0 || ww >= cfg_H;
        end
    end
    assign w_raddr  = w_raddr_c;
    assign if_raddr = if_raddr_c;
    assign b_raddr  = m0 + bl_k;

    //------------------------------------------------------------------
    // Controller
    //------------------------------------------------------------------
    wire load_done = !fl_busy && !fl_v_d && !il_busy && !il_v_d && !bl_busy && !bl_v_d;
    wire last_ug   = (u_idx >= n_units_w);             // no units left after this group
    reg  [15:0] post_val;
    reg  signed [ACC_W-1:0] post_acc;

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            busy        <= 1'b0;
            done        <= 1'b0;
            cycle_count <= 32'd0;
            m0 <= 9'd0;  e0 <= 8'd0;  first_ug <= 1'b1;
            u_c <= 9'd0; u_r <= 4'd0; u_ph <= 3'd0; u_idx <= 12'd0; n_units_w <= 12'd0;
            as_cnt <= 4'd0;
            fl_busy <= 1'b0; fl_v_d <= 1'b0; fl_a <= 8'd0; fl_k <= 5'd0; fl_s <= 4'd0;
            il_busy <= 1'b0; il_v_d <= 1'b0; il_j <= 3'd0; il_t <= 7'd0;
            bl_busy <= 1'b0; bl_v_d <= 1'b0; bl_k <= 5'd0;
            fw_we <= {ROWS{1'b0}}; ib_we <= {ROWS{1'b0}};
            pe_start <= 1'b0; iptr <= 7'd0; xw <= 8'd0;
            pj <= 3'd0; pk <= 5'd0; px <= 8'd0;
            o_we <= 1'b0; o_waddr <= {AW{1'b0}}; o_wdata <= 16'd0; o_wacc <= {ACC_W{1'b0}};
            for (i = 0; i < ROWS; i = i + 1) begin
                row_c[i] <= 9'd0; row_r[i] <= 4'd0; row_ph[i] <= 3'd0; row_ok[i] <= 1'b0;
            end
        end else begin
            done     <= 1'b0;
            pe_start <= 1'b0;
            fw_we    <= {ROWS{1'b0}};
            ib_we    <= {ROWS{1'b0}};
            o_we     <= 1'b0;
            if (busy) cycle_count <= cycle_count + 32'd1;

            case (state)
            //----------------------------------------------------------
            S_IDLE: if (start) begin
                busy        <= 1'b1;
                cycle_count <= 32'd0;
                n_units_w   <= cfg_C * cfg_R * cfg_nph;
                m0 <= 9'd0;  e0 <= 8'd0;
                u_c <= 9'd0; u_r <= 4'd0; u_ph <= 3'd0; u_idx <= 12'd0;
                first_ug <= 1'b1;
                as_cnt   <= 4'd0;
                state    <= S_ASSIGN;
            end
            //----------------------------------------------------------
            // one row per cycle: row as_cnt gets the next unit
            S_ASSIGN: begin
                row_c [as_cnt[2:0]] <= u_c;
                row_r [as_cnt[2:0]] <= u_r;
                row_ph[as_cnt[2:0]] <= u_ph;
                row_ok[as_cnt[2:0]] <= (u_idx < n_units_w);
                if (u_idx < n_units_w) begin
                    u_idx <= u_idx + 12'd1;
                    if (u_ph == cfg_nph - 3'd1) begin
                        u_ph <= 3'd0;
                        if (u_r == cfg_R - 4'd1) begin
                            u_r <= 4'd0;
                            u_c <= u_c + 9'd1;
                        end else
                            u_r <= u_r + 4'd1;
                    end else
                        u_ph <= u_ph + 3'd1;
                end
                if (as_cnt == ROWS - 1) begin
                    as_cnt  <= 4'd0;
                    fl_busy <= 1'b1; fl_a <= 8'd0; fl_k <= 5'd0; fl_s <= 4'd0;
                    il_busy <= 1'b1; il_j <= 3'd0; il_t <= 7'd0;
                    bl_busy <= first_ug; bl_k <= 5'd0;
                    state   <= S_LOAD;
                end else
                    as_cnt <= as_cnt + 4'd1;
            end
            //----------------------------------------------------------
            S_LOAD: begin
                // filter loader: issue read now, write PE row next cycle
                fl_v_d    <= fl_busy;
                fl_a_d    <= fl_a;
                fl_zero_d <= w_zero_c;
                if (fl_v_d) begin
                    fw_we   <= {ROWS{1'b1}};
                    fw_addr <= fl_a_d;
                    for (i = 0; i < ROWS; i = i + 1)
                        fw_data[i*16 +: 16] <= fl_zero_d[i] ? 16'd0 : w_rdata[i*16 +: 16];
                end
                if (fl_busy) begin
                    if (fl_a == cfg_p * cfg_Su - 1) fl_busy <= 1'b0;
                    fl_a <= fl_a + 8'd1;
                    if (fl_s == cfg_Su - 4'd1) begin
                        fl_s <= 4'd0;  fl_k <= fl_k + 5'd1;
                    end else
                        fl_s <= fl_s + 4'd1;
                end

                // ifmap loader: all 8 rows in parallel, one column at a time
                il_v_d    <= il_busy;
                il_j_d    <= il_j;
                il_t_d    <= il_t;
                il_zero_d <= if_zero_c;
                if (il_v_d) begin
                    ib_we   <= {ROWS{1'b1}};
                    ib_col  <= il_j_d;
                    ib_addr <= il_t_d;
                    for (i = 0; i < ROWS; i = i + 1)
                        ib_data[i*16 +: 16] <= il_zero_d[i] ? 16'd0 : if_rdata[i*16 +: 16];
                end
                if (il_busy) begin
                    if (il_t == cfg_L - 7'd1) begin
                        il_t <= 7'd0;
                        if (il_j == COLS - 1) il_busy <= 1'b0;
                        il_j <= il_j + 3'd1;
                    end else
                        il_t <= il_t + 7'd1;
                end

                // bias loader (first unit-group of an (m, e) group only)
                bl_v_d    <= bl_busy;
                bl_k_d    <= bl_k;
                bl_zero_d <= (m0 + bl_k >= cfg_M);
                if (bl_v_d)
                    bias_reg[bl_k_d] <= bl_zero_d ? {ACC_W{1'b0}} : b_rdata[ACC_W-1:0];
                if (bl_busy) begin
                    if (bl_k == cfg_p - 5'd1) bl_busy <= 1'b0;
                    bl_k <= bl_k + 5'd1;
                end

                if (load_done && !fw_we[0] && !ib_we[0]) begin
                    pe_start <= 1'b1;
                    iptr     <= 7'd0;
                    xw       <= 8'd0;
                    state    <= S_RUN;
                end
            end
            //----------------------------------------------------------
            S_RUN: begin
                if (run_req)
                    iptr <= iptr + 7'd1;
                if (run_pvalid && run_k == cfg_p - 5'd1)
                    xw <= xw + 8'd1;
                if (run_done) begin
                    first_ug <= 1'b0;
                    if (last_ug) begin
                        pj <= 3'd0; pk <= 5'd0; px <= 8'd0;
                        state <= S_POST;
                    end else begin
                        as_cnt <= 4'd0;
                        state  <= S_ASSIGN;
                    end
                end
            end
            //----------------------------------------------------------
            // one output per cycle: ReLU -> >> out_shift -> saturate
            S_POST: begin
                post_acc = acc_rd[pj*ACC_W +: ACC_W];
                if (post_acc[ACC_W-1])
                    post_val = 16'd0;                                    // ReLU
                else if ((post_acc >>> cfg_out_shift) > 32767)
                    post_val = 16'h7FFF;                                 // saturate
                else
                    post_val = post_acc >>> cfg_out_shift;
                o_we    <= (e0 + pj < cfg_E) && (m0 + pk < cfg_M);
                o_waddr <= ((m0 + pk) * cfg_E + (e0 + pj)) * cfg_E + px;
                o_wdata <= post_val;
                o_wacc  <= post_acc;

                if (px == cfg_E - 8'd1) begin
                    px <= 8'd0;
                    if (pk == cfg_p - 5'd1) begin
                        pk <= 5'd0;
                        if (pj == COLS - 1) begin
                            // next e-group, or next m-group
                            u_c <= 9'd0; u_r <= 4'd0; u_ph <= 3'd0; u_idx <= 12'd0;
                            first_ug <= 1'b1;
                            as_cnt   <= 4'd0;
                            if (e0 + COLS >= cfg_E) begin
                                e0 <= 8'd0;
                                if (m0 + cfg_p >= cfg_M) state <= S_DONE;
                                else begin m0 <= m0 + cfg_p; state <= S_ASSIGN; end
                            end else begin
                                e0 <= e0 + COLS;
                                state <= S_ASSIGN;
                            end
                        end else
                            pj <= pj + 3'd1;
                    end else
                        pk <= pk + 5'd1;
                end else
                    px <= px + 8'd1;
            end
            //----------------------------------------------------------
            S_DONE: begin
                busy  <= 1'b0;
                done  <= 1'b1;
                state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
