@echo off
if not exist QUAKE2.EXE goto wrong
if exist RESULT.TXT del RESULT.TXT
if exist NULLGLID.TXT del NULLGLID.TXT
for %%f in (QCONSOLE SOFT NULL1 NULL0) do if exist BASEQ2\%%f.LOG del BASEQ2\%%f.LOG
echo Three runs of the same demo, which plays over and over.
echo Leave each run with Alt-F4 when the time below is up.
echo.
echo 1 of 3: the normal software picture, in a window: let it play twice
start /w quake2 +set vid_ref soft +set sw_mode 0 +set vid_fullscreen 0 +set s_initsound 0 +set timedemo 1 +set logfile 2
if exist BASEQ2\QCONSOLE.LOG ren BASEQ2\QCONSOLE.LOG SOFT.LOG
echo 2 of 3: Voodoo without a card, realistic (NO picture): wait 5 minutes
set NULLGLIDE=1
start /w quake2 +set vid_ref gl +set gl_driver 3dfxgl +set vid_fullscreen 0 +set s_initsound 0 +set timedemo 1 +set logfile 2
if exist BASEQ2\QCONSOLE.LOG ren BASEQ2\QCONSOLE.LOG NULL1.LOG
echo 3 of 3: Voodoo without a card, counting only (NO picture): wait 5 minutes
set NULLGLIDE=0
start /w quake2 +set vid_ref gl +set gl_driver 3dfxgl +set vid_fullscreen 0 +set s_initsound 0 +set timedemo 1 +set logfile 2
if exist BASEQ2\QCONSOLE.LOG ren BASEQ2\QCONSOLE.LOG NULL0.LOG
set NULLGLIDE=
echo Software 320x240: > RESULT.TXT
if exist BASEQ2\SOFT.LOG find "fps" BASEQ2\SOFT.LOG >> RESULT.TXT
echo Null Voodoo, realistic: >> RESULT.TXT
if exist BASEQ2\NULL1.LOG find "fps" BASEQ2\NULL1.LOG >> RESULT.TXT
echo Null Voodoo, counting only: >> RESULT.TXT
if exist BASEQ2\NULL0.LOG find "fps" BASEQ2\NULL0.LOG >> RESULT.TXT
if exist NULLGLID.TXT type NULLGLID.TXT >> RESULT.TXT
start notepad RESULT.TXT
goto end
:wrong
echo Run this from C:\Q2NULL (INSTALL on the CD makes it).
pause
:end
