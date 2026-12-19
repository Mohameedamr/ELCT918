//============================================================================
// tb_ddr_chain.v -- mem_ctrl -> ddr_if -> ram2ddr -> MIG model, SIMULATION ONLY
// ELCT918 Lab Assignment 7, Task 1 debug
//
// Same wiring as ddr_sweep_top, minus the Clocking Wizard (clocks are driven
// directly) and with tb/ddr_mig_model.v standing in for the MIG. Runs a short
// write-then-read sweep with the address-as-data pattern and reports PASS,
// errors, TIMEOUT, and cycles per access.
//
//   xvhdl rtl/ram2ddr_fixed.vhd
//   xvlog tb/ddr_mig_model.v rtl/ddr_if.v rtl/mem_ctrl.v tb/tb_ddr_chain.v
//   xelab tb_ddr_chain -s tb_ddr_chain ; xsim tb_ddr_chain -R
//============================================================================
`timescale 1ps / 1ps

module tb_ddr_chain;
    localparam integer ADDR_W = 26;
    localparam integer N      = 256;                 // words to sweep

    reg clk100 = 0, clk200 = 0;
    always #5000 clk100 = ~clk100;
    always #2500 clk200 = ~clk200;

    reg locked = 0;
    reg rst    = 1;
    initial begin
        #200000  locked = 1;
        #100000  @(posedge clk100) rst <= 0;
    end

    // ---- wrapper
    wire [26:0] ram_a;
    wire [15:0] ram_dq_i, ram_dq_o;
    wire        ram_cen, ram_oen, ram_wen, ram_ack_raw, calib_raw;
    wire [15:0] ddr2_dq;  wire [1:0] ddr2_dqs_p, ddr2_dqs_n;
    wire [12:0] ddr2_addr; wire [2:0] ddr2_ba;
    wire ddr2_ras_n, ddr2_cas_n, ddr2_we_n;
    wire [0:0] ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt;
    wire [1:0] ddr2_dm;

    ram2ddr u_ram (
        .clk_200MHz_i(clk200), .rst_i(~locked), .device_temp_i(12'd0),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .ram_ub(1'b0), .ram_lb(1'b0),
        .calib_o(calib_raw), .ram_ack_o(ram_ack_raw), .dbg_o(),
        .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba), .ddr2_ras_n(ddr2_ras_n),
        .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n), .ddr2_ck_p(ddr2_ck_p),
        .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke), .ddr2_cs_n(ddr2_cs_n),
        .ddr2_dm(ddr2_dm), .ddr2_odt(ddr2_odt), .ddr2_dq(ddr2_dq),
        .ddr2_dqs_p(ddr2_dqs_p), .ddr2_dqs_n(ddr2_dqs_n));

    // ---- adapter
    wire mem_req, mem_we, mem_ack, ready, timeout;
    wire [ADDR_W-1:0] mem_addr;
    wire [15:0] mem_wdata, mem_rdata;

    ddr_if #(.ADDR_W(ADDR_W), .DATA_W(16)) u_if (
        .clk(clk100), .rst(rst),
        .req(mem_req), .we(mem_we), .addr(mem_addr), .wdata(mem_wdata),
        .rdata(mem_rdata), .ack(mem_ack), .ready(ready), .timeout(timeout), .timeout_in(),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .ram_ack_raw(ram_ack_raw), .calib_raw(calib_raw));

    // ---- controller, started once the wrapper reports calibrated
    reg  ran = 0;
    wire start = ~ran & ready & ~rst;
    always @(posedge clk100) if (start) ran <= 1;

    wire busy, done, pass;
    wire [31:0] err_count, wr_cycles, rd_cycles;

    mem_ctrl #(.DATA_W(16), .ADDR_W(ADDR_W)) u_ctrl (
        .clk(clk100), .rst(rst), .start(start),
        .pattern(3'd5), .op_write(1'b1), .op_read(1'b1), .loop(1'b0),
        .a_start({ADDR_W{1'b0}}), .a_end(N-1),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
        .busy(busy), .done(done), .pass(pass), .err_count(err_count),
        .wr_cycles(wr_cycles), .rd_cycles(rd_cycles));

    // ---- progress: log the first few accesses at the ram_* boundary
    integer n_acc = 0;
    always @(negedge ram_cen) begin
        n_acc = n_acc + 1;
        if (n_acc <= 4)
            $display("%t  access %0d  %s  byte addr %h  data %h", $time, n_acc,
                     ram_wen ? "READ " : "WRITE", ram_a, ram_dq_i);
    end

    // ---- finish
    reg finish = 0;
    initial begin
        wait (done === 1'b1 || timeout === 1'b1);
        #50000 finish = 1;
    end
    initial begin
        #(64'd200_000_000);                         // 200 us safety
        $display("TB: wall-clock limit reached");
        finish = 1;
    end
    initial begin
        wait (finish);
        $display("--------------------------------------------------------");
        $display(" calibrated   %0d", ready);
        $display(" done         %0d   pass %0d   errors %0d", done, pass, err_count);
        $display(" TIMEOUT      %0d", timeout);
        $display(" accesses     %0d (CEN falls)", n_acc);
        $display(" wr_cycles    %0d  = %0.1f cycles/write", wr_cycles, wr_cycles*1.0/N);
        $display(" rd_cycles    %0d  = %0.1f cycles/read",  rd_cycles, rd_cycles*1.0/N);
        $display(" ddr_if state %0d (1 SETUP, 2 ACCESS, 4 TIMEOUT)   ram_cen %b  ack_raw %b",
                 u_if.st, ram_cen, ram_ack_raw);
        $display("--------------------------------------------------------");
        $finish;
    end
endmodule
