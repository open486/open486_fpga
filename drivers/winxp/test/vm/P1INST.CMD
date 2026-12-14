@echo off
rem Install the driver with ARTYINST from this CD; results to COM1. Then restart (test machines: QEMU).
mode com1: baud=115200 parity=n data=8 stop=1 > nul
regedit /s %~d0\QUIET.REG
if not exist C:\ARTY mkdir C:\ARTY
copy /y %~d0\DRV\*.* C:\ARTY > nul
echo ===INST START=== > com1
C:\ARTY\ARTYINST.EXE > C:\ARTY\inst.txt
echo artyinst exit %errorlevel% >> C:\ARTY\inst.txt
echo ===BEGIN inst.txt=== > com1
copy /b C:\ARTY\inst.txt com1 > nul
echo ===END inst.txt=== > com1
echo ===INST DONE=== > com1
C:\ARTY\ARTYINST.EXE /restart
