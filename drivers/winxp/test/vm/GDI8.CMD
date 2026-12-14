@echo off
rem GDITEST at 8 bpp only (reference runs on other display drivers): results to COM1
mode com1: baud=115200 parity=n data=8 stop=1 > nul
if not exist C:\ARTY mkdir C:\ARTY
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
set G=C:\ARTY\GDITEST.EXE
set O=C:\ARTY\g8.txt
%G% setmode 640 480 8 > %O%
%G% run 640480 10 >> %O%
%G% setmode 1024 768 8 >> %O%
%G% run 1024768 10 >> %O%
%G% setmode 1024 768 16 >> %O%
%G% run 1024768 10 >> %O%
echo ===BEGIN g8.txt=== > com1
copy /b %O% com1 > nul
echo ===END g8.txt=== > com1
