## ELCT918 Level B link, Nexys 4 DDR (xc7a100tcsg324-1), top module: accel_link_top

## Clock 100 MHz
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports CLK100MHZ]
create_clock -period 10.000 -name sys_clk [get_ports CLK100MHZ]

## Reset: centre button BTNC (active high). Clears the counters and restarts the receiver.
## The PHY is not reset by it, so the Ethernet link stays up.
set_property -dict {PACKAGE_PIN N17 IOSTANDARD LVCMOS33} [get_ports BTNC]


## LEDs
set_property -dict {PACKAGE_PIN H17 IOSTANDARD LVCMOS33} [get_ports {LED[0]}]
set_property -dict {PACKAGE_PIN K15 IOSTANDARD LVCMOS33} [get_ports {LED[1]}]
set_property -dict {PACKAGE_PIN J13 IOSTANDARD LVCMOS33} [get_ports {LED[2]}]
set_property -dict {PACKAGE_PIN N14 IOSTANDARD LVCMOS33} [get_ports {LED[3]}]
set_property -dict {PACKAGE_PIN R18 IOSTANDARD LVCMOS33} [get_ports {LED[4]}]
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {LED[5]}]
set_property -dict {PACKAGE_PIN U17 IOSTANDARD LVCMOS33} [get_ports {LED[6]}]
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {LED[7]}]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33} [get_ports {LED[8]}]
set_property -dict {PACKAGE_PIN T15 IOSTANDARD LVCMOS33} [get_ports {LED[9]}]
set_property -dict {PACKAGE_PIN U14 IOSTANDARD LVCMOS33} [get_ports {LED[10]}]
set_property -dict {PACKAGE_PIN T16 IOSTANDARD LVCMOS33} [get_ports {LED[11]}]
set_property -dict {PACKAGE_PIN V15 IOSTANDARD LVCMOS33} [get_ports {LED[12]}]
set_property -dict {PACKAGE_PIN V14 IOSTANDARD LVCMOS33} [get_ports {LED[13]}]
set_property -dict {PACKAGE_PIN V12 IOSTANDARD LVCMOS33} [get_ports {LED[14]}]
set_property -dict {PACKAGE_PIN V11 IOSTANDARD LVCMOS33} [get_ports {LED[15]}]

## USB-UART bridge (names as in the Digilent master XDC)
set_property -dict {PACKAGE_PIN C4  IOSTANDARD LVCMOS33} [get_ports UART_TXD_IN]
set_property -dict {PACKAGE_PIN D4  IOSTANDARD LVCMOS33} [get_ports UART_RXD_OUT]

## SMSC LAN8720A Ethernet PHY (RMII)
set_property -dict {PACKAGE_PIN D5  IOSTANDARD LVCMOS33 SLEW FAST} [get_ports ETH_REFCLK]
set_property -dict {PACKAGE_PIN B3  IOSTANDARD LVCMOS33} [get_ports ETH_RSTN]
set_property -dict {PACKAGE_PIN D9  IOSTANDARD LVCMOS33} [get_ports ETH_CRSDV]
set_property -dict {PACKAGE_PIN C10 IOSTANDARD LVCMOS33} [get_ports ETH_RXERR]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[0]}]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[1]}]
set_property -dict {PACKAGE_PIN B9  IOSTANDARD LVCMOS33} [get_ports ETH_TXEN]
set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[0]}]
set_property -dict {PACKAGE_PIN A8  IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[1]}]
set_property -dict {PACKAGE_PIN C9  IOSTANDARD LVCMOS33} [get_ports ETH_MDC]
set_property -dict {PACKAGE_PIN A9  IOSTANDARD LVCMOS33} [get_ports ETH_MDIO]
set_property PULLUP true [get_ports ETH_MDIO]

## RXD and CRS_DV are sampled by flip-flops inside the I/O blocks (IOB = TRUE
## in eth_demo_core.v), so their timing is fixed by the silicon and the -4 ns clock
## shift in eth_demo_top.v. We do not add set_input_delay constraints here;
## Vivado will list these inputs as "unconstrained" in the timing report.

#============================================================================
# DDR2 (17 Dec). The DDR2 pins are NOT here: the MIG IP "ddr" (Lab 7) brings
# its own pin constraints. Below: the clock-domain crossings between our
# 50 MHz core and the MIG's ui_clk, copied from Lab 7 (both sides have 2-flop
# synchronisers, and ram_dq_o is only sampled after the synchronised ack).
#============================================================================
set_false_path -to   [get_cells u_ram/in_s1_reg[*]]
set_false_path -to   [get_cells u_ram/rst_s1_reg]
set_false_path -from [get_cells u_ram/ram_dq_o_reg[*]]
set_false_path -from [get_cells u_ram/ack_r_reg]
set_false_path -to   [get_cells u_ddr_if/ack_sync_reg[0]]
set_false_path -to   [get_cells u_ddr_if/cal_sync_reg[0]]
