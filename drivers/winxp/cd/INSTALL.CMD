@echo off
rem open486 drivers for Windows 2000 / XP: the Arty 7 SVGA display driver, the NE2000 network card and the
rem Sound Blaster 16. Copies the drivers to C:\ARTY, installs all three (ARTYINST), then offers a restart.
rem   INSTALL            all three
rem   INSTALL /display   only some: any of /display /net /sound
echo.
echo  open486 drivers for Windows 2000 / XP
echo  -------------------------------------
echo  Installs: display driver (Arty 7 SVGA w HW Acceleration), NE2000 network card, Sound Blaster 16.
echo.
echo  Windows asks about each driver that it "has not passed Windows Logo testing":
echo  choose Continue Anyway every time (up to three times). If it asks for files
echo  (ne2000.sys, ctlsb16.sys, ...), point it at the Windows CD's I386 folder.
echo.
pause
if not exist C:\ARTY mkdir C:\ARTY
copy /y "%~dp0DRV\*.*" C:\ARTY > nul
C:\ARTY\ARTYINST.EXE %* > C:\ARTY\inst.txt
set RC=%errorlevel%
echo artyinst exit %RC% >> C:\ARTY\inst.txt
type C:\ARTY\inst.txt
echo.
if "%RC%"=="1" goto failed
echo  Done. Windows must restart once to start the display driver.
set R=
set /p R= Restart now? [Y/N] 
if /i "%R%"=="Y" C:\ARTY\ARTYINST.EXE /restart
exit
:failed
echo  Something failed (see above; the log is C:\ARTY\inst.txt). The other drivers are installed.
echo  If the display driver misbehaves after a restart: press F8 at start-up, choose "Enable VGA Mode".
pause
exit
