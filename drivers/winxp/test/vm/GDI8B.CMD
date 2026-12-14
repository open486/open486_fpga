@echo off
rem GDITEST at 8 bpp, one operation per check (which operations differ): results to COM1
mode com1: baud=115200 parity=n data=8 stop=1 > nul
if not exist C:\ARTY mkdir C:\ARTY
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
set G=C:\ARTY\GDITEST.EXE
set O=C:\ARTY\g8b.txt
%G% setmode 640 480 8 > %O%
%G% run 1 10 1 >> %O%
%G% run 2 10 1 >> %O%
%G% run 3 10 1 >> %O%
%G% run 4 10 1 >> %O%
%G% setmode 1024 768 16 >> %O%
echo ===BEGIN g8b.txt=== > com1
copy /b %O% com1 > nul
echo ===END g8b.txt=== > com1
