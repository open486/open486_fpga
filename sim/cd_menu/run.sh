#!/bin/sh
# The CD-ROM disc menu's unit testbenches (iverilog): the hotkey filter, the menu logic, the overlay.
#   run.sh                      all three, with the RTL in hw/rtl/port
#   run.sh hotkey|menu|overlay [file.v]   one of them, optionally with another kbd_hotkey.v / cd_menu.v / osd_overlay.v
#                               (a mutant)
cd "$(dirname "$0")"; R=../../hw/rtl/port
mkdir -p build
one() {
    case "$1" in
    hotkey)  iverilog -g2012 -o build/$1$$.vvp tb_kbd_hotkey.v "${2:-$R/kbd_hotkey.v}" || exit 1 ;;
    menu)    iverilog -g2012 -o build/$1$$.vvp tb_cd_menu.v "${2:-$R/cd_menu.v}" || exit 1 ;;
    overlay) iverilog -g2012 -o build/$1$$.vvp tb_osd_overlay.v "${2:-$R/osd_overlay.v}" $R/osd_font.v || exit 1 ;;
    esac
    vvp -n build/$1$$.vvp | grep -E "FAIL|PASS|ERROR"; rm -f build/$1$$.vvp
}
if [ -n "$1" ]; then one "$1" "$2"; else one hotkey; one menu; one overlay; fi
