# USB gamepad (game port 201h + keys)

A low-speed USB gamepad plugged into **either USB port** (C3s4; C3s3: the mouse port only) works as a PC joystick on the
classic game port and, in a second mode, as keys. Added 23 Nov 2026 (task 35).

## The pad

Tested model: "SNES Gamepad", USB 0810:E501 (generic, low speed, 1.5 Mbit/s). HID report (8 bytes):

| byte | contents |
|---|---|
| 0 | report ID 1 |
| 1-2 | constant |
| 3 | X: 00 left, 7F centre, FF right |
| 4 | Y: 00 up, 7F centre, FF down |
| 5 | bit 4 X, bit 5 A, bit 6 B, bit 7 Y (low nibble constant 1) |
| 6 | bit 0 L, bit 1 R, bit 4 Select, bit 5 Start |
| 7 | vendor |

`usbh_host` decodes this layout as device type 3 (an HID interface that is not a boot keyboard / mouse):
`game_l/r/u/d`, A B X Y, Select, Start, and `game_lb` / `game_rb` from byte 6 bits 0 / 1. Only low-speed pads with
this kind of report work: no Xbox / PlayStation pads (full speed, own protocols).

## Modes (toggle: hold Select, press Start)

**Joystick mode** (after reset):
- game port 201h (`hw/rtl/port/gameport.v`): d-pad = joystick A's X / Y, A B X Y = buttons 1-4
  (bits 4-7, 0 = pressed). A write to 201h fires the one-shots; an axis bit stays 1 for 24 us (left / up),
  574 us (centred) or 1124 us (right / down) - the standard 0 / 50 / 100 kOhm times. Joystick B, and
  joystick A while no pad is plugged in (or in keyboard mode), read as not connected (their bits stay 1).
- keys: Start Enter, Select Esc, L Page Up, R Page Down.

**Keyboard mode** (for games with key setup, e.g. Mortal Kombat 2's six buttons):
- d-pad arrows; X `A`, Y `S`, L `D` (top row); A `Z`, B `X`, R `C` (bottom row); Start Enter, Select Esc.
- the game port shows no joystick.

Select is a shift: its Esc goes out when it is released without Start pressed meanwhile; Start with Select
held toggles the mode and sends nothing. The keys are made in `usb_keyboard.v` (a wanted-state vector per
key slot, diffed against what was sent; set 2 make / break through the same path as the USB keyboard, only
between keyboard reports, no typematic repeat). Each mode's keys have their own slots, so a mode switch
releases the old mode's held keys.

## LEDs and diagnostics (C3s4)

LD4 (port 1, JD1/2) and LD5 (port 2, JD3/4) light while their port has a recognised device (keyboard, mouse or pad).
I/O 204h-207h (read with DEBUG: `i 204` ... `i 207`):

| port | contents |
|---|---|
| 204h | port 2 (JD3/4): times a recognised device was lost (unplugged, or it stopped answering and was enumerated again; wraps) |
| 205h | bits 1-0 port 1 type, 3-2 port 2 type (0 none, 1 keyboard, 2 mouse, 3 gamepad), 4 port 2 error (unsupported device, a full-speed device, or a failed request waiting to retry), 5 port 2 device attached |
| 206h / 207h | port 2's host state (`usbh_enum.v` diag, sampled): 206h bits 5-0 transmission errors (wraps at 63), bits 7-6 + 207h bit 0 the last transaction's result (0 ACK, 1 NAK, 2 STALL, 3 data, 4 no answer, 5 bad packet); 207h bits 5-1 the state (0 DET, 1 FS, 2 RST, 3 RWAIT, 4 DEV8, 5 ADDR, 6 AWAIT, 8 CFG, 9 SETCFG, 10 PROTO, 11 IDLE, 12 RUN, 13 LEDS, 14 UNSUP, 15 RETRY) |

Simulation of the real pad on the wire: `sim/gameport/tb_usb_pad.v` (the pad's captured descriptors and reports,
DATA0 / DATA1 toggles, through usb_mouse): enumerates as a gamepad and the pad bits follow (passes, 23 Nov 2026 -
while C3s3 on the board read FF at 201h with the pad on the mouse port; C3s4's diagnostics are for that).

## The 201h fix (C3s5)

On C3s3 / C3s4 the pad was detected (C3s4: LD1 on, Start -> Enter) but DEBUG `i 201` read FF: core 2's I/O unit
(`hw/rtl/cpu/core/cpu_io.v`) answers a list of unused port ranges itself with FF and never issues the access,
and 1F8h-21Fh was on it. Since C3s5 200h-207h reach the bus. SoC check: `sim/gameport/rom/gp_io.S` (sim/pc_soc:
201h reads F0 idle, FF after a write with no stick; 205h the diagnostics, 00).

## Whole reports only

The pad bits change only when a whole 8-byte report has arrived with a good CRC16 and the expected DATA0 / DATA1
toggle, so a held direction never drops out between reports (a dropout would become an arrow break + make on
the PS/2 link). `sim/gameport/tb_usb_pad.v` fails if a held pad bit changes between polls.

## Windows 95 / DOS

DOS games read 201h directly (most calibrate at start-up). Windows 95: Control Panel -> Add New Hardware ->
"Gameport Joystick", then Control Panel -> Joysticks: "2-axis, 4-button joystick", calibrate.

## Test

`sim/gameport/tb_gameport.v` (iverilog; command in the file): axis times, buttons, absent sticks, every key
in both modes, the toggle with no Esc / Enter leak, a held d-pad direction released by a mode switch.
