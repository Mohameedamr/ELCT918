//============================================================================
// tb_power_bram.v -- stimulus for the Task 3 BRAM power runs
// ELCT918 Lab Assignment 7, Task 3
//
// Drives the POST-IMPLEMENTATION netlist of bram_power_top so that a SAIF
// recorded here describes the nets that actually exist in the placed and
// routed design.
//
// Why the netlist and not the RTL: Lab 5 tried an RTL SAIF and Vivado matched
// only 13 % of the nets in the implemented design, because synthesis renames,
// merges and retimes almost everything. Annotating the post-implementation
// functional netlist instead raised the match to 97 % and the confidence from
// Low to High.
//
// The case is read from power_case.txt in the simulation directory, one line:
//
//     <pattern> <opw> <opr>          e.g.  4 0 1
//
//   pattern  0 zeros · 1 ones · 2 alternating · 3 55/AA · 4 LFSR · 5 address
//   opw/opr  1 0 = write only, 0 1 = read only
//
// A file rather than plusargs because xsim is started through a .bat wrapper
// on Windows, and cmd.exe splits "PATTERN=4" at the '='.
//
// EVERY CASE FILLS THE MEMORY FIRST. The netlist's block RAM powers up as
// all zeros. A read-only run on an empty memory would read zeros for every
// pattern, and a write run would measure the first pass, in which cells
// flip from 0 to the pattern and the read-first output port toggles with
// them -- not the steady state of a board that loops forever. So the
// testbench first runs write-only with the same pattern for PREFILL_NS
// (enough words to cover the whole SAIF window, at 6 cycles per word), then
// pulses reset -- which clears the controller, not the RAM contents -- and
// starts the requested mode. The driving Tcl opens the SAIF only after that.
// (The first-pass write results are kept separately as *_firstpass.)
//
// Plain Verilog-2001.
//============================================================================

`timescale 1ns / 1ps

module tb_power_bram;

    parameter integer PREFILL_NS = 260000;  // 4333 words written, > 3334 read in 200 us

    reg         CLK100MHZ  = 1'b0;
    reg         CPU_RESETN = 1'b0;
    reg  [15:0] SW         = 16'd0;
    wire [15:0] LED;

    bram_power_top dut (
        .CLK100MHZ  (CLK100MHZ),
        .CPU_RESETN (CPU_RESETN),
        .SW         (SW),
        .LED        (LED)
    );

    always #5 CLK100MHZ = ~CLK100MHZ;       // 100 MHz

    integer pat = 5;
    integer opw = 1;
    integer opr = 0;
    integer fd, n;

    initial begin
        fd = $fopen("power_case.txt", "r");
        if (fd != 0) begin
            n = $fscanf(fd, "%d %d %d", pat, opw, opr);
            $fclose(fd);
        end

        $display("=== tb_power_bram : PATTERN=%0d  OPW=%0d  OPR=%0d ===",
                 pat, opw, opr);

        SW      = 16'd0;
        SW[2:0] = pat[2:0];

        // fill phase: write the same pattern first, then restart in the
        // requested mode. Both operations are measured in the steady state
        // the board reaches after its first loop: mem_ctrl re-seeds the LFSR
        // every pass, so from pass two on every write stores the value the
        // cell already holds.
        SW[3] = 1'b1;
        SW[4] = 1'b0;
        CPU_RESETN = 1'b0;
        repeat (20) @(posedge CLK100MHZ);
        CPU_RESETN = 1'b1;
        #(PREFILL_NS);
        $display("[%0t] prefill done, starting the measured mode", $time);
        CPU_RESETN = 1'b0;
        repeat (20) @(posedge CLK100MHZ);
        SW[3] = opw[0];
        SW[4] = opr[0];
        repeat (5) @(posedge CLK100MHZ);
        CPU_RESETN = 1'b1;
    end

    // The SAIF window is set by the xsim Tcl script that drives this
    // testbench: it starts 3 us after the final reset release.

endmodule
