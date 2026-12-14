@echo off
rem Board test of the display driver: every mode, the test picture, GDITEST (drawing compared pixel by pixel), the cursor.
rem About 3 minutes; the screen flickers through the modes. Results: C:\ARTY\p1.txt (opened in Notepad at the end).
copy /y %~d0\DRV\GDITEST.EXE C:\ARTY > nul
set G=C:\ARTY\GDITEST.EXE
set O=C:\ARTY\p1.txt
%G% modes > %O%
call :one 1024 768 16 30
call :one 800 600 16 30
call :one 640 480 16 30
call :one 640 480 8 10
call :one 800 600 8 10
call :one 1024 768 8 10
call :one 1024 768 16 5
notepad %O%
goto :eof
:one
%G% setmode %1 %2 %3 >> %O%
%G% pattern 8 >> %O%
%G% run %1%2 %4 >> %O%
%G% cursor >> %O%
goto :eof
