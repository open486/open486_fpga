# pc_xdc_files <constraints dir> <DEFINES list> <ddr3_lite 0/1>: the board constraint files build_pc.tcl reads, in order.
# Plain Tcl (no Vivado commands), so sim/xdc_pins/check_pins.sh can run it under tclsh.
#   EXTBOARD   the VGA + USB + SD extension board on JB + JC + JD (arty_extboard.xdc) in place of the Pmod VGA on JB + JC
#              (arty_vga.xdc) and the Pmod MicroSD on JA (arty_sd.xdc); USB (arty_usb.xdc) is the same on both
#   AUDIO_I2S  the Sound Blaster on an I2S DAC (Pmod I2S2): on JA with EXTBOARD (arty_audio_i2s_ja.xdc), else on JD7-10
#              (arty_audio_i2s_jd.xdc); without it (or with AUDIO_SD) the sigma-delta on the shield header (arty_audio_sd.xdc)
#   I2S_XSMT   (with AUDIO_I2S + EXTBOARD) a PCM5102A DAC board on JA: its XSMT (soft mute) on JA10, driven high
#              (arty_audio_i2s_xsmt.xdc). Not with a Pmod I2S2: JA10 is its ADC's SDOUT
proc pc_xdc_files {cdir defl ddr3_lite} {
    set ext [expr {[lsearch -exact $defl EXTBOARD] >= 0}]
    set i2s [expr {[lsearch -exact $defl AUDIO_I2S] >= 0}]
    if {$i2s && [lsearch -exact $defl AUDIO_SD] >= 0} { error "DEFINES: AUDIO_I2S or AUDIO_SD, not both" }
    set f [list arty_base.xdc]
    if {$ddr3_lite} { lappend f arty_ddr3.xdc litedram_core.xdc }
    if {$ext} { lappend f arty_extboard.xdc } else { lappend f arty_vga.xdc arty_sd.xdc }
    lappend f arty_usb.xdc arty_eth.xdc arty_audio.xdc
    if {!$i2s} { lappend f arty_audio_sd.xdc } elseif {$ext} { lappend f arty_audio_i2s_ja.xdc } else { lappend f arty_audio_i2s_jd.xdc }
    if {[lsearch -exact $defl I2S_XSMT] >= 0} {
        if {!$i2s || !$ext} { error "DEFINES: I2S_XSMT needs AUDIO_I2S and EXTBOARD" }
        lappend f arty_audio_i2s_xsmt.xdc
    }
    set r {}
    foreach x $f { lappend r [file join $cdir $x] }
    return $r
}
