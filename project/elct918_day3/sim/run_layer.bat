@echo off
REM ELCT918 Day 3 -- run one conv layer bit-exact in Vivado xsim.
REM Open the Vivado 2020.1 command prompt, then:
REM     run_layer.bat conv3 ILSVRC2012_val_00000001
REM     run_layer.bat synthetic stride4          (small test, seconds)
REM Needs Python on PATH (Anaconda); if not, run the prep line in Anaconda Prompt first.
cd /d "%~dp0"
set LAB5=..\..\..\Lab5 assignment\rtl
if "%1"=="synthetic" (
    python ..\python\prep_layer_tb.py --synthetic %2 --out . || goto :err
) else (
    python ..\python\prep_layer_tb.py --layer %1 --image %2 --out . || goto :err
)
if not exist xsim.dir\layer_sim (
    call xvlog "%LAB5%\eyeriss_rs_pe.v" ..\rtl\conv_layer_engine.v ..\rtl\maxpool_engine.v ..\tb\tb_conv_layer.v || goto :err
    call xelab -O3 tb_conv_layer -s layer_sim || goto :err
)
call xsim layer_sim -R || goto :err
goto :eof
:err
echo FAILED
exit /b 1
