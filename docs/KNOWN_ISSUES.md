# Known issues

## Data-segment limits are not checked: Windows 95 hangs with MDM running (OPEN, 23 Dec 2026)

**Fault (ours):** core 3 does not check the segment limit or type on ordinary data accesses (CORE3_BUILD.md, "Deviations
and known gaps"). A 486 checks every one and raises #GP(0) / #SS(0).

**Seen:** the CrystalMark CPU / disk test and the clock stop, the mouse still moves; "Mdm" (Visual Studio's Machine Debug
Manager) is "Not responding", once with an `<unknown>` program. Three hangs captured on ck_FXA over JTAG, all in one loop in KERNEL32
(4.00.950 B, md5 42f7f51c...): `BFF91765 mov eax, es:[0]` / `BFF9176B jmp BFF91765`, EAX = 00C90F9E (the real-mode
vector 0). The code (process list, a 16-bit process whose record is not valid) reads address 0 to raise a fault that its
caller's handler takes. ES = 013F: base 0, limit FFFFh, access F7h, B = 1 - an expand-down data segment, valid from 10000h
up - so on a 486 the read always faults, whatever the page tables say. Here only paging protects address 0, and
Windows has page 0 mapped for ring 3 at times: the read succeeds and the loop never ends.

**QEMU is no reference for this:** it skips the same check (CPU_DIFFERENCES.md) and hangs at the same address, so its hang
says nothing about whether Windows or the CPU is at fault (a program that lists the processes without a pause while DOS
programs start hung 3 of 3 emulated PCs).

**Fix (to do):** limit (expand-up and expand-down, B, G) and type checks on data accesses in core 3, with self-checking
directed tests against the 486 manual's rules (not QEMU lockstep).

**Temporary workaround (hides the fault, not a fix):** one byte of KERNEL32.DLL (that version only: 414,208 bytes, md5
42f7f51ca7c125f8308f61834de94e24), file offset 20B6Ah: 00 -> C0. The loop then reads C0000000h, which paging never opens to
ring 3. Patched md5 8dae4330f5e182a200a6b78e8e897889; the same test ran 7 minutes on 2 emulated PCs without a hang. On the
test PC's card since 23 Dec 2026, the original beside it as `C:\WINDOWS\SYSTEM\KERNEL32.ORG`; not yet run on the board.
To undo, in MS-DOS mode (not a DOS window): `copy C:\WINDOWS\SYSTEM\KERNEL32.ORG C:\WINDOWS\SYSTEM\KERNEL32.DLL`. **Put the original back
before testing the fix**, or the test proves nothing. Other programs that rely on a limit fault are not helped.
Do not distribute the patched file (it is Microsoft's).

## Whole-line reads: blue screens and misread files at start-up (OPEN, switched off 23 Dec 2026)

Builds where the CPU takes a cache line whole from the bridge (`avm_line_v`: ck_LINEA, ck_NOPFR, ck_FXL) failed in 4 of ~13
restarts on the board (blue screens, a black screen, "HIMEM.SYS missing or corrupted"); builds without it in 0 of ~33.
The three fixes of 23 Dec (below) did not cure it (ck_FXL has them), simulation shows nothing, cause unknown. pc_soc.v
ties `avm_line_v` to 0. An SD misread is not fully excluded.

## Three fixes of 23 Dec 2026 (FIXED, on the board in ck_FXA)

- **x87 snapshot (c3_fpu.v):** the snapshot to the CPU was sent only when it differed from the last; its instruction count has
  6 bits, so after exactly 64 instructions with the same status word none was sent and FNSTSW AX / FWAIT waited for good.
  The board froze in a screen saver (ck_NOLNA). Now sent whenever something was started. Test: `directed/c3x_x87_snap64.S`.
- **Stale code through an alias (c3_mem.v, c3_commit.v):** a store to code already fetched was recognised by its linear address
  only; a store through another linear address of the same page left old bytes in the pipeline. Now by the physical address.
- **DDR3 bridge restart (ddr3_bridge.v):** the restart fix described at the change in the file.

## DirectDraw: what stays DirectDraw's own (CPU) work (open, by design, 14 Dec 2026)

The HAL (ARTYSVGA + ARTYDD32.DLL, docs/DIRECTDRAW.md) does fills and copies between video-memory surfaces, and
copies from system memory to video memory, on the blitter; page flips, vertical blank and the scan line in
hardware. The CPU (DirectDraw's own emulation, HEL, or the HAL itself) still does, correctly but slower:
- **Small copies from system memory to video memory** (under 4 KB): the HAL does them with the CPU (the page-table
  call costs more). Larger ones run on the blitter (paged source), but synchronously: Blt returns when the copy is
  done, because DirectDraw lets the game write a system-memory surface without asking the driver.
- **Colour-keyed (transparent) copies, stretching, mirroring, ROPs other than SRCCOPY**: no hardware for them
  (the colour-key copy, H4, was left out with D6).
- **Surfaces in other pixel formats** than the display's (system memory only).
- **QEMU**: no blitter (with the `DD_FAKEBLT` driver option the HAL does its blits with the CPU, for testing), and
  QEMU's 3DAh retrace bit toggles on every read, so DDTEST skips its timing checks there.
GetDriverInfo answers no GUID (DirectDraw counts the heap's free memory itself; we manage no memory outside it).

## x87: three differences from a modern host x87, shared by every core's FPU (open, 9 Dec 2026)

Found by `tools/fpu_programs.py --p2` (FPU3N phase 2: the bit-exact model's rare-case vectors as one-instruction
programs, checked against the host x87 by tb_fpu). Core 2's fpu.v / fpu_arith, fpu3.v and FPU3N all give the same
result; whether a real 486 matches the host here is not known. The `--p2` programs leave these cases out.
- **PC = 01 (reserved precision control).** The host rounds to 64 bits (as extended); fpu_arith and FPU3N round to
  53 bits (as PC = 10). 230 of 12,000 unfiltered programs differ in the stored value, and once in the tininess flag
  (UE) of a value at the smallest normal.
- **FCOM / FUCOM with an unmasked denormal operand (DE).** The host still sets C3-C0 (and raises DE); our FPUs leave
  C3-C0 unchanged (the instruction is not done). 27 programs.
- **FSCALE of an exact denormal with UE unmasked.** The host raises only DE (an exact denormal result, scale 0);
  our FPUs raise UE (the result is tiny). 1 program.

## Doom (DOS/4GW) from an MS-DOS Prompt hangs at start-up - FIXED: single-step traps (5 Dec 2026)

Doom started from a Windows MS-DOS Prompt stopped after `I_StartupDPMI` (E3b) or `I_StartupSound` (C3t1, C4i):
the heartbeat showed one ring-3 address, no memory traffic and no interrupts for seconds. A DEBUG_SNAP dump (BTN1)
showed Doom's delay loop (`cmp eax, [ticks]` / `je` back) with EFLAGS 146h: TF set, IF clear. Windows' VMM returns
to a DPMI program that way to get control back after one instruction (#DB), then restores IF; core 2 had no
single-step trap at all (the "done" in CPU_DIFFERENCES.md was core 1's), so the program ran on with interrupts off
and its timer never ticked. Fix: #DB after each instruction that starts with TF set (cpu_core2.v, ss_pend; one
instruction at a time while TF is set; DR6.BS; the MOV SS shadow; REP per element). Test:
`tools/lockstep/directed/c26_tf.S` (QEMU, 20 traps; REP strings left out - QEMU takes an extra trap at a REP's end).
Board: E5, Doom loads from the MS-DOS Prompt.

## Store forward from W past a younger store in X (FIXED 5 Dec 2026)

`a_fwd` (a load in A takes the data of W's store to the same address and size) did not look at X: with a younger
store to the same bytes in X - `mov [esp-4], 0` / `push gs` / `pop esi` - the load took the older value. Rare
without the stack engine (a load normally waits for the base register the X store's instruction writes); with it
(C6_STKENG, since removed) the lockstep task / sys / ring3 groups diverged at once, and it is the likely cause of November's
"Invalid VxD dynamic link call to device number 3, service B" (VMM's INT 20h handler reads and rewrites stack
slots). Fix: no forward from W while X holds a store.

## CrystalMark test start drops the desktop to the VGA splash picture (FIXED 22 Nov 2026: on the board the mini-VDD was not registered, see the entry at the end)

Board, Win95 OSR2, 640x480x16, ARTYSVGA.DRV + ARTYVDD.VXD: when a CrystalMark Retro test starts (the CPU test,
or the disk test at "Sequential Read"), the screen shows the boot logo still in VGA memory while Windows keeps
running. A full-screen DOS round trip (Alt+Enter, `exit`) brought the desktop back.
**Trigger (QEMU, every mini-VDD call and every trapped ASVGA access logged):** each test step starts a Win32
console helper, so Windows creates a hidden DOS VM for it, and the VDD does an INT 10h mode set in that new VM
(ENABLE_TRAPS, then PRE_INT_10_MODE_SET twice). The VGA BIOS's mode set writes ASVGA ENABLE = 0:
`IO vm owner type port data CA5200E8 C15200E8 0000000C 000001CE 00000004` / `... 000001CF 00000000`
(VM CA5200E8 is not the screen owner, the system VM C15200E8 is). No PRE_HIRES_TO_VGA, so no INT 2Fh
4001h/4002h. ARTYVDD's trap drops that write, so QEMU (SeaVGABIOS or our own system + VGA BIOS, `-L` with
qi/rom) never loses the desktop. On the board ASVGA went off with the VGA registers untouched (the logo,
not text mode) - the picture you get when only that ASVGA write reaches the hardware. Letting the DOS VM's
ASVGA writes through in QEMU (`--defsym LEAKTEST=1`) reproduces the board exactly. Why it gets through on the
board is not known (the I/O permission bitmap check for 1CEh/1CFh on the board's CPU is the first suspect;
not changed here).
**Fix (drivers/win95, ARTYSVGA_FIX.DRV / ARTYVDD_FIX.VXD):** ARTYVDD gets a protected-mode API (found by
ARTYSVGA.DRV with INT 2Fh 1684h by name); the driver calls it with AX=0 before every mode set and in Disable,
AX=1 after every mode set (and on 4002h when ASVGA is already on). ARTYVDD then keeps the driver's ASVGA
registers and runs a 100 ms global time-out + event: while the driver's mode is on, the system VM owns the
screen and nothing was handed away (PRE_HIRES_TO_VGA, cleared by the driver's next AX=1), ASVGA found off is
put back (same registers, no memory clear). Older driver or VxD alone: the other side does nothing new.
Tested in QEMU (board ROMs): with LEAKTEST, CPU test and disk test - log `ASVGA found off behind the driver's
back, mode put back`, desktop back within 100-200 ms each time; normal build: CrystalMark CPU test, MS-DOS
Prompt window, Alt+Enter + VGATEST (mode 13h) + `exit`, VGATEST from a window (goes full screen) and back,
Display Properties 800x600 and revert, Start > Restart, Restart in MS-DOS mode (+ `exit` back to Windows),
Shut Down ("safe to turn off"); NOLOG build: boot, CPU test, Restart. Still to check on the board: the CPU
and disk tests (expect a flicker of at most ~0.1 s per test step instead of the logo), and the items above.

## Windows freezes with the timer stopped - both cores - FIXED: PIC acknowledge race (20 Nov 2026)

**Cause (PIC_DBG heartbeat, C2t):** master ISR = 01 (IRQ 0 in service), IRR = 01, the PIT still ticking,
last EOI 63h, last vector 53h (IRQ 3 = NE2000). ao486's pic.v recomputed interrupt_vector every cycle while
interrupt_do was up; the CPU reads it when it takes the interrupt and acknowledges a cycle later, and the
acknowledge marked in service (and cleared the request of) the IRQ of the vector *then*. An IRQ 0 arriving
in that cycle while IRQ 3 was taken: IRQ 3's handler ran and sent its EOI, IRQ 0 stayed in service for good.
Likelier with CrystalMark's 1 kHz timer and network traffic - also why CrystalMark's CPU / random-write
tests never finished (they time themselves). Fix (pic.v): the vector (and master/slave choice) is held from
interrupt_do until the acknowledge (only the spurious IRQ 7 case still changes it). Test: sim/pic_race
(old pic.v: vector 53, ISR 01, the timer never again; fixed: PASS). Board (C2u_picfix): the full CrystalMark
run completes. (ao486's pic.v was removed 1 Dec 2026; our `pic8259.v` acknowledges the vector the CPU read the
cycle before - sim/pic_race covers it, docs/AO486_REMOVAL.md.) The original notes:


Windows 95 sometimes freezes: the mouse pointer still moves, but nothing else reacts (windows,
Start button) and the taskbar clock stops. Ctrl+Alt+Del once does nothing, twice gives VMM's "system
is busy ... waiting for the Close Program dialog box" screen; no recovery.
- **Core 1** (H_fpu_mem1_HmA, afternoon): IE Save As > New Folder, Enter.
- **Core 2** (C2r_nmfix, evening): several windows opened, then a few closed almost back to back.
Same picture on both: heartbeats show the CPU in a small loop at linear 802DB1C5-802DB1E4 (16-bit
Windows code) plus V86 code near 0004B3AA, and only 1-10 interrupts per second (a healthy desktop
takes about 74, mostly IRQ 0); no ring-0 fault (core 2's fault recorder stayed empty); no `!13` BIOS
disk errors. The mouse moves because VMM draws the pointer from IRQ 12 itself. **So the timer
interrupt stops reaching Windows** and its 16-bit side waits for ticks that never come. Two unrelated
cores doing the same points at what they share: the system BIOS, the PIC / PIT, or Windows.
Note: ao486's pic.v keeps an edge-triggered IRR bit only while the input stays high (`irr & input`),
like a real 8259 - a tick not acknowledged in time is lost, but that alone would not stop them for good.
Next: PIC_DBG build (C2s) - heartbeat shows master IMR/ISR/IRR, slave ISR, a running count of PIT
IRQ 0 edges and the last bytes written to 43h and 20h; reproduce and read them while frozen
(IRQ 0 masked? stuck in service = a lost EOI? PIT stopped or reprogrammed?).

## Core 2: an x87 load / store on a not-present page froze the machine - FIXED (19 Nov 2026)

Board (C2r): CrystalMark's FPU test froze everything, mouse pointer included. Heartbeats: the same
IP every second (0137:00403D69, `FSTP dword [edi+esi*4-4]` after `FMUL`), no memory traffic, no
interrupts, the transfer count standing still. Windows maps freshly allocated pages on first touch;
core 2's x87 path (W runs the memory pieces itself) had no fault handling at all - a read piece's
#PF was explicitly ignored, a write piece's never reached w_spf - so W waited for the piece
forever, and interrupts (taken only with the pipeline empty) were shut out. Fix: a faulting piece
pulses fpu_abort (the FPU restores its state at the start, a store's pop included), clears the
memory unit's sticky fault flag and raises #PF / #AC at the instruction; it runs again after the
handler (as core 1 does). Test: tools/lockstep/directed/c2_x87_pf.S (paging, FSTP m32 in a fill loop,
FLD m64, FSTP m80 across into a not-present page; the handler maps the page) - the committed core 2
stops at the first fault, the fixed one matches QEMU (4 faults).

## Core 2: #NM pushed the previous exception's error code - FIXED (19 Nov 2026)

Board (C2o): Windows reached the login screen, then "fatal exception 0D at 0028:C0001444 in VXD VMM"
(repeatedly), once past it Explorer "invalid page fault at 0137:00000204". Core 2's fault recorder
(C2q, DEBUG_SNAP) froze the #GP: VMM's exit path (pop gs/fs/es/ds, POPAD, ADD ESP,4, IRETD at +444)
popped EIP = 00000004 - the real ring-3 frame (0137:780341D2) one dword higher. Windows switches the
FPU lazily (CR0.TS -> #NM on the first x87 instruction of a task); core 2 raised #NM / #MF without
clearing ev_haserr / ev_err / ev_soft, so after a #PF (error 0004) or #GP the #NM pushed that stale
error code and VMM IRETed to it. Fix: #NM / #MF clear them (code faults and IRQs also clear ev_df).
Test: tools/lockstep/directed/c2_nm_after_gp.S (#GP from ring 3, then FLD1 with TS set) - unfixed core 2
pushes 0202 (ESP 4 low), fixed matches QEMU. C2r: Windows boots to the desktop and runs.

## TopBench "Add this system" hangs at CPU speed detection (open, 20 Nov 2026)

TopBench 4.0c (`Programs\TopBench` on the card), Database Operations -> Add this system: hangs while detecting
the CPU speed on the board (core 2, C2xa). The benchmark itself runs (score 123). Not yet known when it started.

- Not the BIOS: the same card image (`build/win95/osr25/sd_20261120.img`) in QEMU with our system and VGA BIOSes
  finishes detection and opens the "Editing System" form (QEMU's 486 reports "i486DX4").
- Not the obvious timer gaps: port 61h bit 4 (refresh) toggles every ~15 us, bit 5 follows PIT channel 2, and
  the 8254 read-back command is implemented.
- So most likely a CPU difference in the core. TOPBENCH.EXE is packed and ships without source.
- Next step: hang it on the board, record the UART with `tools/board_run.py --no-load` (DEBUG_SNAP snapshots
  every ~2.7 s give the looping CS:EIP), find that code in the unpacked program and compare the instruction(s)
  against a 486. Note any finding in docs/CPU_DIFFERENCES.md.

## CrystalMark disk test leaves Windows' 16-bit side stuck (obsolete: core 1 was removed 1 Dec 2026)

Core 1's bug (below); core 2 is the only core now. On core 2 the full CrystalMark run completes (C2u_picfix, see
the PIC entry above). The to-do at the end of the first paragraph (ESDI_506.PDR instead of compatibility mode)
stands on its own.

On core 1 (H_fpu_mem1_HmA) with our VGA BIOS: CrystalMark's disk test gets through sequential
writes but stops at random writes (no hang, no progress; CrystalMark can be closed). Afterwards
3D screensavers run but draw nothing, and Exit to MS-DOS plays the exit sound and then sits on the
background screen. Without CrystalMark everything works. Fits the system VM stuck inside a disk
call while holding the Win16 lock (GDI's 16-bit side and the exit to DOS both need it).
Windows reports **"some drives are using MS-DOS compatibility mode"**: all disk I/O goes through the
system BIOS's INT 13h in the system VM (V86), so the disk test hammers that path - V86, the BIOS's IDE
code, IRQ 14. **Control (same day): G3L - ao486 core, same flash BIOS and our VGA BIOS - passes every
disk test and the CPU test, and Exit to MS-DOS works. So it is core 1's bug** (somewhere on the V86 /
BIOS INT 13h / IRQ 14 path). Not fixed in core 1 (being replaced); **core 2's acceptance (C5) includes
the full CrystalMark run, a 3D screensaver and Exit to MS-DOS afterwards.** Separate to-do: make Windows
load its 32-bit IDE driver (ESDI_506.PDR) instead of compatibility mode.

**Seen again 19 Nov 2026 (core 1, our system + VGA BIOS):** IE's Save As > New Folder, Enter -> the
dialog hung, nothing clickable, the mouse pointer still moved, Num/Caps Lock LEDs dead; Ctrl+Alt+Del
once did nothing, twice gave VMM's "system is busy ... waiting for the Close Program dialog box"
screen; no recovery. Heartbeats: about 2-3 interrupts per second (healthy desktop on core 1: about 74),
CPU in a small ring-3 loop at linear 802DB1C5-802DB1E4 plus V86 code near 0004B3AA, no `!13` BIOS
disk errors. After a reboot both New Folder ways worked (not reproducible on demand). Same picture
as above: the system VM stuck in a disk write while holding the Win16 lock.
Also 19 Nov, same session: saving AUTOEXEC.BAT from Notepad -> "EXPLORER caused a general protection
fault in module USER.EXE at 0004:00004eae" (`8E C2` = MOV ES,DX with DX=2C97, then CMP ES:[56h],'HQ'
- a message-queue handle check on a selector that is not valid); Explorer restarted, the file was
saved. Again right around a disk write; not reproduced.

## Windows 95 "Restart" hangs - FIXED by our own VGA BIOS (18 Nov 2026)

**Cause isolated (18 Nov 2026, evening):** the LGPL vgabios. Same bitstream (our core, no FPU,
DEBUG_SNAP, `H2_nofpu_snap_prestep1.bit`), only the VGA BIOS in flash changed:
- **our VGA BIOS** (bios/vga, M3): Start > Restart from a fresh boot worked, twice in a row, then
  Shut Down reached "It's now safe to turn off your computer";
- **the LGPL vgabios**: the next Restart hung exactly as before - VMM in a ring-0 wait loop
  (C000xxxx, timer IRQs arriving), the system VM never resumes (snapshot log in the job's
  rs2m_hang.raw).
Earlier the hang also went away with the Standard VGA driver and on Windows-only restarts: those
paths do not hand our SVGA state back through the VGA BIOS's mode set at shutdown. Our BIOS's
mode set disables ASVGA and the 8-bit DAC and programs every VGA register from its tables; the
exact LGPL step that never returns is not traced (not needed now). The "timer stops" freeze
(CrystalMark CPU test, Start dead - the same system-VM stall): with our BIOS on the same FPU build
(H_fpu_mem1_HmA) the CrystalMark CPU test completed (18 Nov, one pass) - likely the same cause;
to confirm with more use.

## (history) Windows 95 "Restart" hangs

**Shutdown GP fault (18 Nov 2026, IRQ_DBG build Hqa, after a CrystalMark run):** Start -> Shut Down gave
"RUNDLL32 caused a general protection fault in module USER.EXE at 0004:00004eae" - CS:IP
1817:4EAE, bytes `8E C2 | 26 81 3E 56 00 48 51 | 74 02 | 33 D2 | C9 | CA 02 00`: `mov es,dx` with
DX = 2287h (an LDT selector, index 450h), then `cmp word es:[56h],'HQ'` - USER checking a message
queue's signature, so it is walking the task queues at shutdown and one queue selector is invalid
(freed or never valid). Either a task that never finished cleanly left a stale queue (fits the
system VM stalling in a VMM callback, above) or our core rejected a valid selector. The snapshot
build's exception log (vector 13 + error code = the selector, CR2, EIP) will tell which: an error
code of 2284h with the LDT limit / descriptor read back from the trail.

**Same bug as the timer freeze (18 Nov 2026, IRQ_DBG + SW2 trace on our core):** the "timer stops"
freezes (CrystalMark CPU test, Start button dead, DOS box blank, mouse still moves) are IRQ 0 left
**masked** in the master PIC: the last timer interrupt and the last mask write (`OUT 21h, 91h`, after
VPICD's 91h/90h mask/unmask pairs) come in the same second, and nothing unmasks it again. The CPU
takes every interrupt offered (IF set 100 %, interrupt_do never asserted afterwards). From that
moment the last user-level instruction stays at 0xC13F7BE8 - VMM's callback stubs, the same place
the Restart hang stops in: the system VM enters a VMM callback and never resumes, so the timer
interrupt reflected into it never gets its EOI and VPICD keeps IRQ 0 masked. G does not do it: our
core differs somewhere on that callback path. Next: a no-FPU DEBUG_SNAP build of the current core,
reproduced with Restart from a fresh boot.

**Parked lead (18 Nov 2026, to come back to):** in a Restart hang on our core the UART log showed our
display driver's Disable cut off in the middle of a log message - "ARTY: INT 2F 4007 returned" stopped
after 13 characters, and the system VM never ran again. The driver logs one character per `OUT E9h`;
on the board each can stall the CPU while the debug UART (115200 baud, shared with the heartbeat and the
IDE `|xx|` messages) drains - dbg_stall in debug_monitor.v - while in QEMU port E9 is instant. So our
Disable is slow on the board, by an amount that depends on the UART traffic: a fit for "intermittent,
only with our driver, never in QEMU". Also seen the same day: a full Restart after a Windows-only restart
worked; from a fresh boot it hung. **Confirmed (repeated):** after a Windows-only restart a full
Restart works; from a fresh boot it hangs.
Ready to test (not tried yet): `~/arty_drv_nolog/` (ARTYSVGA.DRV + ARTYVDD.VXD built with
`--defsym NOLOG=1`: no OUT E9 at all; drivers/win95/src OUT_E9 macro). Copy both over
C:\WINDOWS\SYSTEM, reboot, then Restart from a fresh boot a few times. If that fixes it: make
debug_monitor drop 0xE9 bytes instead of stalling the CPU, and keep logging in the normal driver.
Snapshot build for this (OWN_CORE NO_FPU DEBUG_SNAP) not built - parked with the rest.

**Control (18 Nov 2026, our core, pipeline build):** with the *Standard Display Adapter (VGA)*
driver selected in a normal boot (not Safe Mode - networking, sound etc. loaded), Restart
works. So it is our display driver's path, not the other drivers Safe Mode leaves out.
Accepting the "restart now" prompt after changing the colour depth to 256 colours restarted
correctly (same day, same build) - the old notes say that prompt hung too, so either this build
behaves differently or the hang is as intermittent as before.
A plain Start > Restart from 256 colours hangs (black screen); with the network adapter disabled
in Device Manager it still hangs. So: not the colour depth, not the NE2000 driver. The one
restart that worked came right after a display-settings change - our driver / mini-VDD state at
shutdown differs there (a mode change just happened).
**Windows-only restarts work** (same day): `exit` from MS-DOS mode, and the restart after a
colour-depth change, both show the text screen "Windows is now restarting..." and come back -
after ~25 s on that screen. These exit Windows to real-mode DOS and re-run WIN.COM without
rebooting the PC. So our driver's exit, the VMM's return to real mode, text mode and DOS work;
what fails is the full Restart / Shut Down path (reboot, or the "safe to turn off" screen). The
~25 s on "Windows is now restarting" looks like a wait that times out - if the full path waits
for the same thing without a timeout, that is the hang. Next: Shift + Restart (the same
Windows-only restart from the Start menu) - does it also sit ~25 s?
Restart from Safe Mode also brought back the 640x480 sideways jitter, this time with ~15%
of frames rolled by half a screen (the scanout restarting mid-frame: VIDEO_DBG now counts
ASVGA register writes and mode-valid drops).

**Lead (18 Nov 2026):** still hangs with the mini-VDD installed (G3L). While writing the mini-VDD it
showed up that calling VDD_DRIVER_REGISTER from ARTYSVGA.DRV hung Restart in QEMU, so the driver does
not register with the VDD (the VDD then never calls the mini-VDD's VGA->hi-res hooks; the driver
repaints on INT 2Fh 4002h instead). The display driver / VDD hand-over at shutdown is a candidate
for the Restart hang too.
Heartbeat during a Restart hang (18 Nov, G3L): the VMM is alive - ring-0 IPs C0001xxx-C0058xxx,
timer IRQs (vector 50h) ~73/s, ~1.9M RAM writes/s, almost no reads - a wait loop, not a crash.
Next: a G3L + DEBUG_SNAP build (dbg_snap works with ao486's core) and BTN1 in the hang for the
VMM's stack / code, to see what it waits for.

**Symptom.** Start > Shut Down > Restart (and every "restart to apply these settings"
prompt) takes the machine down - the monitor reports no signal - but it never comes
back; only BTN0 recovers it. Because the shutdown never completes, settings that need a
restart (colour depth) are not applied either.

**Status.** Not solved. Several hours of investigation (14 Nov 2026) narrowed it down but
did not find the cause; the attempted fixes below did not help. Parked to come back to.

**Regression.** Restart worked in the first board builds that ran Windows 95 (around
commit 633bb54, before the SVGA / display-driver work, user's observation). Something
after that broke it.

**Bisect (15 Nov 2026).** The build of 14 Nov 15:57 (`build/pc/arty_pc_prev.bit`:
hardware after 94bb38f, before 09f18eb - SVGA card, no L2, BIOS in the bitstream)
restarts correctly **with the current display driver** on the SD card. So the driver
alone is not the cause; the hardware change that broke it is 09f18eb or later
(09f18eb: L2 cache, BIOS from the QSPI flash, bus statistics).
But 68b1c20 (the first SVGA build, older than 15:57) **hangs** on restart with the same
driver. So either cdeada8 (the only commit in between: 800x600 / 1024x768, 256-colour
modes, pixel clocks) fixed it and a later change broke it again, or the hang is
intermittent (timing-dependent) and 15:57 worked by chance.
**Result: intermittent.** Restarting 15:57 again (same driver) hung. The hang does not
belong to one commit; it is a race / timing dependence, so bisecting builds with single
restart attempts cannot find it. (Safe Mode restarts worked every time tried, which with an
intermittent fault is suggestive, not proof.) Before the custom driver, the board ran
BoxV9x's boxvmini.drv (patched, `build/drv/boxv9x`); compare its restart behaviour.
(Checked 15 Nov: BoxV never loads - "problem with your display adapter", as in QEMU on
14 Nov - so it cannot be compared.) When the standard VGA driver was active at shutdown
(Windows had fallen back to it), the text-mode "Windows is now restarting..." screen
stayed up for a while and the restart then completed: the VGA path reaches the triple
fault, ours sometimes does not.

### What is known for certain

- **Unchanged by checkpoint D** (static branch prediction, 16 Nov 2026): Restart still
  ends in a black screen, while "Restart in MS-DOS mode" works (with the `DOSSTART.BAT`
  workaround below). A CPU timing change of a few cycles per branch did not move it.
- **"Restart in MS-DOS mode" does not hang - DOS runs behind the splash picture** (15 Nov
  2026, UART heartbeat): Windows exits normally (driver `Disable`, then real-mode DOS, 18
  timer ticks/s in the HMA idle loop), but the screen keeps the splash screen: the display
  VxD restores the VGA state it saved at Windows startup (the splash screen's graphics mode)
  and nothing sets text mode. Typing `mode co80` blind brings the prompt back. Workaround:
  `mode co80` in `C:\WINDOWS\DOSSTART.BAT` (Windows runs it on entering MS-DOS mode).
- **`INT 10h` mode 3 in our `Disable` reproduces the Restart symptom** (15 Nov 2026, tried
  again for the item above): with it, "Restart in MS-DOS mode" stalled in Windows' exit
  with no video signal (CPU in real-mode code around linear 0x17D6B, timer still at 70/s on
  vector 0x50 - the PIC not yet set back for DOS), then the machine went through a BIOS
  reboot (POST codes on the UART; unclear whether by itself or by the user). Without the
  call the same exit reaches DOS in about two seconds. So a VGA BIOS mode set from inside
  Windows' shutdown can stall the exit - the same "no signal, never finishes" picture as
  the Restart hang. Reverted (6c7dd15).

- **Safe Mode restarts and shuts down reliably on every build tried** (user's observation,
  15 Nov 2026: 68b1c20, the 15:57 build, and the current builds with the FPU, write buffer
  and NE2000), while with our display driver both restart and shutdown are intermittent on
  the same builds. So the hardware version does not decide it; what differs is the display
  driver path (standard VGA driver in Safe Mode vs ARTYSVGA.DRV).

- **Safe Mode restarts correctly** on the current hardware (standard VGA driver instead of
  ours). The hang happens only with our display driver (`ARTYSVGA.DRV`) loaded.
- Windows 95 restarts the PC with a **deliberate triple fault** (empty IDT, then INT 3),
  seen in QEMU with `-d int`. ao486 originally just stopped on a triple fault; since
  181f81e the board resets on it (patch 0014 exports ao486's shutdown state). Verified in
  simulation (`sim/triple_test`). On the board Windows never gets that far.
- Sequence on the board (UART diagnostics): our driver's `Disable` is called and returns,
  Windows sends `{AE}` (8042: enable keyboard), then the CPU stays in the Windows kernel
  (`C0001xxx`-`C005xxxx`) indefinitely. The timer keeps running (~70 IRQ0/s on vector 0x50,
  EOIs sent), interrupts are not stuck, no I/O except timer polling: `OUT 43h,00h` (latch
  counter 0) and two `IN 40h` reads, values sensible (count high byte 3Fh just after each
  tick). No `{FE}` and no triple fault ever happens.
- In QEMU (SeaBIOS + SeaVGABIOS) the same Windows image with our driver restarts fine:
  after `{AE}` it polls the timer with read-back commands (`OUT 43h,D2h`, ~560 times) and
  then triple-faults. So on the board Windows is on a different path at that point.
- ao486's 8254 behaves correctly for both latch and read-back reads (`sim/pit_test`).

- **Where it stops (16 Nov 2026, heartbeat with DPL-3 instruction history, ao486 patch
  0018).** Our driver's `Disable` runs and returns, *including* its `INT 2Fh AX=4007h` (the
  test driver logged before and after it); the display VxD restores VGA registers; VKD
  re-enables the keyboard (`{ae}`). Then the system VM's 16-bit code at linear 0x802DB1C5
  enters a VMM protected-mode callback (`INT 30h` stubs at 0xC13F79C5 -> 0xC13F7A04 ->
  0xC13F7A06) and never comes back: no VM instruction runs again. The CPU cycles through
  the VMM scheduler / return-to-VM path (0xC00013xx, 0xC00031xx-0xC00035xx) plus code at
  0xC003F304 (a loop calling a VMM service and VKD service 0Ch), 0xC00583D3 and
  0xC00226BD; only the timer interrupt arrives; no I/O at all. Pressing Enter changes
  nothing. In QEMU the same exit calls a BIOS service from V86 mode right after `{AE}`
  (SeaBIOS's timer polling) and then triple-faults; on the board no BIOS (V86) code ever
  runs after the callback. So VMM is waiting for something inside its exit path before it
  gets to that BIOS call. Earlier readings of 0x206 / 0x100B2 as the stuck address were
  artefacts (an address without the DPL-3 filter; a different run).
- Zeroed interrupt vectors 78h-FFh (the board's BIOS leaves them 0, SeaBIOS points them
  at an IRET) do not reproduce it in QEMU.

- **Real-mode snapshot (16 Nov 2026, BTN1 snapshot, debug build without the NE2000).** In
  this run Windows got further: the CPU was in real mode (CS = 0BD6, SS = 11BC, interrupts
  off - 0 per second), executing widely varying addresses in segment 0BD6 while ESP fell
  steadily through the 64 KB stack segment (CF76 -> A7CE -> 7F26 -> 55A6 -> 2FAE across
  five snapshots) and every stack dword read 42A60002: runaway recursion / garbage
  execution after Windows handed control back to real-mode code for the reboot. LD1
  (text mode) was on: the VGA is in text mode; the missing video signal is a separate
  timing problem. QEMU reboots from protected mode (triple fault) and never runs this
  real-mode path. Next: the code bytes at CS:IP (snapshot extended), and what owns
  segment 0BD6 (`mem /d`).

- **Code at CS:IP is zeros (16 Nov 2026, snapshot with a code dump).** The runaway in
  segment 0BD6 is the CPU sliding through zero bytes (`00 00` = ADD [BX+SI],AL) in V86
  mode (the code segment has DPL 3; paging on, CR3 0058E000; interrupts off - the VM's
  CLI with IOPL 3). Segment 0BD6 is WIN.COM's (the first free DOS block after COMMAND.COM,
  `mem /d`). In QEMU the same exit runs WIN.COM's restart routine in V86 mode too (stack
  segment 0BDA): INT 21h AH=0Dh (flush), INT 13h AH=00h for each hard disk, word 1234h to
  0:0472, `jmp far FFFF:0000`, then the BIOS resets (SeaBIOS: port CF9h, then a triple
  fault). On the board the VM's view of WIN.COM's pages reads zeros: the restart routine
  never runs, no BIOS POST code ever appears. CMOS shutdown status is 00 at the DOS prompt
  (40:67 = 853D:1786), so a stale "return via 40:67" reset is unlikely.
  Next: which pages back linear 0xBD60-0x11E1B in the VM at that moment (dump the page
  table entries in the snapshot), and whether WIN.COM's image was ever there (compare
  with a snapshot taken while Windows runs normally).

### Things tried that did not fix it

1. 8042 / port 0x92 reset made a full board reset (instead of a CPU-only reset).
2. Triple fault (ao486 shutdown state) made a full board reset (needed, but Windows never
   reaches it on the board).
3. Driver: `C1_REINIT_ABLE` changes (unrelated - these fixed on-the-fly resolution
   changes, which now work).
4. Driver: dropping the `INT 10h` text-mode set from `Disable` (ac6ed41) - QEMU still
   restarts with it, the board still hangs. (Kept: it is what the VGA driver does too.)
5. Driver: registering with the display VxD like boxv9x (`VDD_DRIVER_REGISTER` /
   `UNREGISTER`, PRE/POST_MODE_CHANGE, SAVE_DRIVER_STATE, restore callback) - this made
   QEMU hang in the same way as the board (timer latch polling, system VM idling, page
   fault on B8000 from the VGA BIOS), so it was reverted, not tested on the board.
6. Reproducing in QEMU with the board's Bochs BIOS / LGPL VGA BIOS: with both, and with
   only the VGA BIOS, Windows crashed early in boot under QEMU (`#UD` loop), so no
   faithful QEMU copy of the board exists yet.

### Diagnostics left in the design for this

- The UART heartbeat (`tools/busstat.py`): bus statistics, CPU linear IP, interrupts per
  second and last vector, once a second.
- `{xx}` 8042 commands, `<xx>` port 0x92, `(xx)` 8042 data, `|xx|` IDE commands, and
  port 0xE9 (our driver's log) on the UART.
- SW2 up: every I/O access as `Wpppp=dd` / `Rpppp=dd` (lossy: one message at a time; an
  access identical to the last one logged is skipped, so polling loops do not drown the
  rest).
- Since 15 Nov 2026 JP2 is off the board: opening the UART no longer resets it, so the
  logger can attach to a hung machine.

### Suggested next steps

- **Bisect with old bitstreams**: rebuild 633bb54 (restart worked) and the commits
  after it, and test restart with the standard VGA driver and with ours. Note that before
  181f81e ao486 did not reset on a triple fault at all, so if restart really worked then,
  Windows must have restarted by another route (8042 reset?) - that difference itself is
  a clue.
- Compare our driver's Enable/Disable with what the VGA driver / VDD expect around
  `Disable` at system exit (what the system VM is waiting for after `{AE}`).
- A CPU-state snapshot facility on the board (registers and the ring-0 stack at a switch
  flip) would show what VMM is waiting on: the return addresses on the stack name the VxD
  and service. This is the next step; the heartbeat's address samples are exhausted.


## Splash screen colours wrong after a Windows-only restart from 256 colours (open, cosmetic)

18 Nov 2026, our core: after switching 256 colours -> 16 bit and accepting the restart, the
Windows 95 splash screen (LOGO.SYS, VGA 256-colour) shows wrong colours; Windows itself then comes
up fine. Seen twice. Likely cause: in 256-colour mode ARTYSVGA.DRV turns on the 8-bit DAC (ASVGA
ENABLE bit 5 / VBE 4F08h); a Windows-only restart does not reset the hardware, so the splash's
6-bit palette values are still taken as 8-bit somewhere. Fix to try: Disable sets the DAC back to
6 bits. A full reset (BTN0) clears it.

## ISA DMA writes were not snooped by the CPU caches (FIXED on core 3, sys100r, 26 Dec 2026; not yet on the board)

Neither the L1 data cache nor the instruction cache watched DMA writes (a real 486 drops the lines), so after a DMA transfer into
memory the CPU could read the old bytes from its cache. It did not show while the only DMA writer was Sound Blaster recording
(which delivers silence); the floppy controller's reads (docs/FLOPPY.md, option B) failed on it in fdtest.S, check F.

Now `pc_soc.v` shows each DMA write to `c3_mem.v` (`snp_*`) once the memory side has taken it: the dcache clears the line's set,
the icache invalidates the line, and no memory access starts before the dcache is done. The next DMA write waits for that.
Core 2 is unchanged (no snooping). `C3_SNP_STRESS` (simulation only) drops lines at random during the lockstep regression.

## DOS games started from Windows: the picture never switches (FIXED: mini-VDD, board-tested 18 Nov 2026 on G3L)

**Board (18 Nov 2026, G3L):** with ARTYSVGA.DRV + ARTYVDD.VXD installed (Have Disk), DOS programs
from an MS-DOS Prompt (VGATEST, Wolf3D) show on screen and the desktop comes back on exit.

**Fix (18 Nov 2026): mini-VDD `ARTYVDD.VXD` + screen-switch handling in `ARTYSVGA.DRV`**
(drivers/win95, installed by `arty_svga.inf`; see docs/PORTING.md "Windows 95 display
driver"). When Windows' VDD hands the screen to a full-screen DOS VM it calls the mini-VDD's
PRE_HIRES_TO_VGA, which saves the ASVGA registers and switches ASVGA off; the VDD then
restores the DOS VM's VGA state. Coming back it sends INT 2Fh 4002h to the system VM: the
display driver (which now hooks INT 2Fh) sets its ASVGA mode again, reloads the 256-colour
palette and calls USER's RepaintScreen. While the screen is away the PDevice is BUSY, so
GDI does not draw into video memory. The mini-VDD also traps 0x1CE/0x1CF for DOS VMs that
do not own the screen, so a windowed DOS box cannot switch ASVGA off (in QEMU, SeaVGABIOS
does that on every mode set; that alone used to kill the desktop as soon as an MS-DOS
Prompt window opened).
Verified in QEMU `-vga std` (win95.img copy, driver installed through Device Manager > Have
Disk with the INF): MS-DOS Prompt window, Alt+Enter (full-screen text), VGATEST.COM (mode
13h), `exit` -> desktop repainted; the same in 256 colours and with a DOS program switching
to mode 13h from a window; Start > Shut Down > Restart still restarts. Not yet tried on the
board (Wolf3D / Doom from a DOS box); recheck Restart there too, since the driver now hooks
INT 2Fh (unhooked again in Disable). On the board the DOS program's palette writes also go
to the SVGA palette (pc_soc snoops 0x3C9); the driver reloads it on the way back.
Limitation: a DOS program's own ASVGA (VBE) mode is not saved when it is switched away
(Alt+Tab) - the board's VGA BIOS has no VBE, so only programs that program ASVGA directly
would notice.

The original report:


A DOS game started from Windows (Wolf3D, from a DOS window or Explorer) seems to hang: the
screen keeps the Windows desktop. The UART heartbeat shows the game running (the DOS VM's
code, timer interrupts, about 2 million memory writes a second - drawing into VGA memory).
The display stays on the ASVGA framebuffer: our driver has no mini-VDD, so when Windows
hands the screen to a full-screen DOS program nothing switches the extended (ASVGA) mode
off, and nothing switches it back on returning. Likely related: Doom's wrong colours in a
Windows DOS box (the 8-bit DAC setting stays on). Fix: a mini-VDD for the display VxD
(PRE_HIRES_TO_VGA / POST_VGA_TO_HIRES), or hardware that drops ASVGA when the VGA is
reprogrammed into a standard mode. Workaround: run DOS games from the F8 command prompt or
MS-DOS mode.

Observed again on checkpoint G (17 Nov 2026), from the MS-DOS prompt window: the desktop
freezes, LD7 (heartbeat) keeps its rate, after ~30 s the game's demo sound plays (LD0 blue,
the SB audio LED) and LD1 is off - the VGA hardware is in a graphics mode, the game runs, the
scanout still shows the ASVGA framebuffer. (The 30 s is likely Windows' failed hand-over of
the display to the DOS VM.)
Quitting the game (blind) leaves the picture frozen too - returning to the Windows VM doesn't
redraw either. Exiting Windows (blind: Win key, Shut Down, MS-DOS mode) brings the picture
back at the DOS prompt: only the driver's Disable path (int 10h mode set) drops ASVGA, which
is exactly what the mini-VDD hooks would add for the VM switches.

## Keyboard stops after rapid key taps (closed 6 Dec 2026: not seen for a long time on the board; likely fixed with the PIC / controller rework - TOPBENCH no longer slows down either)

(Seen with ao486's 8042 (`ps2`), replaced by `kbc8042.v` on 1 Dec 2026; not rechecked since.)

Tapping a key (F8 at boot) quickly many times can make the keyboard stop responding, with
LD4 still on (the USB side still sees the keyboard). Seen at boot; it recovered later. Not
yet traced: the keyboard interrupt (IRQ 1) stops arriving. Candidates: a missed rising
edge on IRQ 1 (the 8042 model raises it again for the next byte without a low pulse
between), or our USB-to-PS/2 translation dropping a byte under fast typing. Workaround:
`BootMenu=1` in `C:\MSDOS.SYS` so the boot menu shows without F8.

## Board USB drops out on PC USB power

On PC USB power alone (with the USB keyboard and mouse on the board), the FTDI link kept
dropping ("disabled by hub (EMI?)", -71 protocol errors, reconnect loops), and every flash
erase failed with "usb bulk read failed" - a half-done erase can leave the board unable to
load its design at power-on. On the external adapter the board runs fine and flashing
works. Run the board on the adapter; `JTAG_HZ` sets the flash JTAG clock (default 6 MHz).

## Colours wrong after leaving 256-colour mode (closed 6 Dec 2026: not seen for a long time on the board)

After running Windows in 256 colours (ASVGA 8 bpp with the 8-bit DAC), the next standard VGA
256-colour picture can come out with wrong ("inverted") colours: the Windows splash screen
after switching the desktop to 16-bit colour with a restart (user, 16 Nov 2026), and Doom
in a Windows DOS box. Not investigated yet; suspects: how the palette written in 8-bit DAC
mode is handed back to the standard VGA palette (vga.v keeps 6 bits per component), and
whether ASVGA's ENABLE (and its DAC bit) is cleared on that path. (vga.v was ao486's VGA, removed 1 Dec 2026; our
VGA (`vga_core.v`) is the only one now - not rechecked with it.)

## Display: 640x480 16-bit jerks sideways by 8 pixels, some frames rolled half a screen (closed 6 Dec 2026: gone on the board)

**Closed 6 Dec 2026:** not seen on the current builds (user, board check on T55c). The notes below are kept for
reference if it comes back.

Windows desktop at 640x480 16-bit colour (ASVGA / svga_scanout): the picture jumps 8 pixels
left/right and ~15% of frames are drawn starting half way down. Changing the colour depth or the
resolution makes it go away. The monitor's auto adjustment does not help (so not the monitor losing
lock). **Older than our BIOS and our cores** (user, 19 Nov 2026; also seen 18 Nov after a Safe-Mode
restart - see the Restart history). Machine itself fine meanwhile (VMM idle, ~74 IRQs/s).
8 pixels at 16 bpp is exactly one 128-bit FIFO word: the pixel side does not pop when the FIFO is
empty, so each underflow shifts the rest of that frame one word; the FIFO reset in vertical blanking
realigns the next frame. So the likely picture is words missing / late per frame (DDR3 read
bandwidth, or the DMA side's `inflight` / `room` accounting). Open question: what state survives
until a mode change - `inflight` is only reset by ui_rst, so a mode change would not clear that one;
the mode change does re-sync ok_s / clk_sel and the pixel clock mux. Not proven.
Next: a VIDEO_DBG build (heartbeat: skipped words, FIFO-full drops, reads in flight at each frame
reset, mode drops) while it jerks; uses the same heartbeat fields as PIC_DBG, so one at a time.

## Display: the bottom of the screen flashes (open, occasional)

Sometimes the lower part of the desktop alternates between what belongs there (the
taskbar) and what is drawn at the top of the screen. Changing the resolution usually fixes
it. Seen before 16 Nov 2026 too; not investigated (suspect: the SVGA scanout's address
counter or its read path wrapping).

## FPU: FCOMP m64 sets C0 wrongly in one random program (open)

`tools/fpu_programs.py --programs 2000 --seed 7`, program 1098: `DC /3` (FCOMP m64) gives
status 88C3 where the host x87 gives 89C3 (C0), and the following instructions inherit it.
Present in the FPU as it was before the size work (16 Nov 2026), so not a regression.

## Prince of Persia: arrow keys do nothing; Ctrl+Q hangs (resolved: wrong IRQ in SETUP)

**Resolved (17 Nov 2026, G3): SETUP had the sound IRQ at its default, 7.** Our SB16 is
fixed at IRQ 5 / DMA 1 (like a jumpered card). DIGI.DRV listened on IRQ 7, never saw the
end-of-block IRQ, and the first effect never ended: the game waited for it (prince frozen,
black title after Ctrl+R, hangs on Ctrl+A / Ctrl+Q). With IRQ 5 / DMA 1 set in SETUP, Sound
Blaster for both sound and music works. A real card set to IRQ 5 would hang the same way;
nothing to fix in the hardware. The notes below are the investigation, kept for reference.

**Symptom** (16 Nov 2026, checkpoints D and E alike, so not the CPU changes): in the game,
Space (time left), Ctrl+K ("keyboard mode") and Ctrl+J ("Joystick not found") all work, but
the arrow keys do not move the prince (he stays crouched at the start). Ctrl+Q (quit) then
hangs; Ctrl+Alt+Del still works.

**What is known.** The joystick is correctly not detected (port 201h reads FFh, as a PC
without a game port). Our USB keyboard sends the arrows as enhanced keys (set 2 `E0 xx`,
the 8042 translates to set 1 `E0 48/4B/4D/50`); other programs (Wolf3D, Windows) take them.

**The Ctrl+Q hang (17 Nov 2026, G2).** The heartbeat during the hang: a ~14-byte loop at
linear 3973Eh, no memory traffic, 7.7 % of cycles in I/O, timer IRQs at 57/s; SW2's I/O
trace logs nothing new (the loop's accesses repeat). It is the AdLib write routine of the
game's MIDI.DRV (offset 91Dh): before each OPL index / data write it latches PIT counter 2
(`out 43h,80h`, `in 42h` x2) and waits for the count to fall below FF38h / FF9Fh, then
reloads it (mode 2, FFFFh). Its init sets port 61h bit 0 (counter 2 gate). In simulation the
loop ends after 134 polls with the gate on - so in the hang counter 2 is not counting: the
gate (61h bit 0) must be low. Likely the game restores 61h on exit (from a value saved
before the driver opened the gate) and the driver's "all notes off" OPL writes then wait
forever. Ctrl+A (restart level) hangs the same way, so it is not an exit-time restore: the
game's own PC-speaker code in PRINCE.EXE (load-image offsets 13F81 / 143BF start a sound:
`out 43h,B6h` = counter 2 mode 3, then 61h written with bits 0-1 cleared unless the
speaker-on flag [31BE] is set; 14196 / 1439D stop it: 61h bits 0-1 cleared) closes counter
2's gate, which MIDI.DRV opened only at its init. A real 8254 also stops mode 2 counting with
the gate low, so this is most likely the game's own conflict between its speaker effects and
the AdLib driver's PIT delay - try SETUP with the PC speaker off / Sound Blaster for both.
(SW2's I/O trace needs a DEBUG_TRACE build; the checkpoints are built without it.) (Unrelated, found on
the way: FM music was silent after Windows had played MIDI - OPL3 mode left on; fixed,
docs/AUDIO.md.)

**Update (17 Nov 2026, G3): it is the Sound Blaster drivers, not the keyboard.** The board's
SETUP had Sound Blaster for both sound and music. With **PC speaker for both, the game works**
(the prince moves, Ctrl+A / Ctrl+Q fine). With Sound Blaster: no movement (keypad arrows with
NumLock off don't move him either, so not the `E0` codes), Ctrl+A / Ctrl+Q hang, Ctrl+R
(back to the title) gives a black screen while the machine keeps running. The PC-speaker-gate
theory above does not fit that configuration (the game's speaker code only runs while a
speaker effect plays). Facts gathered for the SB path:
- The game's INT 9 (PRINCE.EXE dis db46) just reads 60h into a key table and chains to the
  BIOS, so movement depends on the game loop running, not on the keyboard path.
- DIGI.DRV finds the IRQ itself (hooks IRQ 2/3/5/7/10, DSP `F2h`, waits 800h loops), plays
  with `40h` + `14h` (8-bit single-cycle, DMA 1, mode 48h), and its IRQ handler (526h) only
  takes the IRQ as its own if **port 08h (8237 status) has channel 1's TC bit**; otherwise it
  chains to the old vector and the sound never ends. On paper ao486 pc_dma sets TC one clock
  after the last byte's acknowledge (before sb16 raises IRQ 5) and clears it on a read of 08h.
  When the last block ends it calls INT 15h AX=91F0h.
- MIDI.DRV (FM at 388h) waits on PIT counter 2 before every OPL write (see above); the Ctrl+Q
  hang heartbeat was in that loop. Port 61h reads back the gate correctly (pit.v).

## Occasional hang after the Windows splash screen (obsolete: seen only with ao486's core and the Bochs BIOS, both removed 1 Dec 2026)

Reopen if it shows up on core 2.

**Symptom** (seen several times, D..G2): instead of the desktop, a blinking text cursor after
the Windows 95 splash screen. Rare; a reload / power cycle boots normally.

**Heartbeat during one (17 Nov 2026, G2, ao486 core):** 2.6M memory writes/s, no reads, no
hardware interrupts accepted (last one: vector 57h = IRQ 15 with Windows' PIC base 50h, so
Windows' protected-mode VMM had already run), IP samples cycling F87A8 / FE9E5 / 10FFEF.
F000:E9E5 is a Bochs BIOS dummy IRQ handler (push ax; EOI both PICs at F000:87A4; pop ax;
iret); 10FFEF is FFFF:FFFF. The CPU is in real mode executing at FFFF:FFFF - the
instruction runs past the 64 KB limit, faults, the vector's dummy handler IRETs back to it:
an endless fault loop (the pushes are the writes). How it got to FFFF:FFFF (a far jump /
return to garbage, likely during the switch back to real mode or a V86 -> real path) is
not visible in the heartbeat; catching it needs a DEBUG_SNAP build with a trigger on
CS:IP = FFFF:FFFF (or a fault in real mode with IF = 0).

## Sideways jitter on the Windows desktop after full-screen DOS (open, repro 21 Nov 2026)

The occasional 640x480 sideways jitter (18 Nov, CHECKPOINTS item 9; once with frames rolled by half a screen
after a Safe Mode restart) now has a reliable trigger on C3e: start a DOS game in full-screen DOS mode, quit it
back to the desktop - the desktop jitters sideways. Switching to full-screen DOS and back clears it. So it is the
hand-over from the standard VGA output back to the SVGA scanout (`sv_active` mux in pc_soc, svga_scanout restart,
the pixel-clock select), not a steady-state fault. Candidates: the SVGA timing restarting mid-frame and the
monitor's line lock left off; a glitch in the pixel-clock switch. Asked for: the monitor's info screen (H / V
frequency) while jittering and after; which game. Our VGA (C3g, then the `OWN_VGA` build, the only VGA since
1 Dec 2026) changes this hand-over - check it there.

## TopBench: the live score drops when a key is pressed (open, 21 Nov 2026)

In plain DOS, TopBench's continuously updated score (~131 on C3f2) falls by 10-100 points after many single key
presses (85 % of them), down to the 20s with fast typing. Measured on the board with new tools (tools/kbdtime,
tools/pitpic; all in plain DOS, C3f2):
- KBDTIME (busy loop per BIOS tick, keyboard interrupts counted): a keystroke costs ~30 us of CPU (134 of 221783
  loops per 55 ms tick) - normal; 2 interrupts per key; the scan codes are right (make + break, e.g. 1E 9E).
- KBD64 (the same, polling port 64h): no extra loss while keys arrive - reading the 8042 does not stall the bus.
- PITPIC (timer + PIC read with interrupts off for whole PIT periods, as timing code does, keys arriving): no bad
  counts, jumps, stuck counts, early / late IRR bits or stale ISR; largest gap between reads 3 PIT ticks.
So the keyboard path and the timer / interrupt controller behave like real hardware. With the Bochs BIOS in
flash instead of ours (same C3f2), the score and the drops on key presses are the same - not our BIOS. Left:
TopBench in DOSBox (does its live score drop there too?), or TopBench's own reaction to keys.
(Note for the tools: on ao486's 8042, every read of port 60h takes a byte and the next buffered one appears
at once - a hook that reads 60h before the BIOS does steals bytes; KBDTIME / PITPIC use their own INT 9. Our
`kbc8042.v`, the 8042 since 1 Dec 2026, keeps the byte after a read and paces device bytes like a PS/2 line.)

## Garbage display after a warm reset (fixed 22 Nov 2026: ddr3_bridge read tags)

Symptom (C3gL3 / C3h2 / C3j1, i.e. every build with our VGA): after a warm reset - Ctrl+Alt+Del in MS-DOS mode, a
crash reset (DOS Quake), a restart from Safe Mode - the screen shows text or graphics with EVERY ROW THE SAME
(one fetched line repeated), oscillating, and nothing short of reloading the FPGA cures it.
Cause: ddr3_bridge reset its read-owner tag FIFO (which says, for each read the MIG returns in order, whether
it is the scanout port's or the system's) on the system reset rst_n, while the MIG - not reset - still had reads in
flight. Their returns advanced tag_rd past the cleared tag_wr, and from then on every read return looked up the wrong
tag: display lines went to the CPU side and CPU data to the display, for good. Our VGA renderer fetches lines all
the time (also in text mode), so a reset nearly always catches reads in flight; before it, only the SVGA scanout
fetched (the earlier "frames rolled by half a screen after a Safe Mode restart" was probably the same bug).
The same reset could also cut a write in half (command taken by the MIG, data not yet, or the reverse).
Fix: the tags run on ui_rst only; the system path's MIG side resets only once a half-issued write is complete;
system reads in flight at a reset are counted and their data dropped. Test: sim/bridge_rst (12 warm resets with
display and CPU traffic: the old bridge fails right after the first reset, the fixed one passes 137k display lines
and 38k CPU reads).
The block-RAM FIFO / blitter-buffer changes (C3h2 / C3j1) were NOT the cause - they were simply in the builds on which
the resets happened. (The bridge FIFOs' block-RAM mode stays behind BRIDGE_BRAM, off, until it is board-tested again.)

## CrystalMark / DOSBench splash screen on the board: the mini-VDD was never loaded (fixed 22 Nov 2026)

The board's Windows had been installed from an old ARTYSVGA.INF without `HKR,DEFAULT,minivdd,,ARTYVDD.VXD`, so
Display\0000 had no `minivdd` value and ARTYVDD.VXD was never loaded (no trap on the ASVGA ports for other VMs: a
hidden DOS VM's VGA BIOS mode set reached the hardware and switched ASVGA off). QEMU tests worked because the QEMU
copy of the image had the value from earlier testing. With `minivdd` added (regedit, or a reinstall from the current
drivers/win95/arty_svga.inf) the board logs "ARTYVDD: init", CrystalMark's CPU (10 / 10) and disk tests run with no
splash. The ASVGA watch added in the same fix is a second line of defence (it never had to act here).

## SPI flash stopped answering: BTN0 hung, then no configuration at power-up (5 Dec 2026, open)
Board, G6 over JTAG, VGA BIOS v0.2 flashed at 11:56 the same day (flash_bios.tcl, SPIx4). After running for a while,
BTN0 (and the RESET button) left the CPU in reset: the striped screen of a VGA that was never set up, LD6 off, the
heartbeat `@00000000 00 ... 02faf07f ... fffffff0` (no memory request at all, the reset vector) - the boot loader
waits for flash_nv's "flash not busy" (idle_ok) after every reset, and it never came. Ctrl+Alt+Del did nothing (no
CPU). Power-cycled twice: the FPGA did not configure from flash (DONE 0, CONFIG_STATUS without CRC / ID errors, bus
width detection 00). A read-only readback over JTAG showed the flash intact (the bitstream at 0 byte-identical to
the 2 Dec image, the BIOS at 12 MB identical to what was flashed, settings records at the top); G6 over JTAG then
booted and BTN0 worked. Rewriting the bitstream at 0 (flash_bitstream.tcl, G6, SPIx4) fixed power-up.
Reading: power-up failing on intact data points at the non-volatile QE bit (x4 configuration needs it; our design
holds WP# / HOLD# high, so our own x1 reads do not). flash_nv never sends WRR (01h) - only 05h / 30h / 04h / 06h /
03h / 02h / D8h - so how QE was cleared is unknown; the BTN0 hang (a flash that stayed busy) may be the same event or
a separate volatile one. **If it recurs**: before any power cycle, read SR1 / CR1 (the heartbeat can't); check
whether a clock save (warm POST) or a settings save was in progress; keep the UART log from before the reset.

6 Dec 2026: not seen again. On G6 (flash), G9 and G10 (JTAG) BTN0 resets cleanly; the VGA BIOS was flashed again
(SPIx4, the system BIOS half unchanged) and G10 written to address 0 the same day, both verified.

## CrystalMark 2D test: one #GP in GDI.EXE, not reproduced (5 Dec 2026, open)

Board, build F1 (E6b + `opt_design -resynth_area`), Win95 OSR2, CrystalMark Retro 2D test: once "CMRGDI9X caused a
general protection fault in module GDI.EXE at 0026:00001044" (EAX=0 EBX=000A0001 ECX=26 EDX=852 ESI=8B20 EDI=8B34
EBP=8B00 ESP=8ADE CS=537 DS=0ECE ES=FS=GS=SS=3387 EFLAGS=212; bytes at CS:EIP "81 eb 00 00 01 00 7d db 66 65 29 1f
0f be 45 ec"). EIP is one byte into `66 81 EB 00 00 01 00` (sub ebx, 10000h) - a wrong saved EIP or a jump into the
middle of the instruction. Afterwards the 2D test passed repeatedly on the same F1 bitstream (TOPBENCH 191, Doom
timedemo, window drag / resize / scrolling fine too); E6b passed it once. **Cause unknown - not shown to be
resynth_area** (it stays on in the release preset). The loop in real mode (tools/lockstep/directed/c27_pfx.S)
matches QEMU; next if it recurs: the same loop in 16-bit protected mode with an interrupt landing inside it.

## FPU regression: the store-rounding step hangs - FIXED (6 Dec 2026)

`sim/fpu/regress.sh`'s step with `tools/fpu_programs.py --stores` (tb_fpu) printed nothing and ran into the time-out,
so the whole regression stopped at its 9000 s limit. Cause (since a6d8b23, the shared FPU datapaths): fpu_arith chose
S_NORMB from operand b for every operation, also those that do not use b (ROUND, SQRT, RNDINT, SCALE). The store
programs never set b, which stays X in simulation: the state went X, `done` never came, tb_fpu waited for ever. On
the board b holds an old value - no hang, but a spurious cycle whenever that value was denormal / unnormal. Fix: S_NORMB
only for the ops that use b. The step also failed silently before: a run without tb_fpu's summary line counted as 0
differences, and only the first 10 failures were looked at. Now: `+maxfail`, a time-out, the summary line required,
only UE-only differences (#57) and their programs' FNSAVE images counted as known. Result: 200 programs, 3342
instructions, 30 known UE differences in 3 programs; the full regress.sh in 7 min 21 s, all PASS; cycle counts
unchanged but two rounding stores 1 cycle faster (no spurious S_NORMB).

## 16-bit desktop: text backgrounds, icons and controls a shade darker than fills - FIXED (6 Dec 2026)

At 640x480x16 every dialog's text background, the desktop icons' transparent parts, the slider and the tray clock
showed a slightly darker colour than the surrounding face / desktop. ARTYSVGA.DRV filled solid brushes with the
blitter after converting the brush's COLORREF to 5-6-5 itself (truncation), while everything the DIB engine drew
(text backgrounds through our text callbacks, icons, memory bitmaps) used the DIB engine's own conversion, which
comes out lower. Fix: `brush_pix` asks the DIB engine (DIB_ColorInfo, ordinal 2) for the pixel and the blitter
fills with that (BitBlt PATCOPY, Output). Board, G10: looks normal. FBHIST.COM (tools/fbhist) could not show it
after the fact - Windows paints the whole screen with the desktop colour on its way to MS-DOS mode.
