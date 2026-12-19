`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// accel_link_top : Level B on the Nexys 4 DDR. Set this as the top module.
// Clocking and PHY clock forwarding are the same as Lab 6 eth_demo_top.
//   LED15 clock locked   LED14 PHY out of reset   LED13 a CRC error was seen
//   LED12 RX activity    LED11 toggles per packet LED10 DDR2 calibrated
//   LED9 DDR2 timeout    LED8 DDR2 copy busy      LED4 engine busy  LED3 done
//   BTNC  reset (the Ethernet link stays up)
// -----------------------------------------------------------------------------
module accel_link_top #(
    parameter integer ROWS     = 8,   // 8 -> 64 PEs (main design), 4 -> 32 PEs (second configuration)
    parameter integer BAUD_DIV = 54   // 50 MHz / 54 = 921,600 baud (434 -> 115,200)
) (
    input         CLK100MHZ,
    input         BTNC,
    output [15:0] LED,
    input         UART_TXD_IN,     // from the PC (USB-UART bridge)
    output        UART_RXD_OUT,    // to the PC
    output        ETH_REFCLK,
    output        ETH_RSTN,
    input         ETH_CRSDV,
    input  [1:0]  ETH_RXD,
    input         ETH_RXERR,
    output        ETH_TXEN,
    output [1:0]  ETH_TXD,
    output        ETH_MDC,
    inout         ETH_MDIO,
    // DDR2 (pins are constrained by the MIG IP itself, as in Lab 7)
    output [12:0] ddr2_addr,
    output [2:0]  ddr2_ba,
    output        ddr2_ras_n,
    output        ddr2_cas_n,
    output        ddr2_we_n,
    output [0:0]  ddr2_ck_p,
    output [0:0]  ddr2_ck_n,
    output [0:0]  ddr2_cke,
    output [0:0]  ddr2_cs_n,
    output [1:0]  ddr2_dm,
    output [0:0]  ddr2_odt,
    inout  [15:0] ddr2_dq,
    inout  [1:0]  ddr2_dqs_p,
    inout  [1:0]  ddr2_dqs_n
);
    wire clk_fb, clk50_unbuf, clk50_phy_unbuf, clk200_unbuf, clk50, clk50_phy, clk200, locked;
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(10.0), .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(20.0), .CLKOUT1_DIVIDE(20), .CLKOUT1_PHASE(288.0),
        .CLKOUT2_DIVIDE(5)                       // 1000/5 = 200 MHz for the MIG (Lab 7)
    ) u_mmcm (
        .CLKIN1(CLK100MHZ), .CLKFBIN(clk_fb), .CLKFBOUT(clk_fb),
        .CLKOUT0(clk50_unbuf), .CLKOUT1(clk50_phy_unbuf),
        .LOCKED(locked), .RST(1'b0), .PWRDWN(1'b0),
        .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2(clk200_unbuf), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUTB());
    BUFG u_bufg     (.I(clk50_unbuf),     .O(clk50));
    BUFG u_bufg_phy (.I(clk50_phy_unbuf), .O(clk50_phy));
    BUFG u_bufg_200 (.I(clk200_unbuf),    .O(clk200));
    ODDR #(.DDR_CLK_EDGE("OPPOSITE_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) u_refclk (
        .Q(ETH_REFCLK), .C(clk50_phy), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));

    // synchronous, active-low reset for all our logic (BTNC or clock not locked)
    reg [2:0] rst_n_sync = 3'b000;
    always @(posedge clk50) rst_n_sync <= {rst_n_sync[1:0], ~(BTNC | ~locked)};

    wire        ddr_req, ddr_we, ddr_ack, ddr_ready, ddr_timeout;
    wire [25:0] ddr_addr;
    wire [15:0] ddr_wdata, ddr_rdata;

    accel_link_core #(.ROWS(ROWS), .CLKS_PER_BIT(BAUD_DIV)) u_core (
        .clk(clk50), .rst_n(rst_n_sync[2]), .locked(locked), .led(LED),
        .eth_rstn(ETH_RSTN), .eth_crsdv(ETH_CRSDV), .eth_rxd(ETH_RXD),
        .uart_rx_pin(UART_TXD_IN), .uart_tx_pin(UART_RXD_OUT),
        .ddr_req(ddr_req), .ddr_we(ddr_we), .ddr_addr(ddr_addr), .ddr_wdata(ddr_wdata),
        .ddr_rdata(ddr_rdata), .ddr_ack(ddr_ack), .ddr_ready(ddr_ready), .ddr_timeout(ddr_timeout));

    // ---------------- DDR2: Lab 7 ddr_if (req/ack, 2-flop CDC) + ram2ddr (MIG wrapper)
    wire [26:0] ram_a;
    wire [15:0] ram_dq_i, ram_dq_o;
    wire        ram_cen, ram_oen, ram_wen, ram_ack_raw, calib_raw;
    wire [7:0]  ram_dbg;
    wire [1:0]  ddr_timeout_in;

    ddr_if #(.ADDR_W(26), .DATA_W(16), .GAP(2)) u_ddr_if (   // GAP 2 @ 50 MHz = 40 ns, same as Lab 7
        .clk(clk50), .rst(~rst_n_sync[2]),       // Lab 7 module, active-high reset, unchanged
        .req(ddr_req), .we(ddr_we), .addr(ddr_addr), .wdata(ddr_wdata),
        .rdata(ddr_rdata), .ack(ddr_ack), .ready(ddr_ready),
        .timeout(ddr_timeout), .timeout_in(ddr_timeout_in),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .ram_ack_raw(ram_ack_raw), .calib_raw(calib_raw));

    ram2ddr u_ram (
        .clk_200MHz_i(clk200), .rst_i(~locked), .device_temp_i(12'd0),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen),
        .ram_ub(1'b0), .ram_lb(1'b0),
        .calib_o(calib_raw), .ram_ack_o(ram_ack_raw), .dbg_o(ram_dbg),
        .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba), .ddr2_ras_n(ddr2_ras_n),
        .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n), .ddr2_ck_p(ddr2_ck_p),
        .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke), .ddr2_cs_n(ddr2_cs_n),
        .ddr2_dm(ddr2_dm), .ddr2_odt(ddr2_odt), .ddr2_dq(ddr2_dq),
        .ddr2_dqs_p(ddr2_dqs_p), .ddr2_dqs_n(ddr2_dqs_n));

    assign ETH_TXEN = 1'b0;
    assign ETH_TXD  = 2'b00;
    assign ETH_MDC  = 1'b0;
    assign ETH_MDIO = 1'bz;
endmodule
