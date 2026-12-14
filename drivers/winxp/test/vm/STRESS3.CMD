@echo off
rem GDITEST stress (spec 4.3 T2.5): seeds 11, 12, 13, %1 seconds each, current mode; results to COM1
mode com1: baud=115200 parity=n data=8 stop=1 > nul
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
echo ===STRESS START=== > com1
C:\ARTY\GDITEST.EXE run 11 %1 > C:\ARTY\stress.txt
C:\ARTY\GDITEST.EXE run 12 %1 >> C:\ARTY\stress.txt
C:\ARTY\GDITEST.EXE run 13 %1 >> C:\ARTY\stress.txt
echo ===BEGIN stress.txt=== > com1
copy /b C:\ARTY\stress.txt com1 > nul
echo ===END stress.txt=== > com1
echo ===STRESS DONE=== > com1
