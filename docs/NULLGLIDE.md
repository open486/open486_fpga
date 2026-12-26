# nullglide: how fast could any Voodoo be on this CPU?

`tools/nullglide/glide2x.dll` replaces 3dfx's `glide2x.dll`. It accepts everything a game draws and draws nothing, so a
timedemo shows what the CPU allows: the ceiling for a Voodoo card behind the PCI bridge (docs/PCI_EXPANSION.md) or for an
FPGA copy of one. Status: its own test passes under Wine (`make test`); not run with a game or on the board yet.

Two modes, chosen by the environment variable `NULLGLIDE`:

| Mode | What it does | What the frame rate means |
|---|---|---|
| `1` (default) | per triangle, the CPU work Glide does for a Voodoo 1 (sort, area, culling, gradients, register writes into memory); copies textures | the realistic ceiling |
| `0` | counts triangles | the absolute ceiling, no setup work at all |

The setup code follows the released Glide 2 source (`gxdraw.c`, `_trisetup`), in C; 3dfx's assembler may be somewhat faster.

## Quake II demo on the board (Windows 95 OSR2)

The demo (`q2-314-demo-x86.exe`) has 3dfx's MiniGL, `3dfxgl.dll`, which calls `glide2x.dll`. So everything above Glide is
3dfx's real code. It should need neither a Voodoo nor a 3dfx driver.

1. `make -C tools/nullglide && tools/nullglide/mkiso.sh q2-314-demo-x86.exe` -> `tools/nullglide/build/q2null.iso`. Copy it to the
   card's CDROMS partition (docs/CDROM_SETUP.md) and choose the disc with Ctrl+Alt+Scroll Lock.
2. Set the desktop to 16-bit colour. On the CD run `INSTALL`; it copies to `C:\Q2NULL`.
3. In `C:\Q2NULL` run `Q2BENCH` and leave keyboard and mouse alone: the software renderer in a window, then `NULLGLIDE=1`, then
   `0` (no picture). It ends each run after two rounds of the demo (or 20 minutes) and opens `RESULT.TXT` in Notepad: Quake II's
   own fps lines, then NULLGLID.TXT's blocks. Do not use Alt-F4: it destroys only the game's window, and the game runs on
   and draws on the desktop. `make benchtest` checks Q2BENCH with a stand-in for the game.

GLQuake: copy the demo's `3dfxgl.dll` into the Quake folder **as `opengl32.dll`**, plus our `glide2x.dll`, then
`glquake -nosound -condebug +timedemo demo1`. GLQuake's own result is in `id1\qconsole.log`. (The `opengl32.dll` that came with
early GLQuake has Glide built in and does not use ours.)

## Reading NULLGLID.TXT

One block per run of at least 50 frames; a pause of 2 s (loading) starts a new one. Per frame: triangles, register writes,
texture bytes, pixels, and

- **CPU:** the measured time.
- **link (estimate):** every register write as its own 8-byte packet over the 50 MHz link (docs/LINK_TEST.md), without bursts.
- **Voodoo 1 fill (estimate):** the pixels at 45 Mpixel/s, hidden ones included.

A real card works while the CPU prepares the next triangles, so a frame takes at least the largest of the three and at most about
their sum. If the CPU time dominates, a faster card changes nothing.
