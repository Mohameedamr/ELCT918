# ELCT918 Level B: PC <-> FPGA link (Ethernet data, UART control)

Built on the Lab 6 Ethernet receiver (RMII.v, crc32_eth.v and udp_rx.v, unchanged in `rtl/lab6/`)
and the Day 3 conv layer engine (unchanged). Lab 8 had no RTL of its own, so the command layer is ours.

```
 PC (host_run.py)                         FPGA (accel_link_core, 50 MHz)
 ----------------                         ------------------------------
 UDP broadcast :5005  --Ethernet-->  RMII -> udp_rx -> eth_loader --> ifmap / weight / bias buffers
 pyserial COMx        <--UART----->  uart_rx/tx <-> cmd_unit --> config regs, RUN, read buffers
                                     conv_layer_engine (64 Lab 5 PEs) --> output buffer
```

## Data packet (UDP payload, at most 1472 bytes)
| byte | meaning |
|---|---|
| 0 | 0xE9 magic |
| 1 | buffer: 0 ifmap, 1 weights, 2 bias |
| 2-3 | sequence number (to find lost packets) |
| 4-6 | word address of the first word |
| 7 | 0 |
| 8.. | words, little endian: 2 bytes (ifmap, weights) or 4 bytes (bias) |

**Fix for the Lab 6 problem** (the payload is written before the CRC is known): eth_loader writes the payload
into a 4 KiB FIFO *tentatively*. Only `pkt_good` moves the commit pointer. A bad packet is simply
overwritten by the next one and never reaches the buffers.

## Commands (UART 921,600 8N1)
| send | reply |
|---|---|
| `P` | `E918` |
| `S` | 25 status bytes: flags (busy, done), packets, CRC errors, bad header, sequence gaps, dropped, data checksum, cycles, DDR2 flags (calibrated, timeout, copy busy), DDR2 FIFO fill / 8, FIFO overflows |
| `Z` | `K`: clears the counters |
| `C idx val16` | `K`: config register idx (same order as tb_cfg.hex) |
| `R` | `K` (or `B` if busy): runs the layer |
| `M buf addr24 n16` | n words of buffer 0..3 (3 = output) |
| `D dst src24 n16` | `K` once n words DDR2[src..] are copied to the ifmap (dst 0) or weight (dst 1) buffer |

## Run it in simulation (no board)
```
cd project\level_b\sim
call D:\Vivado2020.1\Vivado\2020.1\settings64.bat
run_link.bat stride4
```
Expected: `LINK PASS` (the synthetic stride-4 layer: 9 data packets, 1 CRC error rejected, 5991 cycles, 392 outputs bit-exact).

## Run it on the board
1. Vivado project, part xc7a100tcsg324-1. Add every `rtl\*.v` and `rtl\lab6\*.v` file, plus Day 3's `conv_layer_engine.v`
   and Lab 5's `eyeriss_rs_pe.v`. Add `constraints\accel_link.xdc`. Set `accel_link_top` as top. Generate the bitstream and program the board.
2. Network setup is the same as Lab 6 (192.168.10.1 / 255.255.255.0 on the Ethernet adapter). Plug in the USB cable and find the COM port in Device Manager.
3. `pip install pyserial`, then:
```
cd project\level_b\python
python ..\..\elct918_day3\python\prep_layer_tb.py --synthetic stride4 --out ref
python host_run.py --ref ref --com COM5
```
Expected: `BOARD PASS (bit-exact)`.

## Real AlexNet layers on the board (tiling, 17 Dec)
A real layer is far larger than the 4096-word on-chip buffers, so `python/tiler.py` splits it into
**calls**: a channel chunk x a filter chunk (p filters) x a square output tile. The host pads the image
and sends only the input window a tile needs, so every call runs with pad = 0.

The output buffer now holds the **raw 20-bit accumulator**. Config register 15 bit 0 ("continue")
makes a call ADD its accumulator to what is there (mod 2^20) instead of overwriting. The first channel
chunk carries the bias, the others have zero bias. Mod-2^20 addition does not depend on order, so the
chunked layer is bit-exact. Reading buffer 3 applies ReLU, >> out_shift and saturation on the way out.

| Layer | Tiles | Channel chunks | Filter chunks | Calls |
|---|---|---|---|---|
| conv1 | 4x4 of 14x14 (window 63) | 3 x 1 | 4 x 16 | 192 |
| conv2 | 3x3 of 9x9 (window 13) | 11 x 6 | 8 x 24 | 792 |
| conv3 | 1 (13x13) | 11 x 18 | 16 x 24 | 176 |
| conv4 | 1 (13x13) | 22 x 18 | 16 x 16 | 352 |
| conv5 | 1 (13x13) | 15 x 18 | 16 x 16 | 240 |

Checks: `check_tiling.py` (Python, all 5 layers, 0 mismatches), `tb_tiled.v` (RTL, real conv3, bit-exact),
`fake_board_test.py` (the whole board_run.py flow against a software board, all 5 layers bit-exact).

Run on the board (UART is now 921,600 baud; rebuild the bitstream first):
```
python board_run.py --com COM4 --images 5
python board_run.py --com COM4 --images 100 --classify      (after Task 1 with --refs 100)
```
Max pooling runs on the PC; all convolutions run on the FPGA.

## DDR2 (17 Dec): weights live in the board's DDR2

    PC --Ethernet (buffer id 3)--> 1024-word FIFO --> DDR2 (Lab 7 ddr_if + ram2ddr + MIG "ddr")
    per call: PC sends ifmap + bias;  UART 'D' 1 src n  copies DDR2[src..] -> weight buffer

- New RTL: `rtl/ddr_mover.v` (FIFO writer + copy engine). `cmd_unit` has the `D dst src24 n16`
  command, and the status is now 25 bytes (adds: DDR2 calibrated, timeout, copy busy, FIFO fill,
  FIFO overflows). LEDs: 10 = DDR2 calibrated, 9 = DDR2 timeout, 8 = copy busy.
- Top level: the MMCM makes 200 MHz for the MIG (CLKOUT2), Lab 7's `ddr_if.v` and
  `ram2ddr_fixed.vhd` are used unchanged, and `accel_link.xdc` has Lab 7's clock-crossing false paths.
- Vivado: open your accel_link project, Tcl console:
  `source {C:/Users/alsaad/Documents/GitHub/ELCT918/project/level_b/scripts/add_ddr2.tcl}`,
  then Generate Bitstream. It adds the Lab 7 MIG IP (`ddr.xci`) and the two Lab 7 files.
- Simulation: `run_link.bat stride4 ddr` runs the link with the weights going through DDR2, using the
  REAL Lab 7 `ddr_if.v` and a model of ram2ddr/MIG on its own 150 MHz clock (`ram2ddr_model.v`).
- Board: `python board_run.py --com COM4 --images 5 --ddr`. It writes all conv1-conv5 weights
  (2.47 M words, 4.9 MB) into DDR2 once (about 2 s), then every call copies its weights from DDR2.
  The first call of every layer reads the weight buffer back and compares it with the file.

## Limits and next step
- Every ifmap tile still crosses Ethernet; only the weights come from DDR2.
- Results come back over UART (about 90 kB/s at 921,600 baud).
- DDR2 is used one 16-bit word at a time (Lab 7 style, about 0.4 us per word): copying a
  4096-word weight block takes about 1.6 ms. Bursts (8 words per MIG command) would be the next speed-up.
- The engine runs at 50 MHz here (the RMII clock). Day 3 timings assumed 100 MHz.
