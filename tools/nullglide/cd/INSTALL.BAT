@echo off
if not exist Q2\QUAKE2.EXE goto wrong
echo Copying the Quake II demo to C:\Q2NULL (50 MB) ...
xcopy Q2 C:\Q2NULL /E /I /Y
if errorlevel 1 goto failed
attrib -r C:\Q2NULL\*.* /s
echo.
echo Done. Now open C:\Q2NULL and run Q2BENCH
goto end
:wrong
echo Open the CD in My Computer and double-click INSTALL there.
goto end
:failed
echo The copy FAILED: is there 60 MB free on C: ?
:end
pause
