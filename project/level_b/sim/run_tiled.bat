@echo off
REM ELCT918 -- one REAL AlexNet layer, tiled into calls, on accel_link_core (xsim).
REM     run_tiled.bat conv3 ILSVRC2012_val_00000001 2     (first 2 filter chunks, ~5 min)
REM     run_tiled.bat conv3 ILSVRC2012_val_00000001 0     (whole layer, long)
REM Look for "TILED LAYER PASS" at the end.
cd /d "%~dp0"
set LAB5=..\..\..\Lab5 assignment\rtl
set DAY3=..\..\elct918_day3
if "%3"=="" (set MG=2) else (set MG=%3)
python %DAY3%\python\prep_layer_tb.py --layer %1 --image %2 --out ref_%1 || goto :err
python ..\python\make_tiled_tb.py --ref ref_%1 --layer %1 --mgroups %MG% --out . || goto :err
call xvlog -i . ..\rtl\lab6\RMII.v ..\rtl\lab6\crc32_eth.v ..\rtl\lab6\udp_rx.v ^
    ..\rtl\uart_rx.v ..\rtl\uart_tx.v ..\rtl\eth_loader.v ..\rtl\cmd_unit.v ..\rtl\rep_ram.v ..\rtl\ddr_mover.v ^
    ..\rtl\accel_link_core.v %DAY3%\rtl\conv_layer_engine.v "%LAB5%\eyeriss_rs_pe.v" ^
    ..\tb\tb_tiled.v || goto :err
call xelab -O3 tb_tiled -s tiled_sim || goto :err
call xsim tiled_sim -R || goto :err
goto :eof
:err
echo FAILED
exit /b 1
