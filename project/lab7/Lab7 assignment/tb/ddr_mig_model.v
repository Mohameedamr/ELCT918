//============================================================================
// ddr_mig_model.v -- behavioural stand-in for the MIG "ddr" IP, SIMULATION ONLY
// ELCT918 Lab Assignment 7, Task 1 debug
//
// Models only the MIG *user (app_*) interface* as seen by ram2ddr_fixed.vhd:
// DDR2 x16, BL8, 2:1 PHY ratio -> 64-bit app data, one BL8 burst = 2 beats.
// It does not model the DDR2 pins or calibration timing; it exists to test the
// handshake logic of mem_ctrl -> ddr_if -> ram2ddr without hardware.
//
//   ui_clk            150 MHz (3333 ps memory clock / 2)
//   init_calib        rises CAL_NS after sys_rst is released
//   app_rdy/wdf_rdy   high, with pseudo-random one-cycle stalls (STALL=1)
//   writes            data beats queue in a FIFO; a write command consumes
//                     two beats (the 2nd must carry app_wdf_end) and applies
//                     the byte mask (1 = byte NOT written)
//   reads             two beats returned RD_LAT ui_clk cycles after accept
//
// Protocol violations are reported with $display("MODEL ERROR ...").
//============================================================================
`timescale 1ps / 1ps

module ddr #(
    parameter integer CAL_NS = 2000,
    parameter integer RD_LAT = 20,
    parameter integer STALL  = 1
) (
    inout  wire [15:0] ddr2_dq,
    inout  wire [1:0]  ddr2_dqs_p,
    inout  wire [1:0]  ddr2_dqs_n,
    output wire [12:0] ddr2_addr,
    output wire [2:0]  ddr2_ba,
    output wire        ddr2_ras_n,
    output wire        ddr2_cas_n,
    output wire        ddr2_we_n,
    output wire [0:0]  ddr2_ck_p,
    output wire [0:0]  ddr2_ck_n,
    output wire [0:0]  ddr2_cke,
    output wire [0:0]  ddr2_cs_n,
    output wire [1:0]  ddr2_dm,
    output wire [0:0]  ddr2_odt,
    input  wire        sys_clk_i,
    input  wire        sys_rst,              // active low
    input  wire [26:0] app_addr,
    input  wire [2:0]  app_cmd,
    input  wire        app_en,
    input  wire [63:0] app_wdf_data,
    input  wire        app_wdf_end,
    input  wire [7:0]  app_wdf_mask,
    input  wire        app_wdf_wren,
    output reg  [63:0] app_rd_data,
    output reg         app_rd_data_end,
    output reg         app_rd_data_valid,
    output reg         app_rdy,
    output reg         app_wdf_rdy,
    input  wire        app_sr_req,
    output wire        app_sr_active,
    input  wire        app_ref_req,
    output wire        app_ref_ack,
    input  wire        app_zq_req,
    output wire        app_zq_ack,
    output reg         ui_clk,
    output reg         ui_clk_sync_rst,
    input  wire [11:0] device_temp_i,
    output reg         init_calib_complete
);
    assign ddr2_addr = 0; assign ddr2_ba = 0; assign ddr2_ras_n = 1;
    assign ddr2_cas_n = 1; assign ddr2_we_n = 1; assign ddr2_ck_p = 0;
    assign ddr2_ck_n = 1; assign ddr2_cke = 0; assign ddr2_cs_n = 1;
    assign ddr2_dm = 0; assign ddr2_odt = 0;
    assign app_sr_active = 0; assign app_ref_ack = 0; assign app_zq_ack = 0;

    // ---------------------------------------------------------- ui_clk, reset
    initial ui_clk = 1'b0;
    always #3333 ui_clk = ~ui_clk;          // 6.667 ns period = 150 MHz

    initial begin
        ui_clk_sync_rst     = 1'b1;
        init_calib_complete = 1'b0;
        wait (sys_rst === 1'b1);            // released (active low)
        #100000;  @(posedge ui_clk) ui_clk_sync_rst <= 1'b0;
        #(CAL_NS*1000);
        @(posedge ui_clk) init_calib_complete <= 1'b1;
    end

    // ------------------------------------------------------------- storage
    reg [127:0] mem [0:4095];               // 4096 bursts x 8 words = 64 KiB
    integer i;
    initial for (i = 0; i < 4096; i = i + 1) mem[i] = {128{1'bx}};

    // write-data FIFO
    reg [63:0] wq_d [0:15];
    reg [7:0]  wq_m [0:15];
    reg        wq_e [0:15];
    integer    wq_n = 0;

    // pending write commands
    reg [26:0] wc_a [0:15];
    integer    wc_n = 0;

    // read return pipeline
    reg [26:0] rd_a  [0:63];
    integer    rd_t  [0:63];
    integer    rd_n = 0;
    integer    cyc  = 0;
    reg        rd_second = 1'b0;
    reg [26:0] rd_cur;

    reg [31:0] lfsr = 32'h1234_5678;
    integer    nwr = 0, nrd = 0, nlog = 0;

    function [63:0] merge;
        input [63:0] old_d, new_d;
        input [7:0]  m;
        integer b;
        begin
            for (b = 0; b < 8; b = b + 1)
                merge[b*8 +: 8] = m[b] ? old_d[b*8 +: 8] : new_d[b*8 +: 8];
        end
    endfunction

    integer k;
    reg [127:0] w;
    always @(posedge ui_clk) begin
        cyc  <= cyc + 1;
        lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};

        // default outputs
        app_rd_data_valid <= 1'b0;
        app_rd_data_end   <= 1'b0;

        if (ui_clk_sync_rst || !init_calib_complete) begin
            app_rdy     <= 1'b0;
            app_wdf_rdy <= 1'b0;
        end else begin
            app_rdy     <= ~(STALL && lfsr[2:0] == 3'd0);
            app_wdf_rdy <= ~(STALL && lfsr[5:3] == 3'd0) && (wq_n < 14);

            // ---- log the first few interface events
            if (nlog < 12 && app_wdf_wren && app_wdf_rdy) begin
                nlog = nlog + 1;
                $display("%t  MODEL wdf beat  data %h mask %b end %b",
                         $time, app_wdf_data, app_wdf_mask, app_wdf_end);
            end
            if (nlog < 12 && app_en && app_rdy) begin
                nlog = nlog + 1;
                $display("%t  MODEL cmd %s addr %h", $time,
                         app_cmd == 3'b001 ? "READ " : "WRITE", app_addr);
            end

            // ---- write data accepted
            if (app_wdf_wren && app_wdf_rdy) begin
                wq_d[wq_n] = app_wdf_data;
                wq_m[wq_n] = app_wdf_mask;
                wq_e[wq_n] = app_wdf_end;
                wq_n = wq_n + 1;
            end

            // ---- command accepted
            if (app_en && app_rdy) begin
                if (app_addr[2:0] != 3'd0)
                    $display("MODEL ERROR %t: app_addr %h not burst aligned", $time, app_addr);
                if (app_cmd == 3'b000) begin
                    wc_a[wc_n] = app_addr; wc_n = wc_n + 1;
                end else if (app_cmd == 3'b001) begin
                    rd_a[rd_n] = app_addr; rd_t[rd_n] = cyc + RD_LAT; rd_n = rd_n + 1;
                end else
                    $display("MODEL ERROR %t: unexpected app_cmd %b", $time, app_cmd);
            end

            // ---- retire one write when its command and two beats are present
            if (wc_n > 0 && wq_n >= 2) begin
                if (wq_e[0] !== 1'b0 || wq_e[1] !== 1'b1)
                    $display("MODEL ERROR %t: BL8 write beats end flags %b%b (want 0,1)",
                             $time, wq_e[0], wq_e[1]);
                w = mem[wc_a[0][14:3]];
                w[63:0]   = merge(w[63:0],   wq_d[0], wq_m[0]);
                w[127:64] = merge(w[127:64], wq_d[1], wq_m[1]);
                mem[wc_a[0][14:3]] = w;
                for (k = 0; k < 14; k = k + 1) begin
                    wq_d[k] = wq_d[k+2]; wq_m[k] = wq_m[k+2]; wq_e[k] = wq_e[k+2];
                end
                wq_n = wq_n - 2;
                for (k = 0; k < 15; k = k + 1) wc_a[k] = wc_a[k+1];
                wc_n = wc_n - 1;
                nwr  = nwr + 1;
            end

            // ---- return reads, two beats each
            if (rd_second) begin
                app_rd_data       <= mem[rd_cur[14:3]][127:64];
                app_rd_data_valid <= 1'b1;
                app_rd_data_end   <= 1'b1;
                rd_second         <= 1'b0;
            end else if (rd_n > 0 && cyc >= rd_t[0]) begin
                rd_cur             = rd_a[0];
                app_rd_data       <= mem[rd_a[0][14:3]][63:0];
                app_rd_data_valid <= 1'b1;
                rd_second         <= 1'b1;
                for (k = 0; k < 63; k = k + 1) begin
                    rd_a[k] = rd_a[k+1]; rd_t[k] = rd_t[k+1];
                end
                rd_n = rd_n - 1;
                nrd  = nrd + 1;
            end
        end
    end
endmodule
