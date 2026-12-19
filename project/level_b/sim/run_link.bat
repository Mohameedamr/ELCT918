@echo off
REM ELCT918 Level B -- the whole PC <-> FPGA link in Vivado xsim, self-checking.
REM Open a cmd window, call Vivado's settings64.bat, then:
REM     run_link.bat stride4        (also: stride1, k5p24)
REM     run_link.bat stride4 ddr    weights go PC -> Ethernet -> DDR2 -> 'D' copy -> weight buffer,
REM                                 through the REAL Lab 7 ddr_if.v and a model of ram2ddr/MIG
REM Takes about a minute. Look for "LINK PASS" at the end.
cd /d "%~dp0"
set LAB5=..\..\..\Lab5 assignment\rtl
set DAY3=..\..\elct918_day3
set LAB7=..\..\..\Lab7 assignment\rtl
set DDRARG=
set DDRDEF=
if "%2"=="ddr" (set DDRARG=--ddr& set DDRDEF=-d REAL_DDR_IF)
if "%1"=="" (set LAYER=stride4) else (set LAYER=%1)
python %DAY3%\python\prep_layer_tb.py --synthetic %LAYER% --out ref || goto :err
python ..\python\make_link_tb.py --ref ref --out . %DDRARG% || goto :err
REM link_expected.vh is compiled in, so compile every time
call xvlog %DDRDEF% -i . ..\rtl\lab6\RMII.v ..\rtl\lab6\crc32_eth.v ..\rtl\lab6\udp_rx.v ^
    ..\rtl\uart_rx.v ..\rtl\uart_tx.v ..\rtl\eth_loader.v ..\rtl\cmd_unit.v ..\rtl\rep_ram.v ^
    ..\rtl\ddr_mover.v ..\rtl\ddr_model.v ..\rtl\ram2ddr_model.v "%LAB7%\ddr_if.v" ^
    ..\rtl\accel_link_core.v %DAY3%\rtl\conv_layer_engine.v "%LAB5%\eyeriss_rs_pe.v" ^
    ..\tb\tb_accel_link.v || goto :err
call xelab -O3 tb_accel_link -s link_sim || goto :err
call xsim link_sim -R || goto :err
goto :eof
:err
echo FAILED
exit /b 1
