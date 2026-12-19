`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// tb_tiled : one real AlexNet layer, tiled into calls, on accel_link_core
//
// The link itself is tested by tb_accel_link. Here the testbench writes each
// call's data straight into the core's buffers (as the Ethernet loader would),
// sets the config registers, starts the engine, and after the last channel
// chunk of a tile reads the tile back through the core's own read path
// (raw accumulator -> ReLU -> >> out_shift -> saturate), comparing it with the
// bit-exact Python reference of the WHOLE layer.
//   python make_tiled_tb.py --ref <real layer tb_*.hex> --layer conv3 [--mgroups N]
// -----------------------------------------------------------------------------
module tb_tiled;
    `include "tiled.vh"
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0, locked = 0;
    wire [15:0] led;  wire eth_rstn, utx;

    accel_link_core #(.PHY_RST_CYCLES(10), .CLKS_PER_BIT(16)) dut (
        .clk(clk), .rst_n(rst_n), .locked(locked), .led(led),
        .eth_rstn(eth_rstn), .eth_crsdv(1'b0), .eth_rxd(2'b00),
        .uart_rx_pin(1'b1), .uart_tx_pin(utx));

    reg [15:0] st  [0:N_WORDS-1];
    reg [15:0] ref_o [0:N_REF-1];
    integer pos, i, k, n_if, n_w, n_b, rdflag, mc, ec, ncall, nref, errors, shown;
    integer cycles_total;
    reg [15:0] v;

    task wr_in(input integer a, input [15:0] d);
        begin
            dut.u_in.copy[0].mem[a] = d; dut.u_in.copy[1].mem[a] = d;
            dut.u_in.copy[2].mem[a] = d; dut.u_in.copy[3].mem[a] = d;
            dut.u_in.copy[4].mem[a] = d; dut.u_in.copy[5].mem[a] = d;
            dut.u_in.copy[6].mem[a] = d; dut.u_in.copy[7].mem[a] = d;
        end
    endtask
    task wr_w(input integer a, input [15:0] d);
        begin
            dut.u_w.copy[0].mem[a] = d; dut.u_w.copy[1].mem[a] = d;
            dut.u_w.copy[2].mem[a] = d; dut.u_w.copy[3].mem[a] = d;
            dut.u_w.copy[4].mem[a] = d; dut.u_w.copy[5].mem[a] = d;
            dut.u_w.copy[6].mem[a] = d; dut.u_w.copy[7].mem[a] = d;
        end
    endtask

    initial begin
        $readmemh("tiled_calls.hex", st);
        $readmemh("tiled_ref.hex", ref_o);
        repeat (3) @(posedge clk); locked = 1;
        repeat (3) @(posedge clk); rst_n = 1;
        repeat (20) @(posedge clk);
        pos = 0; ncall = 0; nref = 0; errors = 0; shown = 0; cycles_total = 0;
        while (st[pos] == 16'hCA11) begin
            n_if = st[pos+1]; n_w = st[pos+2]; n_b = st[pos+3]; rdflag = st[pos+4];
            mc = st[pos+5]; ec = st[pos+6];
            pos = pos + 7;
            @(negedge clk);
            for (i = 0; i < 16; i = i + 1) dut.cfg[i] = st[pos + i];
            pos = pos + 16;
            for (i = 0; i < n_if; i = i + 1) wr_in(i, st[pos + i]);
            pos = pos + n_if;
            for (i = 0; i < n_w; i = i + 1) wr_w(i, st[pos + i]);
            pos = pos + n_w;
            for (i = 0; i < n_b; i = i + 1) dut.b_mem[i] = {st[pos + i], st[pos + n_b + i]};
            pos = pos + 2 * n_b;
            // start, as the 'R' command does
            force dut.run = 1'b1; @(negedge clk); release dut.run;
            @(posedge clk);
            while (dut.e_busy) @(posedge clk);
            repeat (4) @(posedge clk);
            cycles_total = cycles_total + dut.e_cycles;
            ncall = ncall + 1;
            if (rdflag) begin
                // read the tile back through the core's read path (buffer 3)
                force dut.rd_buf = 2'd3;
                for (k = 0; k < mc * ec * ec; k = k + 1) begin
                    force dut.rd_addr = k;
                    repeat (3) @(posedge clk);
                    v = dut.rd_data[15:0];
                    if (v !== ref_o[nref]) begin
                        errors = errors + 1;
                        if (shown < 10) begin
                            $display("  MISMATCH call %0d out %0d: got %h expected %h", ncall, k, v, ref_o[nref]);
                            shown = shown + 1;
                        end
                    end
                    nref = nref + 1;
                end
                release dut.rd_addr; release dut.rd_buf;
                $display("call %0d: tile read, %0d outputs checked so far, %0d mismatches", ncall, nref, errors);
            end
        end
        $display("%0d calls, %0d engine cycles in total, %0d outputs compared", ncall, cycles_total, nref);
        if (errors == 0 && nref == N_REF) $display("\n*** TILED LAYER PASS (bit-exact) ***");
        else $display("\n*** TILED LAYER FAIL: %0d mismatches ***", errors);
        $finish;
    end
endmodule
