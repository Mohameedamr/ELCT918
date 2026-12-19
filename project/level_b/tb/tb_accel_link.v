`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// tb_accel_link : the whole Level B link in simulation, self-checking
//
// Plays BOTH the PC and the PHY:
//   1. sends the Ethernet frames of make_link_tb.py over RMII (data: ifmap,
//      weights, bias; plus an ARP frame, a CRC error + resend, another port)
//   2. talks to the board over UART like host_run.py: ping, config, status,
//      read back the weights, RUN, wait for done, read the output buffer
//   3. compares the output with the bit-exact Python reference
//
//   cd sim && python ../python/make_link_tb.py --ref <prep_layer_tb output> --out .
//   then run_link.bat (xsim) or iverilog (see README)
// -----------------------------------------------------------------------------
module tb_accel_link;
    `include "link_expected.vh"
    localparam integer CPB = 16;              // UART clocks per bit (fast sim)

    reg clk = 0;
    always #10 clk = ~clk;                    // 50 MHz

    reg        rst_n = 0, locked = 0;
    reg        crs_dv = 0;  reg [1:0] rxd = 0;
    reg        urx = 1'b1;                    // PC -> FPGA serial line
    wire       utx;                           // FPGA -> PC
    wire [15:0] led;  wire eth_rstn;

    accel_link_core #(.PHY_RST_CYCLES(100), .CLKS_PER_BIT(CPB)) dut (
        .clk(clk), .rst_n(rst_n), .locked(locked), .led(led),
        .eth_rstn(eth_rstn), .eth_crsdv(crs_dv), .eth_rxd(rxd),
        .uart_rx_pin(urx), .uart_tx_pin(utx),
        .ddr_req(ddr_req), .ddr_we(ddr_we), .ddr_addr(ddr_addr), .ddr_wdata(ddr_wdata),
        .ddr_rdata(ddr_rdata), .ddr_ack(ddr_ack), .ddr_ready(ddr_ready), .ddr_timeout(ddr_timeout));

    // DDR2: behavioural model of Lab 7's ddr_if + MIG (simulation only)
    wire ddr_req, ddr_we, ddr_ack, ddr_ready, ddr_timeout;
    wire [25:0] ddr_addr;  wire [15:0] ddr_wdata, ddr_rdata;
`ifdef REAL_DDR_IF
    // the REAL Lab 7 ddr_if.v (clock-domain crossing included) + a model of
    // ram2ddr/MIG on its own asynchronous 150 MHz ui_clk
    wire [26:0] ram_a; wire [15:0] ram_dq_i, ram_dq_o;
    wire ram_cen, ram_oen, ram_wen, ram_ack_raw, calib_raw; wire [1:0] to_in;
    ddr_if #(.ADDR_W(26), .DATA_W(16), .GAP(2)) u_ddr_if (
        .clk(clk), .rst(~rst_n), .req(ddr_req), .we(ddr_we), .addr(ddr_addr), .wdata(ddr_wdata),
        .rdata(ddr_rdata), .ack(ddr_ack), .ready(ddr_ready), .timeout(ddr_timeout), .timeout_in(to_in),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .ram_ack_raw(ram_ack_raw), .calib_raw(calib_raw));
    ram2ddr_model u_ram (.rst_i(~rst_n), .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .calib_o(calib_raw), .ram_ack_o(ram_ack_raw));
`else
    ddr_model u_ddr (.clk(clk), .rst(~rst_n), .req(ddr_req), .we(ddr_we), .addr(ddr_addr),
        .wdata(ddr_wdata), .rdata(ddr_rdata), .ack(ddr_ack), .ready(ddr_ready), .timeout(ddr_timeout));
`endif

    // ---------------- PHY model (same as Lab 6 tb_eth_demo)
    reg [7:0]  frames [0:TOTAL_BYTES-1];
    reg [15:0] flen   [0:N_FRAMES-1];
    task dibit(input dv, input [1:0] d); begin @(posedge clk); #3 crs_dv = dv; rxd = d; end endtask
    task send_byte(input [7:0] b, input tg);
        integer k; for (k = 0; k < 4; k = k + 1) dibit(tg ? (k % 2) : 1'b1, b[2*k +: 2]);
    endtask
    task send_frame(input integer start, input integer len, input tg);
        integer i;
        begin
            repeat (3) dibit(1'b1, 2'b00);
            for (i = 0; i < 7; i = i + 1) send_byte(8'h55, 1'b0);
            send_byte(8'hD5, 1'b0);
            for (i = 0; i < len; i = i + 1) send_byte(frames[start + i], tg && (i >= len - 2));
            repeat (49) dibit(1'b0, 2'b00);
        end
    endtask

    // ---------------- UART model: PC side
    task u_send(input [7:0] b);
        integer k;
        begin
            urx = 1'b0; repeat (CPB) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin urx = b[k]; repeat (CPB) @(posedge clk); end
            urx = 1'b1; repeat (CPB) @(posedge clk);
        end
    endtask
    reg [7:0] rxq [0:8191];       // bytes received from the FPGA
    integer   rx_n = 0, rx_r = 0;
    integer   kk;  reg [7:0] sh;
    always begin
        @(negedge utx);
        repeat (CPB / 2) @(posedge clk);
        for (kk = 0; kk < 8; kk = kk + 1) begin repeat (CPB) @(posedge clk); sh[kk] = utx; end
        repeat (CPB) @(posedge clk);
        rxq[rx_n] = sh; rx_n = rx_n + 1;
    end
    task u_get(output [7:0] b);
        integer t;
        begin
            t = 0;
            while (rx_r >= rx_n && t < 200000) begin @(posedge clk); t = t + 1; end
            if (rx_r >= rx_n) begin $display("TIMEOUT waiting for a UART reply"); $finish; end
            b = rxq[rx_r]; rx_r = rx_r + 1;
        end
    endtask

    integer errors = 0;
    task expect_byte(input [7:0] e, input [8*12-1:0] what);
        reg [7:0] b;
        begin u_get(b); if (b !== e) begin
            $display("FAIL  %0s: reply %h, expected %h", what, b, e); errors = errors + 1; end
        end
    endtask

    // status: 25 bytes
    reg [8*25-1:0] st;
    task get_status;
        integer k; reg [7:0] b;
        begin u_send("S"); for (k = 0; k < 25; k = k + 1) begin u_get(b); st = {st[8*24-1:0], b}; end #1; end   // #1: let the st_* wires update
    endtask
    wire [7:0]  st_flags  = st[199:192];
    wire [31:0] st_pkts   = st[191:160];
    wire [15:0] st_crc    = st[159:144];
    wire [15:0] st_hdr    = st[143:128];
    wire [15:0] st_gap    = st[127:112];
    wire [15:0] st_drop   = st[111:96];
    wire [31:0] st_csum   = st[95:64];
    wire [31:0] st_cycles = st[63:32];
    wire [7:0]  st_ddr    = st[31:24];
    wire [15:0] st_ovf    = st[15:0];

    task read_words(input [7:0] bsel, input [23:0] addr, input [15:0] n);
        begin
            u_send("M"); u_send(bsel);
            u_send(addr[23:16]); u_send(addr[15:8]); u_send(addr[7:0]);
            u_send(n[15:8]); u_send(n[7:0]);
        end
    endtask

    reg [15:0] cfgv  [0:15];
    reg [15:0] ref_o [0:N_OUT-1];
    reg [15:0] ref_w [0:N_W-1];
    integer f, pos, i, nchk, shown;
    reg [7:0] b0, b1;
    reg [15:0] wv;

    initial begin
        $readmemh("link_frames.hex", frames);
        $readmemh("link_flen.hex", flen);
        $readmemh("link_cfg.hex", cfgv);
        $readmemh("link_ref_out.hex", ref_o);
        $readmemh("link_ref_w.hex", ref_w);

        repeat (5) @(posedge clk); locked = 1;
        repeat (5) @(posedge clk); rst_n = 1;
        wait (eth_rstn);

        // ---- 1. ping
        u_send("P");
        expect_byte("E", "ping"); expect_byte("9", "ping"); expect_byte("1", "ping"); expect_byte("8", "ping");
        if (errors == 0) $display("ok    ping -> E918");

        // ---- 2. data over Ethernet
        pos = 0;
        for (f = 0; f < N_FRAMES; f = f + 1) begin
            send_frame(pos, flen[f], f % 2);
            pos = pos + flen[f];
            repeat (FRAME_GAP) @(posedge clk);
        end
        repeat (3000) @(posedge clk);                 // let the loader finish
        if (USE_DDR) while (dut.wf_used != 0) @(posedge clk);

        get_status;
        $display("      status: packets %0d, CRC errors %0d, bad header %0d, seq gaps %0d, dropped %0d, checksum %h",
                 st_pkts, st_crc, st_hdr, st_gap, st_drop, st_csum);
        if (st_pkts !== EXP_PKTS || st_crc !== 1 || st_hdr !== 0 || st_gap !== 0 ||
            st_drop !== 0 || st_csum !== EXP_CSUM) begin
            $display("FAIL  status after loading (expected %0d packets, 1 CRC error, checksum %h)", EXP_PKTS, EXP_CSUM);
            errors = errors + 1;
        end else $display("ok    all %0d data packets arrived, the CRC-error packet was rejected", EXP_PKTS);

        // ---- 3. read back the first 64 weights over UART (after the DDR2 copy in DDR mode)
        if (USE_DDR) begin
            u_send("D"); u_send(8'd1);
            u_send(DDR_BASE[23:16]); u_send(DDR_BASE[15:8]); u_send(DDR_BASE[7:0]);
            u_send(N_W[15:8]); u_send(N_W[7:0]);
            expect_byte("K", "ddr copy");
        end
        nchk = 64; shown = 0;
        read_words(8'd1, 24'd0, nchk);
        for (i = 0; i < nchk; i = i + 1) begin
            u_get(b0); u_get(b1); wv = {b1, b0};
            if (wv !== ref_w[i]) begin
                errors = errors + 1;
                if (shown < 5) begin $display("FAIL  weight[%0d] = %h, expected %h", i, wv, ref_w[i]); shown = shown + 1; end
            end
        end
        $display("ok    read back %0d weights over UART", nchk);

        if (USE_DDR) begin
            if (st_ovf !== 0 || !st_ddr[0]) begin
                $display("FAIL  DDR2: calibrated %0d, FIFO overflows %0d", st_ddr[0], st_ovf); errors = errors + 1;
            end else
                $display("ok    weights stored in DDR2 and copied to the weight buffer ('D'), no FIFO overflow");
        end

        // ---- 4. configuration, run
        for (i = 0; i < 13; i = i + 1) begin
            u_send("C"); u_send(i[7:0]); u_send(cfgv[i][15:8]); u_send(cfgv[i][7:0]);
            expect_byte("K", "config");
        end
        u_send("R"); expect_byte("K", "run");
        st = 0;
        while (!st[193]) begin repeat (2000) @(posedge clk); get_status; end
        $display("ok    layer done: %0d cycles", st_cycles);

        // ---- 5. read the output
        read_words(8'd3, 24'd0, N_OUT);
        shown = 0;
        for (i = 0; i < N_OUT; i = i + 1) begin
            u_get(b0); u_get(b1); wv = {b1, b0};
            if (wv !== ref_o[i]) begin
                errors = errors + 1;
                if (shown < 10) begin $display("FAIL  out[%0d] = %h, expected %h", i, wv, ref_o[i]); shown = shown + 1; end
            end
        end
        $display("      output: %0d words read over UART and compared", N_OUT);

        if (errors == 0) $display("\n*** LINK PASS: PC -> Ethernet -> accelerator -> UART -> PC, bit-exact ***");
        else             $display("\n*** LINK FAIL: %0d errors ***", errors);
        $finish;
    end

    initial begin #200_000_000; $display("TIMEOUT (global)"); $finish; end
endmodule
