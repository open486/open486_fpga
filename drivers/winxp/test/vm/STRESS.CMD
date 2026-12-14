@echo off
rem GDITEST stress (spec 4.3 T2.5): STRESS SEED SECONDS; results to COM1
mode com1: baud=115200 parity=n data=8 stop=1 > nul
echo ===STRESS START %1 %2=== > com1
C:\ARTY\GDITEST.EXE run %1 %2 > C:\ARTY\stress.txt
echo ===BEGIN stress.txt=== > com1
copy /b C:\ARTY\stress.txt com1 > nul
echo ===END stress.txt=== > com1
echo ===STRESS DONE=== > com1
