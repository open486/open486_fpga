@echo off
rem Phase 2 tests (spec 4.3 T2 + T3): every mode set, the fixed picture (the host takes a screendump at each PATTERN
rem line on COM1 and runs checkpat.py), GDITEST run in each mode (16 bpp 30 s, 8 bpp 10 s: decision 3).
mode com1: baud=115200 parity=n data=8 stop=1 > nul
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
set G=C:\ARTY\GDITEST.EXE
set O=C:\ARTY\p1.txt
echo ===P1 START=== > com1
%G% modes > %O%
call :one 1024 768 16 30
call :one 800 600 16 30
call :one 640 480 16 30
call :one 640 480 8 10
call :one 800 600 8 10
call :one 1024 768 8 10
call :one 1024 768 16 5
echo ===BEGIN p1.txt=== > com1
copy /b %O% com1 > nul
echo ===END p1.txt=== > com1
echo ===P1 DONE=== > com1
goto :eof
:one
%G% setmode %1 %2 %3 >> %O%
%G% defpal > com1
echo PATTERN %1 %2 %3 > com1
%G% pattern 8 >> %O%
%G% run %1%2 %4 >> %O%
%G% cursor >> %O%
goto :eof
