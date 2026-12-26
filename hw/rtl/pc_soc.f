# pc_soc sources (paths from the repository root), one per line; '#' starts a comment.
# Read by hw/scripts/build_pc.tcl (+ arty_pc_top.v) and by the whole-SoC simulations (sim/common/pc_soc.mk).
# Include directories: hw/rtl/fpu, hw/rtl/cpu/core2, hw/rtl/cpu/core3.

hw/rtl/top/pc_soc.v

# CPU (core 2) and FPU
hw/rtl/cpu/core2/cpu_core2.v
hw/rtl/cpu/core3/cpu_core3.v          # core 3 (`define CORE3 selects it - docs/CORE3_PIPELINE.md)
hw/rtl/cpu/core3/c3_fetch.v
hw/rtl/cpu/core3/c3_decode.v
hw/rtl/cpu/core3/c3_regs.v
hw/rtl/cpu/core3/c3_agu.v
hw/rtl/cpu/core3/c3_dmem.v
hw/rtl/cpu/core3/c3_exec.v
hw/rtl/cpu/core3/c3_commit.v
hw/rtl/cpu/core3/c3_mem.v
hw/rtl/cpu/core3/c3_icache.v
hw/rtl/cpu/core3/c3_alu.v
hw/rtl/cpu/core3/c3_slowalu.v
hw/rtl/cpu/core3/c3_slow.v
hw/rtl/cpu/core3/c3_urom.v
hw/rtl/cpu/core3/c3_fpu.v
hw/rtl/cpu/core3/c3_cross.v          # core 3 <-> system clock crossing (step 6)
hw/rtl/cpu/core3/c3_why.v            # core 3: a reason for every cycle, for the profiler (PROFILE_WHY)
hw/rtl/cpu/core3/c3_dbg.v            # core 3: the debug snapshot record (DEBUG_SNAP)
hw/rtl/cpu/core3/c3_dbgx.v           # core 3: the debug snapshot clock crossing (CORE3 + DEBUG_SNAP)
hw/rtl/cpu/core/cpu_alu.v
hw/rtl/cpu/core/cpu_decode.v
hw/rtl/cpu/core/cpu_muldiv.v
hw/rtl/cpu/core/cpu_io.v
hw/rtl/cpu/cpu_memory.v
hw/rtl/cpu/cpu_mpipe.v
hw/rtl/cpu/cpu_tlb.v
hw/rtl/cpu/cpu_icache.v
hw/rtl/cpu/cpu_dcache.v
hw/rtl/fpu/fpu.v
hw/rtl/fpu/fpu_arith.v
hw/rtl/fpu/fpu_fpipe.v
hw/rtl/fpu/fpu_decode.v
hw/rtl/fpu3/fpu3.v
hw/rtl/fpu3/fpu3_arith.v
hw/rtl/fpu3/fpu3n.v
hw/rtl/fpu3/fpu3n_ctl.v
hw/rtl/fpu3/fpu3n_rf.v
hw/rtl/fpu3/fpu3n_urom.v
hw/rtl/fpu3/fpu3n_ex.v
hw/rtl/fpu3/fpu3n_dp.v
hw/rtl/fpu3/fpu3n_mul.v
hw/rtl/fpu3/fpu3n_div.v

# memory system, boot
hw/rtl/port/async_fifo.v
hw/rtl/port/ddr3_bridge.v
hw/rtl/port/avm_dma_arb.v
hw/rtl/port/avm_slice2.v
hw/rtl/port/avm_cross.v              # core 3: device masters -> the memory system on clk_cpu (bus75)
hw/rtl/port/mem_map.v
hw/rtl/port/boot_loader.v
hw/rtl/port/boot_config.v
hw/rtl/port/flash_nv.v

# motherboard devices
hw/rtl/port/io8_adapter.v
hw/rtl/port/pc_peripherals.v
hw/rtl/port/pic8259.v
hw/rtl/port/pit8254.v
hw/rtl/port/kbc8042.v
hw/rtl/port/rtc146818.v
hw/rtl/port/dma8237.v
hw/rtl/port/avalon_wait1.v

# video
hw/rtl/port/vga_core.v
hw/rtl/port/vga_render.v
hw/rtl/port/vga_ports.v
hw/rtl/port/asvga.v
hw/rtl/port/svga_scanout.v
hw/rtl/port/blt2d.v

# disk, network, sound, input, debug
hw/rtl/port/ide_sd.v
hw/rtl/port/cd_menu.v                # the CD-ROM disc menu (hotkey, overlay)
hw/rtl/port/fdc.v                    # the floppy controller (define FDC)
hw/rtl/port/kbd_hotkey.v
hw/rtl/port/osd_overlay.v
hw/rtl/port/osd_font.v
hw/rtl/port/sd_host.v
hw/rtl/port/ne2000.v
hw/rtl/port/sb16.v
hw/rtl/port/opl3.v
hw/rtl/port/ps2_device.v
hw/rtl/port/usb_keyboard.v
hw/rtl/port/usb_mouse.v
hw/rtl/port/usb_ports.v
hw/rtl/port/gameport.v
hw/rtl/port/usbh_line.v
hw/rtl/port/usbh_xact.v
hw/rtl/port/usbh_enum.v
hw/rtl/port/usbh_host.v
hw/rtl/port/uart_tx.v
hw/rtl/port/uart_rx.v
hw/rtl/port/debug_monitor.v
hw/rtl/port/dbg_snap.v
hw/rtl/port/tf_report.v
