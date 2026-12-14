@echo off
rem arm the blue-screen test (takes effect after a restart), then restart
mode com1: baud=115200 parity=n data=8 stop=1 > nul
regedit /s %~d0\BSOD.REG
echo ===BSOD ARMED=== > com1
C:\ARTY\ARTYINST.EXE /restart
