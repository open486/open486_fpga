# Size-reduction checkpoints (16 Nov 2026)

> History: board checkpoints of 16-18 Nov 2026, built with ao486's parts and `OWN_*` options. ao486, core 1 and the
> `OWN_*` defines were removed 1 Dec 2026 (docs/AO486_REMOVAL.md), so patches and build options named here may no
> longer exist; rebuilding a checkpoint needs the commit it was built from.

Bitstreams in `build/checkpoints/`, each built from a tested state of the source and
loaded over JTAG for validation on the board (`hw/scripts/program.tcl -tclargs <bit>`);
write the one that passes to flash afterwards (`hw/scripts/flash_bitstream.tcl`).
All include the NE2000, the Sound Blaster with the OPL detection fix, and the status LEDs
(LD1 text mode, LD2 disk read, LD3 disk write); the BTN1 debug snapshot is off
(`DEFINES=DEBUG_SNAP` builds it).

| File | Contents | LUTs | BRAM | WNS |
|---|---|---|---|---|
| `A_fpu_ram_noL2.bit` | FPU: FNSAVE/FRSTOR image and register stack in LUT RAM; L2 off | 58,397 (92.1%) | 72% | +0.174 ns |
| `B_fpu_ram_L2.bit` | A + the 128 KB L2 cache back on | 58,578 (92.4%) | 98% | +0.167 ns |
| `C_fpu_prem_L2.bit` | B + FPREM normalizes iteratively | 58,441 (92.2%) | 98% | +0.211 ns |
| `D_branch_pred.bit` | C + static branch prediction (ao486 patch 0021) | 58,633 (92.5%) | 98% | +0.185 ns |
| `E_posted_stores.bit` | D + posted stores (0022) + the moffs dependency fix (0023) | 58,665 (92.5%) | 98% | +0.122 ns |
| `F_own_tlb_dcache.bit` | E + B7 fix (0024) + **our TLB and dcache** (`OWN_TLB OWN_DCACHE`, hw/rtl/cpu/) | 56,285 (88.8%) | 98% | +0.014 ns |
| `G_own_memory_fasthit.bit` | F + **our icache** (`OWN_ICACHE`) + the fast dcache hit (loads 4.7 -> 3.7 cycles) | 56,602 (89.3%) | 98% | +0.381 ns |
| `G2_opl3.bit` | G + **our OPL3 FM synthesizer** in the SB16 (hw/rtl/port/opl3.v) | 57,472 (90.7%) | 98.9% (133.5 / 135) | +0.040 ns |
| `G3_opl3_fixes.bit` | G2 + the AdLib detection clears OPL3 mode (FM in DOS games after Windows MIDI) + 0x38A/0x38B reach the bus (patch 0030) | 57,226 (90.3%) | 98.9% | +0.125 ns |
| `G3L_kbd_leds.bit` | G3 (commit cc24884, same defines and BIOS) + **keyboard LEDs** (8042 ED -> USB Set_Report) | 57,336 (90.4%) | 98.9% | +0.226 ns |
| `H_own_core_nofpu.bit` | **our own core** (`OWN_CORE NO_FPU`, commit 8228bfa) - no FPU (a 486SX to software); test build: the full H (with the FPU) was 66k LUTs, being reduced. **Board (17 Nov): restart loop (<0.5 s), nothing on screen** - the CPU's shutdown resets the board; the BIOS boots in simulation with the same options. Cause (found in simulation with the real OSR 2.5 image): Windows' boot ran `BTR m16, imm8`, and BT* memory forms were not implemented - the core stopped, the board reset. Fixed in H2 (eb133ec): H2 boots into Windows' protected mode and hangs at the splash screen (the CPU ends up executing the real-mode vector table at 0113h) - being traced with a DEBUG_SNAP branch-trail build | 47,430 (74.8%) | 97.8% | +0.029 ns |
| `G_own_memory_test.bit` | ao486's core + **our whole memory unit** (`OWN_MEMORY`: prefetcher, bus master, write queue, TLB, caches) - test build. **Board (17 Nov): Windows boots to the desktop** - the memory unit is good; our core's problems are its own | 57,201 (90.2%) | 98.9% | +0.318 ns |
| `H_own_core.bit` | **our own core with the FPU** (`L2_CACHE OWN_CORE`, commit 821696e) - fits after the restructuring; same core as H2, so expect the same splash-screen hang until that is fixed | 60,373 (95.2%) | 98.9% | +0.013 ns |
| `H2_own_core_nofpu.bit` | our core, no FPU, after the restructuring and the BT-memory fix (`OWN_CORE NO_FPU`). **Board (18 Nov): MS-DOS mode works (TOPBENCH 104)**; Windows (normal and Safe Mode) freezes at the splash screen: during the VMM loader's real / protected mode switches the core lands in the real-mode vector table (0000:0113, #UD loop) - being traced (DEBUG_SNAP trail) | 42,707 (67.4%) | 97.8% | +0.037 ns |

Before: 60,466 LUTs (95.4%), L2 off, and every addition failed to place.

**C validated on the board (16 Nov 2026)** - Windows boots, network works, the desktop
feels faster, the 3D screen savers run, Wolf3D finds the Sound Blaster - and **written to
flash**.

**D validated on the board (16 Nov 2026)** - everything works as with C and feels a bit
faster; "Restart in MS-DOS mode" worked - and **written to flash**.

**E validated on the board (16 Nov 2026)** - screen savers, network and everything else
work (loaded over JTAG; not yet in flash).

**G3L validated on the board (17 Nov 2026)** - the keyboard LEDs follow Caps / Num /
Scroll Lock - and **written to flash**.

## What each needs checked

Every checkpoint passed `sim/fpu/regress.sh` (bit-exact x87 programs against the host,
FNSAVE images, transcendental failure lists identical to the original FPU, CPU+FPU
simulation with page faults and task switches) before it was built.

1. **A** - the FPU changes on real hardware:
   - Windows 95 boots and runs normally (desktop, Explorer, a DOS box).
   - Something x87-heavy: the 3D screen savers (Flower Box, Pipes), Doom / Quake if
     installed. They should look and run as before.
   - FXCH-heavy code is the only thing expected to be slower (FXCH +1 cycle).
2. **B** - the L2 cache: everything in A, plus whether Windows feels faster (window
   drags, opening folders, IE pages). The heartbeat's `rdlat%` column (busstat.py) should
   drop under Windows compared with A.
3. **C** - FPREM: the same as B. FPREM is used by the transcendentals (FSIN, FCOS, FPTAN
   reduce their argument with it) - the screen savers exercise it.

4. **D** - branch prediction (a CPU pipeline change, so the one most likely to break
   things): Windows boots and runs as with C, a DOS box, Wolf3D, the screen savers,
   network. Everything should feel a little faster (taken jumps / calls cost ~3 cycles less).
   Any new hang or crash points at patch 0021.

5. **E** - posted stores (the TLB reports a store done before the data cache took it):
   everything as with D. Most likely to show up in things that write memory and then do
   I/O right away: VGA drawing (wrong colours / planes), the SD card, the network, sound.
   It should feel faster again (stores, push/pop, calls, block copies).

6. **F** - the first checkpoint with our own CPU parts: the TLB / page walker and the L1 data
   cache (hw/rtl/cpu/), replacing ao486's. Everything as with E; most likely to show up in
   anything paging-heavy (Windows itself, DOS boxes, many programs open) or memory-heavy.
   2,380 LUTs smaller than E. Timing margin is thin (+0.014 ns).

7. **G** - all three memory-unit parts are ours (TLB, dcache, icache) and loads take a
   cycle less. Everything as with F; the icache is exercised by every program, the fast hit
   by every load. Self-modifying code (installers, some games' copy protection, DOS
   extenders) is the icache's special case.
   Validated on the board (screen savers, network, FTP, CrystalMark, TOPBENCH 119) and
   **written to flash** (17 Nov 2026), replacing D.

If a checkpoint misbehaves, the previous one isolates the change: A = the FPU RAMs,
B - A = the L2, C - B = FPREM, D - C = branch prediction, E - D = posted stores, F - E = our TLB + dcache (and the B7 I/O ordering fix), G - F = our icache + the fast hit.

8. **H2 no-FPU, snap13** (`build/checkpoints/H2_nofpu_WIN95_BOOTS.bit`, 18 Nov 2026) - **our own
   CPU core boots Windows 95**: unattended run, no keys; answers ping (TTL 128) and NetBIOS
   (machine name and the logged-on user's messenger name registered) steadily for minutes.
   Debug build (DEBUG_SNAP + UART_KBD), no FPU. The fixes that got it there: stack addresses
   masked to SP on 16-bit stacks (HIMEM / the real-mode loader), IRETD in real mode, and the
   486 double-fault rules (a fault while delivering INT n / a hardware interrupt is not #DF -
   Windows' ring-3 INT n through DPL 0 gates had become a protection error).
   Not yet seen on screen. Wolf3D in DOS still crashes on this build (jumps into data after
   its float setup - a no-FPU question, being checked with an FPU build).

9. **H + FPU** (`build/checkpoints/H_fpu_kbd.bit`, 18 Nov 2026) - our core **with the FPU**
   (L2_CACHE OWN_CORE UART_KBD, normal synthesis: 59,875 LUTs / 94%, WNS +0.003 ns). Unattended:
   Windows 95 boots (ping + NetBIOS with the logged-on user), and Wolf3D runs from the safe-mode
   DOS prompt (the heartbeat IP ranges over the game's code after the load; the no-FPU builds
   jump into data after Wolf3D's floating-point setup - Borland's emulator decides an FPU is
   there and its patched FPU instructions do nothing). **Validated on the board** (18 Nov 2026):
   3D screen savers, resolution changes, MS-DOS mode, a DOS game from a Windows DOS box (the
   display swaps to DOS and back). Open: an occasional sideways jitter at 640x480 that a mode
   change clears (also seen on earlier builds - monitor lock or scanout; VIDEO_DBG build pending).
   Not written to flash.
