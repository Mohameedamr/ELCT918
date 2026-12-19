//============================================================================
// tb_conv_layer.v -- self-checking testbench: one conv layer, bit-exact
// ELCT918 Course Project, Day 3 (Level A)
//
// Run prep_layer_tb.py first. It writes, into the simulator's working folder:
//   tb_cfg.hex       layer configuration (16 words, see below)
//   tb_in.hex        input feature map  C x H x H   (16-bit)
//   tb_w.hex         weights            M x C x R x R
//   tb_b.hex         biases             M (32-bit, accumulator format)
//   tb_ref_out.hex   expected output    M x E x E   (after ReLU + requantize)
//   tb_ref_pool.hex  expected pooled    M x Eo x Eo (only if the layer pools)
//
// cfg words: 0 C  1 M  2 R  3 U  4 nph  5 pad  6 H  7 E  8 p  9 Su  10 L
//            11 shift  12 out_shift  13 pool  14 Eo  15 expected cycles/1000
//
// Prints mismatches per stage and the measured cycle count. Verilog-2001.
//============================================================================
`timescale 1ns / 1ps

module tb_conv_layer;

    parameter ROWS  = 8;
    parameter AW    = 20;
    parameter MAXIN = 160000;     // conv1 input 3*224*224 = 150528
    parameter MAXW  = 900000;     // conv4 weights 256*384*9 = 884736
    parameter MAXO  = 200000;     // conv1 output 64*55*55 = 193600
    parameter MAXP  = 50000;      // conv1 pooled 64*27*27 = 46656

    reg clk, rst_n;
    initial clk = 1'b0;
    always #5 clk = ~clk;         // 100 MHz

    reg [15:0] cfg [0:15];
    reg [15:0] in_mem   [0:MAXIN-1];
    reg [15:0] w_mem    [0:MAXW-1];
    reg [31:0] b_mem    [0:511];
    reg [15:0] out_mem  [0:MAXO-1];
    reg [15:0] ref_out  [0:MAXO-1];
    reg [15:0] pool_mem [0:MAXP-1];
    reg [15:0] ref_pool [0:MAXP-1];

    // ---------------- engine ----------------
    reg                start;
    wire               busy, done;
    wire [31:0]        cycles;
    wire [ROWS*AW-1:0] if_raddr, w_raddr;
    reg  [ROWS*16-1:0] if_rdata, w_rdata;
    wire [AW-1:0]      b_raddr;
    reg  [31:0]        b_rdata;
    wire               o_we;
    wire [AW-1:0]      o_waddr;
    wire [15:0]        o_wdata;

    conv_layer_engine #(.ROWS(ROWS), .COLS(8), .AW(AW)) dut (
        .clk(clk), .rst_n(rst_n),
        .cfg_C(cfg[0][8:0]), .cfg_M(cfg[1][8:0]), .cfg_R(cfg[2][3:0]),
        .cfg_U(cfg[3][2:0]), .cfg_nph(cfg[4][2:0]), .cfg_pad(cfg[5][1:0]),
        .cfg_H(cfg[6][7:0]), .cfg_E(cfg[7][7:0]), .cfg_p(cfg[8][4:0]),
        .cfg_Su(cfg[9][3:0]), .cfg_L(cfg[10][6:0]),
        .cfg_shift(cfg[11][4:0]), .cfg_out_shift(cfg[12][4:0]),
        .start(start), .busy(busy), .done(done), .cycle_count(cycles),
        .if_raddr(if_raddr), .if_rdata(if_rdata),
        .w_raddr(w_raddr), .w_rdata(w_rdata),
        .b_raddr(b_raddr), .b_rdata(b_rdata),
        .o_we(o_we), .o_waddr(o_waddr), .o_wdata(o_wdata)
    );

    // memory models: one read port per array row, 1-cycle latency
    integer k;
    always @(posedge clk) begin
        for (k = 0; k < ROWS; k = k + 1) begin
            if_rdata[k*16 +: 16] <= in_mem[if_raddr[k*AW +: AW] % MAXIN];
            w_rdata [k*16 +: 16] <= w_mem [w_raddr [k*AW +: AW] % MAXW];
        end
        b_rdata <= b_mem[b_raddr % 512];
        if (o_we) out_mem[o_waddr] <= o_wdata;
    end

    // ---------------- pooling ----------------
    reg               pstart;
    wire              pbusy, pdone;
    wire [AW-1:0]     pr_addr;
    reg  [15:0]       pr_data;
    wire              pw_en;
    wire [AW-1:0]     pw_addr;
    wire [15:0]       pw_data;

    maxpool_engine #(.AW(AW)) pool (
        .clk(clk), .rst_n(rst_n),
        .cfg_C(cfg[1][8:0]), .cfg_E(cfg[7][7:0]), .cfg_Eo(cfg[14][7:0]),
        .start(pstart), .busy(pbusy), .done(pdone),
        .r_addr(pr_addr), .r_data(pr_data),
        .w_en(pw_en), .w_addr(pw_addr), .w_data(pw_data)
    );
    always @(posedge clk) begin
        pr_data <= out_mem[pr_addr % MAXO];
        if (pw_en) pool_mem[pw_addr] <= pw_data;
    end

    // ---------------- main ----------------
    integer n_out, n_pool, a, err_out, err_pool, shown, t0;
    initial begin
        $readmemh("tb_cfg.hex", cfg);
        $readmemh("tb_in.hex",  in_mem);
        $readmemh("tb_w.hex",   w_mem);
        $readmemh("tb_b.hex",   b_mem);
        $readmemh("tb_ref_out.hex", ref_out);
        if (cfg[13][0]) $readmemh("tb_ref_pool.hex", ref_pool);

        n_out  = cfg[1] * cfg[7] * cfg[7];
        n_pool = cfg[1] * cfg[14] * cfg[14];
        for (a = 0; a < n_out; a = a + 1) out_mem[a] = 16'hDEAD;   // catch unwritten

        $display("------------------------------------------------------------");
        $display("conv layer: C=%0d M=%0d R=%0d stride=%0d phases=%0d pad=%0d H=%0d E=%0d",
                 cfg[0], cfg[1], cfg[2], cfg[3], cfg[4], cfg[5], cfg[6], cfg[7]);
        $display("            p=%0d Su=%0d L=%0d shift=%0d out_shift=%0d pool=%0d",
                 cfg[8], cfg[9], cfg[10], cfg[11], cfg[12], cfg[13]);
        $display("------------------------------------------------------------");

        rst_n = 1'b0; start = 1'b0; pstart = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(negedge clk) start = 1'b1;
        @(negedge clk) start = 1'b0;
        while (!done) @(posedge clk);
        @(posedge clk);

        err_out = 0; shown = 0;
        for (a = 0; a < n_out; a = a + 1)
            if (out_mem[a] !== ref_out[a]) begin
                err_out = err_out + 1;
                if (shown < 10) begin
                    $display("  OUT MISMATCH [%0d] m=%0d y=%0d x=%0d  got %h  expected %h", a,
                             a / (cfg[7]*cfg[7]), (a / cfg[7]) % cfg[7], a % cfg[7],
                             out_mem[a], ref_out[a]);
                    shown = shown + 1;
                end
            end
        $display("conv output : %0d mismatches of %0d   (%0d cycles, plan estimate ~%0d k)",
                 err_out, n_out, cycles, cfg[15]);

        err_pool = 0;
        if (cfg[13][0]) begin
            t0 = 0;
            @(negedge clk) pstart = 1'b1;
            @(negedge clk) pstart = 1'b0;
            while (!pdone) begin @(posedge clk); t0 = t0 + 1; end
            @(posedge clk);
            shown = 0;
            for (a = 0; a < n_pool; a = a + 1)
                if (pool_mem[a] !== ref_pool[a]) begin
                    err_pool = err_pool + 1;
                    if (shown < 10) begin
                        $display("  POOL MISMATCH [%0d] got %h expected %h", a, pool_mem[a], ref_pool[a]);
                        shown = shown + 1;
                    end
                end
            $display("max pooling : %0d mismatches of %0d   (%0d cycles)", err_pool, n_pool, t0);
        end

        $display("------------------------------------------------------------");
        if (err_out == 0 && err_pool == 0) $display("LAYER PASS (bit-exact)");
        else                               $display("LAYER FAIL");
        $display("------------------------------------------------------------");
        $finish;
    end
endmodule
