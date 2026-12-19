@echo off
REM Runs the UNCHANGED Lab 5 PE and testbench on the project's job shapes.
REM Open "Vivado 2020.1 Tcl Shell" or a Vivado command prompt, then run this file.
cd /d "%~dp0"
set LAB5=..\..\..\Lab5 assignment
call xvlog "%LAB5%\rtl\eyeriss_rs_pe.v" "%LAB5%\tb\tb_eyeriss_rs_pe.v" || goto :err
call xelab tb_eyeriss_rs_pe -s p24_sim || goto :err
call xsim p24_sim -R || goto :err
goto :eof
:err
echo BUILD FAILED
exit /b 1
