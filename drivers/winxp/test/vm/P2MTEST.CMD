@echo off
rem Phase 2 fails-before runs (spec 4.4): a short GDITEST run and the cursor test at 1024x768x16 and 800x600x8.
mode com1: baud=115200 parity=n data=8 stop=1 > nul
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
set G=C:\ARTY\GDITEST.EXE
set O=C:\ARTY\p1.txt
echo ===P1 START=== > com1
%G% setmode 1024 768 16 > %O%
%G% run 1024768 20 >> %O%
%G% cursor >> %O%
%G% setmode 800 600 8 >> %O%
%G% run 800600 10 >> %O%
%G% cursor >> %O%
%G% setmode 1024 768 16 >> %O%
echo ===BEGIN p1.txt=== > com1
copy /b %O% com1 > nul
echo ===END p1.txt=== > com1
echo ===P1 DONE=== > com1
