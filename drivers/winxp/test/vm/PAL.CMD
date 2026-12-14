@echo off
rem 8 bpp palette diagnostics: PAL W H -> COM1
mode com1: baud=115200 parity=n data=8 stop=1 > nul
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
C:\ARTY\GDITEST.EXE setmode %1 %2 8 > C:\ARTY\pal.txt
C:\ARTY\GDITEST.EXE palette >> C:\ARTY\pal.txt
echo ===BEGIN pal.txt=== > com1
copy /b C:\ARTY\pal.txt com1 > nul
echo ===END pal.txt=== > com1
