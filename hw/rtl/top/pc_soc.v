// The PC SoC: our CPU (core 2 + x87 FPU, hw/rtl/cpu), the memory map (mem_map) onto DDR3 (through the MIG app
// interface, with an L2 cache) and the VGA, the boot loader, the UART console, our VGA + SVGA scanout + 2D blitter,
// the motherboard chips (pc_peripherals: PIC, PIT, RTC / CMOS, 8042, DMA), the IDE hard disk on the SD card (ide_sd),
// Sound Blaster 16 + OPL3, NE2000, a game port, and USB keyboard / mouse / gamepad (usbh_host) behind the
// virtual PS/2 keyboard and mouse.
// At reset the boot loader copies the ROM image (BIOS to 0xF0000, VGA BIOS to 0xC0000),
// boot_config writes the CMOS image and the disk's IDENTIFY data, and then the CPU starts.
// Clock-agnostic: the board top supplies clocks and synchronized resets, so it simulates as-is.
//
// I/O map:
//   0x000-0x0FF  pc_peripherals (DMA, PIC, PIT, 8042, RTC, POST port 0x80, ...)
//   0x1CE-0x1CF  ASVGA (SVGA modes)
//   0x1F0-0x1F7  IDE primary channel (ide_sd), IRQ 14
//   0x201        game port;  0x220-0x22F Sound Blaster 16;  0x2A0-0x2BF blitter;  0x300-0x31F NE2000
//   0x3B0-0x3DF  VGA (vga_own)
//   0x3F6        IDE device control / alternate status (ide_sd)
//   0x8888       console: byte writes go to the UART (waitrequest back-pressures the CPU)
//   0x888C       test exit: data[7:0] = exit code (0 = pass)
//   0x888E       settings flash (flash_nv.v), word accesses
//   0x8890/8894  the hard disk's size and IDENTIFY from the BIOS, the card's size (ide_sd), dword accesses
//   0x8898/889C  the CD-ROM drive's extents, disc table and control from the BIOS (ide_sd), dword accesses
//   other        reads return all ones, writes are ignored
module pc_soc #(
    parameter ROM_INIT       = "",              // 96 KB: BIOS (-> 0xF0000) + VGA BIOS (-> 0xC0000), 32-bit words
    parameter CFG_INIT       = "",              // boot_config table (tools/mkbootcfg.py)
    parameter CLKS_PER_BIT   = 434,
    parameter BOOT_FLASH     = 0,               // 1: the BIOS comes from the SPI flash (spi_*), not ROM_INIT
    parameter CLK_HZ         = 50_000_000,      // the system clock (clk): every peripheral that counts time in clocks
    parameter HB_CYCLES      = 50000000,        // debug_monitor hang-locator period
    parameter APP_ADDR_WIDTH = 28
)(
    input               clk,                    // system clock
    input               rst_n,                  // synchronous to clk; release only once DDR3 is calibrated
    input               clk_cpu,                // CORE3: the CPU's own clock (75 MHz on the board; c3_cross crosses to clk)
    input               clk_fpu,                // CORE3: the x87 FPU's own clock (c3_fpu, core 3 step 5)
    input               clk_vga,                // pixel clock (~25 MHz)
    input               rst_vga_n,              // synchronous to clk_vga

    output              uart_tx,
    input               uart_rx,                // UART_KBD: received bytes are set-2 scan codes for the keyboard
    output reg          done,
    output reg  [7:0]   exit_code,
    output              cpu_activity,           // toggles on every memory request
    output reg          sys_reset_req,          // 8042 / port 0x92 reset: the board resets everything (like BTN0)
    input       [31:0]  rst_cause,              // diagnostics: why the board last reset (arty_pc_top; blitter reg 7)
    input               wc_disable,             // DDR3 bridge write combining off (clk domain)
    input               io_trace,               // debug: log every I/O access on the UART (clk domain)
    input               snap_trigger,           // debug: CPU registers + stack on the UART (rising edge, clk domain)

    // SPI configuration flash: the boot loader (BOOT_FLASH = 1) before the CPU runs, then the settings flash
    output              spi_cs_n,
    output              spi_sck,
    output              spi_mosi,
    input               spi_miso,

    output              vga_hs,
    output              vga_vs,
    output              vga_blank_n,
    output      [7:0]   vga_r,
    output      [7:0]   vga_g,
    output      [7:0]   vga_b,
    output      [1:0]   vga_clock_select,       // VGA misc output bits 3:2: 0 = 25.175 MHz, 1 = 28.322 MHz
    input               clk_svga,               // SVGA pixel clock, as chosen by svga_clock_select
    input               rst_svga_n,             // synchronous to clk_svga
    output      [1:0]   svga_clock_select,      // 0 = 25.175 MHz, 1 = 40 MHz, 2 = 65 MHz (clk domain)

    // USB keyboard (low speed): ~12 MHz clock and its synchronous reset
    input               usb_clk,
    input               usb_rst_n,
    inout               usb_dp,
    inout               usb_dm,
    output      [1:0]   usb_dev_type,           // usb_clk domain: 0 none, 1 keyboard, 2 mouse, 3 gamepad
    inout               usb2_dp,                // second port (either port takes a keyboard, mouse or pad)
    inout               usb2_dm,
    output      [1:0]   usb2_dev_type,          // usb_clk domain

    // Ethernet: the on-board PHY's MII (NE2000-compatible card, ne2000.v)
    input               eth_tx_clk,
    output              eth_tx_en,
    output      [3:0]   eth_txd,
    input               eth_rx_clk,
    input               eth_rx_dv,
    input               eth_rx_er,
    input       [3:0]   eth_rxd,

    // audio: sigma-delta bit streams (Sound Blaster), to an RC low-pass filter each
    output              audio_l,
    output              audio_r,
    output      [15:0]  audio_pcm_l,            // the same mix as 16-bit samples (clk domain), for an I2S DAC
    output      [15:0]  audio_pcm_r,
    input               sb_test_tone,           // diagnostics (clk domain)
    output              sb_led_active,
    output              sb_led_signal,
    // status LEDs (clk domain): IDE data port reads / writes (pulses), the display in text mode
    output              disk_rd,
    output              disk_wr,
    output              text_mode,

    // SD card, 4-bit SD bus mode
    output              sd_clk,
    inout               sd_cmd,
    inout       [3:0]   sd_dat,

    // MIG 7-series native app interface (ui_clk domain)
    input               ui_clk,
    input               ui_rst,
    output      [APP_ADDR_WIDTH-1:0] app_addr,
    output      [2:0]   app_cmd,
    output              app_en,
    input               app_rdy,
    output      [127:0] app_wdf_data,
    output      [15:0]  app_wdf_mask,
    output              app_wdf_wren,
    output              app_wdf_end,
    input               app_wdf_rdy,
    input       [127:0] app_rd_data,
    input               app_rd_data_valid
);

// ---------------------------------------------------------------- boot loader
wire [31:0] bl_address, bl_writedata;
wire [3:0]  bl_byteenable;
wire [2:0]  bl_burstcount;
wire        bl_write, bl_done;
wire        mem_waitrequest_i;
wire        bl_waitrequest;                     // core 2: the DDR3 bridge's; CORE3: the VGA / boot loader crossing's
wire        xg_pend;                            // CORE3: boot loader writes still on their way to the bridge

// The SPI pins: the boot loader's until it is done, then the settings flash controller's (flash_nv.v, I/O decode
// below; it also holds the boot loader back while the flash is still erasing after a reset). Each idles with cs_n
// high and SCK low while the other one runs.
wire bl_cs_n, bl_sck, bl_mosi, nv_cs_n, nv_sck, nv_mosi, nv_idle_ok;
reg  bl_rst_n;
always @(posedge clk) bl_rst_n <= rst_n && nv_idle_ok;
assign spi_cs_n = bl_cs_n && nv_cs_n;
assign spi_sck  = bl_sck || nv_sck;
assign spi_mosi = nv_cs_n ? bl_mosi : nv_mosi;

boot_loader #(.FLASH(BOOT_FLASH), .ROM_INIT(BOOT_FLASH ? "" : ROM_INIT)) loader (
    .clk        (clk),
    .rst_n      (bl_rst_n),
    .spi_cs_n   (bl_cs_n),
    .spi_sck    (bl_sck),
    .spi_mosi   (bl_mosi),
    .spi_miso   (spi_miso),
    .address    (bl_address),
    .byteenable (bl_byteenable),
    .write      (bl_write),
    .writedata  (bl_writedata),
    .burstcount (bl_burstcount),
    .waitrequest(bl_waitrequest),
    .done       (bl_done)
);

// ---------------------------------------------------------------- boot configuration
wire [7:0]  cfg_dev;
wire [15:0] cfg_addr;
wire [31:0] cfg_data;
wire        cfg_write, cfg_done;

// cfg_warm: the first configuration after power-up / bitstream load is done. Not cleared by any reset (its FPGA
// initial value is the "power-up" state): later system resets (8042 / port 92h, triple fault, BTN0) keep the RTC's
// time and CMOS - the BIOS settings block (CMOS 40h-4Fh) survives a restart, as with a battery-backed clock.
reg cfg_warm = 1'b0;
always @(posedge clk) if (rst_n && cfg_done) cfg_warm <= 1'b1;
boot_config #(.CFG_INIT(CFG_INIT)) config_inst (
    .clk      (clk),
    .rst_n    (rst_n),
    .start    (bl_done),
    .cfg_dev  (cfg_dev),
    .cfg_addr (cfg_addr),
    .cfg_data (cfg_data),
    .cfg_write(cfg_write),
    .done     (cfg_done)
);

// The CPU and the memory map run once the ROM is in place and the devices are configured.
// The 8042 / port 0x92 reset command resets the CPU here at once
// (pulse stretched to 16 cycles) and asks the board for a full system reset through
// sys_reset_req, as a real reset line would: the devices, the VGA / ASVGA state and the
// BIOS image are all restored.
// A triple fault (the CPU's shutdown state) resets the board too, as a PC chipset does:
// Windows 95 restarts the machine with a deliberate triple fault.
wire      cpu_reset_req;
wire      cpu_shutdown;
wire      fpu_irq13;                             // x87 error, CR0.NE = 0 (FERR# -> IRQ 13)
wire [31:0] cpu_linear_ip;                      // diagnostics: CS base + EIP
wire        cpu_user;                           // diagnostics: the code segment has DPL 3
wire [255:0] cpu_regs;                          // diagnostics: { edi, esi, ebp, esp, ebx, edx, ecx, eax }
wire [2559:0] cpu_extra;                         // diagnostics: our core's branch trail (DEBUG_SNAP), else 0
wire [31:0] cpu_ss_base, cpu_cr3;
wire [15:0] cpu_cs;
wire        cpu_pg;
wire      tf_done;                               // TF_LOG: the fault log is out on the UART (else 1)
always @(posedge clk) sys_reset_req <= rst_n && (cpu_reset_req || (cpu_shutdown && tf_done));
reg [4:0] kbc_rst_cnt;
always @(posedge clk)
    if (!rst_n)              kbc_rst_cnt <= 5'd0;
    else if (cpu_reset_req)  kbc_rst_cnt <= 5'd16;
    else if (kbc_rst_cnt != 0) kbc_rst_cnt <= kbc_rst_cnt - 5'd1;

// (core 3: the boot loader's writes cross to the DDR3 bridge on clk_cpu - xvga - and are all in before the CPU starts)
reg bl_in;
always @(posedge clk) bl_in <= rst_n && (bl_in || (bl_done && !xg_pend));
reg cpu_rst_n;
always @(posedge clk) cpu_rst_n <= rst_n && bl_done && (bl_in || !xg_pend) && cfg_done && (kbc_rst_cnt == 5'd0);

// ---------------------------------------------------------------- CPU
wire       irq_do, irq_done;
wire [7:0] irq_vector;
wire [31:0] avm_address, avm_writedata, avm_readdata;
wire [3:0]  avm_byteenable;
wire [2:0]  avm_burstcount;
wire        avm_write, avm_read, avm_waitrequest, avm_readdatavalid;

wire [15:0] io_address;
wire [3:0]  io_byteenable;
wire        io_read, io_write;
wire [31:0] io_writedata;
wire [31:0] io_readdata;
wire        io_readdatavalid;
wire        io_waitrequest;

wire cpu_if;
// IRQ_DBG: running counts (units of 65536 cycles) of cycles with IF set, with the PIC asking
// (interrupt_do), and with both - an interrupt due but not taken - for the heartbeat
reg [31:0] iq_if, iq_req, iq_both;
always @(posedge clk) begin
    if (!rst_n) begin iq_if <= 32'd0; iq_req <= 32'd0; iq_both <= 32'd0; end
    else begin
        if (cpu_if)           iq_if   <= iq_if + 32'd1;
        if (irq_do)           iq_req  <= iq_req + 32'd1;
        if (cpu_if && irq_do) iq_both <= iq_both + 32'd1;
    end
end
// mem_map's device port (A0000-BFFFF; with core 3 also the blitter's register page E0FFFxxx) and our VGA's CPU port
wire [31:0] mv_address, mv_writedata, mv_readdata;
wire [3:0]  mv_byteenable;
wire [2:0]  mv_burstcount;
wire        mv_read, mv_write, mv_waitrequest, mv_readdatavalid;
wire [31:0] vm_address, vm_writedata, vm_readdata;
wire [3:0]  vm_byteenable;
wire [2:0]  vm_burstcount;
wire        vm_read, vm_write, vm_waitrequest, vm_readdatavalid;
// core 3: the device window's system side (c3_cross -> the cursor's registers, our VGA)
wire [31:0] pw_address, pw_writedata, pw_readdata;
wire [3:0]  pw_byteenable;
wire [2:0]  pw_burstcount;
wire        pw_read, pw_write, pw_waitrequest, pw_readdatavalid;
`ifdef CORE3
// Core 3 runs on clk_cpu, and with it (bus75, docs/CORE3_BUILD.md "Memory system at 75 MHz") the memory system - the
// CPU / DMA arbiter, mem_map, the VGA memory mux, the DDR3 bridge with its L2 -, the PIC and the 2D blitter. c3_cross
// (hw/rtl/cpu/core3/c3_cross.v) carries to the system clock, in one ordered channel, mem_map's device port (the VGA
// window A0000-BFFFF, the hardware cursor's registers) and the CPU's I/O accesses to every port but the PIC's and the
// blitter's, and gives the CPU domain its reset (c_rst_n). The devices' bus masters (ISA DMA, debug snapshot) reach
// the arbiter through avm_cross (below); the device IRQ lines through 2-flop synchronizers. avm_* here: the CPU's
// memory master (clk_cpu); io_*: c3_cross's system side (clk); irq_* (clk): the CPU-side PIC's handshake seen from
// clk, for the debug monitor only.
wire rst_n_c;                                   // rst_n (system reset) on clk_cpu: asynchronous assert, synchronous release
(* ASYNC_REG = "TRUE" *) reg [2:0] rsc;
always @(posedge clk_cpu or negedge rst_n)
    if (!rst_n) rsc <= 3'b000;
    else        rsc <= { rsc[1:0], 1'b1 };
assign rst_n_c = rsc[2];
wire [15:0] c_io_address;
wire [3:0]  c_io_byteenable;
wire        c_io_read, c_io_write, c_io_waitrequest, c_io_readdatavalid;
wire [31:0] c_io_writedata, c_io_readdata;
wire        c_int_do, c_int_done;
wire [7:0]  c_int_vec;
wire        c_rst_n;
// I/O on clk_cpu: the PIC (20h-23h, A0h-A3h dwords) and the blitter (2A0h-2BFh); everything else through c3_cross
wire        l_blt;                              // the blitter's port decode (blt2d's sel)
`include "c3_sysclk.vh"                        // SYS1CLK (also below)
`ifdef SYS1CLK
wire        l_pic = 1'b0;                       // (one clock: the PIC is in pc_peripherals)
`else
wire        l_pic = c_io_address == 16'h0020 || c_io_address == 16'h00A0;
`endif
wire        l_sel = l_pic || l_blt;
wire        x_io_waitrequest, x_io_readdatavalid;
wire [31:0] x_io_readdata;
wire        lio_waitrequest, lio_readdatavalid;
wire [31:0] lio_readdata;
reg         bio_readdatavalid;
reg  [31:0] bio_readdata;
assign c_io_waitrequest   = l_pic ? lio_waitrequest : l_blt ? 1'b0 : x_io_waitrequest;
assign c_io_readdatavalid = x_io_readdatavalid | lio_readdatavalid | bio_readdatavalid;
`ifdef C3_REPLAY
// (sim only: sim/pc_soc DIFF_REP) every I/O read returns the value core 2 read in the record, in order (the testbench
// keeps the next one here); the devices still see the access
reg  [31:0] rp_io_d;                            // (no initial value: the testbench's is set at time 0)
assign c_io_readdata      = rp_io_d;
`else
assign c_io_readdata      = lio_readdatavalid ? lio_readdata : bio_readdatavalid ? bio_readdata : x_io_readdata;
`endif
wire        c_shutdown, c_fpu_irq13, c_if, c_user, c_pg;
wire [31:0] c_linear_ip, c_ss_base, c_cr3;
`ifdef PROFILE_WHY
wire [4:0]  c_why;
`endif
wire [255:0] c_regs;
wire [15:0] c_cs;
wire [2559:0] c_extra;                          // (DEBUG_SNAP: c3_dbg's record, clk_cpu; else 0)
`ifdef DEBUG_SNAP
reg  [63:0]  dbg_cfg;                           // (c3_dbg's run-time freeze rule: set from the UART, below)
wire [10:0]  snap_tr_ra, snap_tr_wp;
wire [107:0] snap_tr_q;
`endif
wire         ln_v, ln_own;                       // (line) the L2 / DDR3 line of a 4-dword read, all at once (ddr3_bridge -> c3_mem)
wire [127:0] ln_d;
reg          sn_v;                              // (snoop) a DMA write went to memory (below)
reg  [31:0]  sn_a;
wire         sn_busy;
cpu_core3 cpu (          // the 8-stage core: hw/rtl/cpu/core3/ (docs/CORE3_PIPELINE.md), same ports and hooks as core 2
    .clk                    (clk_cpu),
    .clk_fpu                (clk_fpu),          // (step 5) the x87 FPU's domain (c3_fpu's async FIFOs to clk_cpu)
    .rst_n                  (c_rst_n),
    .interrupt_do           (c_int_do),
    .interrupt_vector       (c_int_vec),
    .interrupt_done         (c_int_done),
    .shutdown               (c_shutdown),
    .fpu_irq13              (c_fpu_irq13),
`ifdef PROFILE_WHY
    .dbg_why                (c_why),            // (PROFILE_WHY: SYS1CLK - clk is clk_cpu, no crossing)
`endif
    .dbg_linear_ip          (c_linear_ip),
    .dbg_user               (c_user),
    .dbg_regs               (c_regs),
    .dbg_extra              (c_extra),
    .dbg_if                 (c_if),
    .dbg_ss_base            (c_ss_base),
    .dbg_cs                 (c_cs),
    .dbg_cr3                (c_cr3),
    .dbg_cr0_pg             (c_pg),
    .avm_address            (avm_address),
    .avm_writedata          (avm_writedata),
    .avm_byteenable         (avm_byteenable),
    .avm_burstcount         (avm_burstcount),
    .avm_write              (avm_write),
    .avm_read               (avm_read),
    .avm_waitrequest        (avm_waitrequest),
    .avm_readdatavalid      (avm_readdatavalid),
    .avm_readdata           (avm_readdata),
    // whole-line reads off (23 Dec 2026): builds with them showed blue screens / misread files at start-up on the board,
    // cause not found (KNOWN_ISSUES.md). On: (ln_v && ln_own)
    .avm_line_v             (1'b0),
    .avm_line               (ln_d),
    .snp_v                  (sn_v),
    .snp_a                  (sn_a),
    .snp_busy               (sn_busy),
    .avalon_io_address      (c_io_address),
    .avalon_io_byteenable   (c_io_byteenable),
    .avalon_io_read         (c_io_read),
    .avalon_io_readdatavalid(c_io_readdatavalid),
    .avalon_io_readdata     (c_io_readdata),
    .avalon_io_write        (c_io_write),
    .avalon_io_writedata    (c_io_writedata),
    .avalon_io_waitrequest  (c_io_waitrequest)
`ifdef DEBUG_SNAP
    ,
    .dbg_cfg                (dbg_cfg),          // the run-time freeze rule (UART_KBD escape, below)
    .dbg_tr_clk             (clk),              // the commit trail, read by dbg_snap
    .dbg_tr_ra              (snap_tr_ra),
    .dbg_tr_q               (snap_tr_q),
    .dbg_tr_wp              (snap_tr_wp)
`endif
);
`include "c3_sysclk.vh"                        // SYS1CLK: SYS75 / SYS80 / SYS85 / SYS90 / SYS95 / SYS100
`ifdef SYS1CLK
// SYS75: the devices run on clk_cpu too (clk is clk_cpu): no crossing - the CPU's I/O (but the PIC's and the
// blitter's ports) and mem_map's device port go straight to the system side, as on core 2
assign c_rst_n            = cpu_rst_n;
assign io_address         = c_io_address;
assign io_byteenable      = c_io_byteenable;
assign io_read            = c_io_read  && !l_sel;
assign io_write           = c_io_write && !l_sel;
assign io_writedata       = c_io_writedata;
assign x_io_waitrequest   = io_waitrequest;
assign x_io_readdatavalid = io_readdatavalid;
assign x_io_readdata      = io_readdata;
assign pw_address         = mv_address;
assign pw_writedata       = mv_writedata;
assign pw_byteenable      = mv_byteenable;
assign pw_burstcount      = mv_burstcount;
assign pw_read            = mv_read;
assign pw_write           = mv_write;
assign mv_waitrequest     = pw_waitrequest;
assign mv_readdatavalid   = pw_readdatavalid;
assign mv_readdata        = pw_readdata;
`else
c3_cross xcross (
    .clk_cpu(clk_cpu), .c_rst_n(c_rst_n),
    .c_address(mv_address), .c_writedata(mv_writedata), .c_byteenable(mv_byteenable), .c_burstcount(mv_burstcount),
    .c_write(mv_write), .c_read(mv_read), .c_waitrequest(mv_waitrequest), .c_readdatavalid(mv_readdatavalid),
    .c_readdata(mv_readdata),
    .c_io_address(c_io_address), .c_io_byteenable(c_io_byteenable), .c_io_read(c_io_read && !l_sel),
    .c_io_write(c_io_write && !l_sel), .c_io_writedata(c_io_writedata), .c_io_waitrequest(x_io_waitrequest),
    .c_io_readdatavalid(x_io_readdatavalid), .c_io_readdata(x_io_readdata),
    .clk(clk), .s_rst_n(cpu_rst_n),
    .avm_address(pw_address), .avm_writedata(pw_writedata), .avm_byteenable(pw_byteenable), .avm_burstcount(pw_burstcount),
    .avm_write(pw_write), .avm_read(pw_read), .avm_waitrequest(pw_waitrequest), .avm_readdatavalid(pw_readdatavalid),
    .avm_readdata(pw_readdata),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write), .io_writedata(io_writedata),
    .io_waitrequest(io_waitrequest), .io_readdatavalid(io_readdatavalid), .io_readdata(io_readdata)
);
`endif

wire [15:0] pp_irq_lines;
wire        pp_int_do;
wire [7:0]  pp_int_vec;
wire [47:0] cpic_state;
`ifdef SYS1CLK
// one clock: pc_peripherals' own PIC pair, its ports behind the one I/O adapter
assign lio_waitrequest = 1'b0; assign lio_readdatavalid = 1'b0; assign lio_readdata = 32'd0;
assign c_int_do = pp_int_do; assign c_int_vec = pp_int_vec; assign cpic_state = 48'd0;
`else
// ---- the PIC on clk_cpu: the CPU's interrupt handshake directly (as core 2's), its ports through an io8_adapter
wire [15:0] lp_address;
wire        lp_read, lp_write;
wire [7:0]  lp_writedata, lp_rd_m, lp_rd_s;
reg         lp_read_q;
always @(posedge clk_cpu) lp_read_q <= c_rst_n && lp_read;
wire        lp_rd = lp_read && !lp_read_q;      // the first cycle of a port read (io8_adapter holds it two)
wire        lp_m  = lp_address[15:1] == 15'h0010;     // 20h-21h
wire        lp_s  = lp_address[15:1] == 15'h0050;     // A0h-A1h
io8_adapter lio (
    .clk(clk_cpu), .rst_n(c_rst_n),
    .address(c_io_address), .byteenable(c_io_byteenable), .read(c_io_read && l_pic), .write(c_io_write && l_pic),
    .writedata(c_io_writedata), .waitrequest(lio_waitrequest), .readdatavalid(lio_readdatavalid), .readdata(lio_readdata),
    .p_address(lp_address), .p_read(lp_read), .p_write(lp_write), .p_writedata(lp_writedata),
    .p_readdata(lp_m ? lp_rd_m : lp_s ? lp_rd_s : 8'hFF)
);
// the device IRQ lines (clk, pc_peripherals: levels, held until serviced - the narrowest is the PIT's output, low
// for one 1.19 MHz tick) through 2-flop synchronizers; IRQ 13 (the x87, FERR#) is on clk_cpu already
// (some lines are combinational on clk - isr & imr, irq8 | irq16 -: one clk register first, so a glitch can not
// reach the synchronizer and look like an edge to the PIC)
`ifdef SYS1CLK
wire [15:0] x_irq2 = pp_irq_lines;              // (SYS75: same clock, straight in, as core 2's PIC)
`else
reg [15:0] irq_lines_q;
always @(posedge clk) irq_lines_q <= pp_irq_lines;
(* ASYNC_REG = "TRUE" *) reg [15:0] x_irq1, x_irq2;
always @(posedge clk_cpu) begin x_irq1 <= irq_lines_q; x_irq2 <= x_irq1; end
`endif
pic_pair cpic (
    .clk(clk_cpu), .rst_n(rst_n_c),             // (system reset, as pc_peripherals' PIC: a CPU-only reset keeps it)
    .m_a0(lp_address[0]), .m_wr(lp_write && lp_m), .m_rd(lp_rd && lp_m),
    .s_a0(lp_address[0]), .s_wr(lp_write && lp_s), .s_rd(lp_rd && lp_s),
    .wdata(lp_writedata), .m_rdata(lp_rd_m), .s_rdata(lp_rd_s),
    .irq({ x_irq2[15:14], c_fpu_irq13, x_irq2[12:0] }),
    .interrupt_do(c_int_do), .interrupt_vector(c_int_vec), .interrupt_done(c_int_done),
    .dbg_state(cpic_state)
);
`endif
// the handshake seen from clk (debug monitor: interrupt count / last vector; IRQ_DBG): a toggle per acknowledge, the
// vector sampled (stable from the acknowledge until the next request)
reg         ack_t;
reg  [7:0]  ack_v;
always @(posedge clk_cpu) if (!rst_n_c) ack_t <= 1'b0; else if (c_int_done) begin ack_t <= ~ack_t; ack_v <= c_int_vec; end
(* ASYNC_REG = "TRUE" *) reg [2:0] x_ack;
(* ASYNC_REG = "TRUE" *) reg [1:0] x_ido;
reg  [7:0]  x_ackv;
reg  [47:0] x_pst;
always @(posedge clk) begin
    x_ack <= { x_ack[1:0], ack_t }; x_ido <= { x_ido[0], c_int_do }; x_ackv <= ack_v; x_pst <= cpic_state;
end
`ifdef SYS1CLK
assign irq_do     = c_int_do;
assign irq_done   = c_int_done;
assign irq_vector = c_int_vec;
`else
assign irq_do     = x_ido[1];
assign irq_done   = x_ack[2] ^ x_ack[1];
assign irq_vector = x_ackv;
`endif
// levels into clk: two-flop synchronizers (the triple-fault reset request, IRQ 13, IF for IRQ_DBG's counters)
(* ASYNC_REG = "TRUE" *) reg [1:0] x_shut, x_irq13, x_if;
always @(posedge clk) begin
    x_shut <= { x_shut[0], c_shutdown }; x_irq13 <= { x_irq13[0], c_fpu_irq13 }; x_if <= { x_if[0], c_if };
end
`ifdef SYS1CLK
assign cpu_shutdown = c_shutdown;
assign fpu_irq13    = c_fpu_irq13;
assign cpu_if       = c_if;
`else
assign cpu_shutdown = x_shut[1];
assign fpu_irq13    = x_irq13[1];
assign cpu_if       = x_if[1];
`endif
// diagnostics (debug monitor, snapshot): sampled on clk, each bus may be caught mid-change (quasi-static use only)
reg  [31:0] x_lip, x_ssb, x_cr3;
reg  [255:0] x_regs;
reg  [15:0] x_cs;
reg         x_user, x_pg;
always @(posedge clk) begin
    x_lip <= c_linear_ip; x_ssb <= c_ss_base; x_cr3 <= c_cr3; x_regs <= c_regs; x_cs <= c_cs; x_user <= c_user; x_pg <= c_pg;
end
assign cpu_linear_ip = x_lip;
assign cpu_ss_base   = x_ssb;
assign cpu_cr3       = x_cr3;
assign cpu_regs      = x_regs;
assign cpu_cs        = x_cs;
assign cpu_user      = x_user;
assign cpu_pg        = x_pg;
`ifdef DEBUG_SNAP
// the debug snapshot's values: captured in one clk_cpu cycle on dbg_snap's request (c3_dbgx: toggle handshake)
localparam SNW = 2560 + 32 + 16 + 32 + 256 + 32 + 1;
wire [SNW-1:0] snap_sh;
wire        snap_cap_req, snap_cap_done, snap_frz;
c3_dbgx #(.W(SNW)) dbgx (
    .clk_cpu(clk_cpu), .c_rst_n(c_rst_n), .live({ c_extra, c_linear_ip, c_cs, c_ss_base, c_regs, c_cr3, c_pg }),
    .frz_live(c_extra[1280]), .clk(clk), .rst_n(cpu_rst_n), .cap_req(snap_cap_req), .cap_done(snap_cap_done),
    .shadow(snap_sh), .frz(snap_frz)
);
assign cpu_extra = snap_sh[SNW-1 -: 2560];
`else
assign cpu_extra = c_extra;
`endif
`else
cpu_core2 cpu (          // ours, staged + microcoded: hw/rtl/cpu/core2/ (with OWN_CORE's hooks)
    .clk                    (clk),
    .rst_n                  (cpu_rst_n),
    .interrupt_do           (irq_do),
    .interrupt_vector       (irq_vector),
    .interrupt_done         (irq_done),
    .shutdown               (cpu_shutdown),
    .fpu_irq13              (fpu_irq13),
    .dbg_linear_ip          (cpu_linear_ip),
    .dbg_user               (cpu_user),
    .dbg_regs               (cpu_regs),
    .dbg_extra              (cpu_extra),
    .dbg_if                 (cpu_if),
    .dbg_ss_base            (cpu_ss_base),
    .dbg_cs                 (cpu_cs),
    .dbg_cr3                (cpu_cr3),
    .dbg_cr0_pg             (cpu_pg),

    .avm_address            (avm_address),
    .avm_writedata          (avm_writedata),
    .avm_byteenable         (avm_byteenable),
    .avm_burstcount         (avm_burstcount),
    .avm_write              (avm_write),
    .avm_read               (avm_read),
    .avm_waitrequest        (avm_waitrequest),
    .avm_readdatavalid      (avm_readdatavalid),
    .avm_readdata           (avm_readdata),

    .avalon_io_address      (io_address),
    .avalon_io_byteenable   (io_byteenable),
    .avalon_io_read         (io_read),
    .avalon_io_readdatavalid(io_readdatavalid),
    .avalon_io_readdata     (io_readdata),
    .avalon_io_write        (io_write),
    .avalon_io_writedata    (io_writedata),
    .avalon_io_waitrequest  (io_waitrequest)
);
wire _unused_clk_cpu = &{ 1'b0, clk_cpu, clk_fpu, 1'b0 };
`endif

// ---------------------------------------------------------------- CPU / ISA DMA arbitration
wire [31:0] bm_address, bm_writedata, bm_readdata;
wire [3:0]  bm_byteenable;
wire [2:0]  bm_burstcount;
wire        bm_read, bm_write, bm_waitrequest, bm_readdatavalid;
wire [31:0] dma_avm_address;
wire        dma_avm_read, dma_avm_write, dma_avm_waitrequest, dma_avm_readdatavalid;
wire [7:0]  dma_avm_writedata, dma_avm_readdata;
wire [31:0] dw_avm_address;
wire        dw_avm_read, dw_avm_write, dw_avm_waitrequest, dw_avm_readdatavalid;
wire [15:0] dw_avm_writedata, dw_avm_readdata;

// debug snapshot (build option DEBUG_SNAP): CPU registers, stack and code on the UART (snap_trigger)
wire [31:0] dg_address, dg_readdata;
wire        dg_read, dg_waitrequest, dg_readdatavalid;
wire        snap_valid, snap_ready;
wire [7:0]  snap_data;
`ifdef DEBUG_SNAP
`ifdef CORE3
// core 3: the values captured by c3_dbgx (above), and the PIC's state (this clock) in dwords 21-23
wire [95:0] snap_pic;
wire [2559:0] snap_x = { cpu_extra[2559:768], snap_pic, cpu_extra[671:0] };
dbg_snap #(.HS(1), .TRAIL(1)) snap (
    .clk(clk), .rst_n(cpu_rst_n), .trigger(snap_trigger),
    .tr_ra(snap_tr_ra), .tr_q(snap_tr_q), .tr_wp(snap_tr_wp), .cfg(dbg_cfg),
    .cpu_ip(snap_sh[SNW-2561 -: 32]), .cpu_cs(snap_sh[SNW-2593 -: 16]), .cpu_ss_base(snap_sh[SNW-2609 -: 32]),
    .cpu_regs(snap_sh[SNW-2641 -: 256]), .cpu_cr3(snap_sh[32:1]), .cpu_pg(snap_sh[0]), .cpu_extra(snap_x),
    .cap_req(snap_cap_req), .cap_done(snap_cap_done), .frz(snap_frz),
    .avm_address(dg_address), .avm_read(dg_read), .avm_waitrequest(dg_waitrequest),
    .avm_readdatavalid(dg_readdatavalid), .avm_readdata(dg_readdata),
    .out_valid(snap_valid), .out_data(snap_data), .out_ready(snap_ready)
);
`else
dbg_snap snap (
    .clk(clk), .rst_n(cpu_rst_n), .trigger(snap_trigger),
    .cpu_ip(cpu_linear_ip), .cpu_cs(cpu_cs), .cpu_ss_base(cpu_ss_base), .cpu_regs(cpu_regs),
    .cpu_cr3(cpu_cr3), .cpu_pg(cpu_pg), .cpu_extra(cpu_extra), .cap_req(), .cap_done(1'b0), .frz(1'b0),
    .avm_address(dg_address), .avm_read(dg_read), .avm_waitrequest(dg_waitrequest),
    .avm_readdatavalid(dg_readdatavalid), .avm_readdata(dg_readdata),
    .out_valid(snap_valid), .out_data(snap_data), .out_ready(snap_ready)
);
`endif
assign tf_done = 1'b1;
`elsif TF_LOG
// triple-fault report: core 2's fault log on the UART before the board resets (hw/rtl/port/tf_report.v)
wire [22*32-1:0] tf_data;
genvar tfi;
generate for (tfi = 0; tfi < 22; tfi = tfi + 1) begin : g_tf
    assign tf_data[(21 - tfi)*32 +: 32] = cpu_extra[tfi*32 +: 32];     // dword 0 printed first
end endgenerate
tf_report #(.NW(22)) tfrep (
    .clk(clk), .rst_n(rst_n), .trigger(cpu_shutdown), .data(tf_data), .done(tf_done),
    .out_valid(snap_valid), .out_data(snap_data), .out_ready(snap_ready)
);
assign dg_read = 1'b0;
assign dg_address = 32'd0;
`else
assign dg_read = 1'b0;
assign dg_address = 32'd0;
assign snap_valid = 1'b0;
assign snap_data = 8'd0;
assign tf_done = 1'b1;
`endif

// ---------------------------------------------------------------- 2D blitter (docs/ACCEL_2D.md)
// Core 2: on clk. Core 3 (bus75): on clk_cpu - its I/O ports (2A0h-2BFh) on the CPU's I/O master directly, its
// memory-mapped registers from the arbiter's output, its master into the arbiter (through dslice's peer bslice).
wire [31:0] bt_address, bt_writedata, blt_rd;
wire [3:0]  bt_byteenable;
wire [2:0]  bt_burstcount;
wire        bt_read, bt_write, bt_waitrequest, bt_readdatavalid, blt_busy;
// the bus the memory-mapped blitter registers are taken from (mq_*: the arbiter's output, in front of mem_map, on
// the arbiter's clock) and mem_map's master port behind them (pb_*)
wire [31:0] mq_address, mq_writedata, mq_readdata;
wire [3:0]  mq_byteenable;
wire [2:0]  mq_burstcount;
wire        mq_read, mq_write, mq_waitrequest, mq_readdatavalid;
`ifdef CORE3
wire        bk_clk = clk_cpu;
wire        bk_rst_n = rst_n_c;                 // (the blitter's registers: system reset, as on core 2)
wire        bk_crst_n = c_rst_n;                // (its bus side: the CPU reset, as on core 2)
wire [15:0] bk_io_address = c_io_address;
wire [3:0]  bk_io_byteenable = c_io_byteenable;
// (bk_io_wack: the blitter takes a port write only when selected (sel), and then c_io_waitrequest is 0 (l_blt):
// a constant here keeps the I/O bus's waitrequest mux (VGA, memory bus) out of its registers' enables - 85 MHz)
wire        bk_io_read = c_io_read, bk_io_write = c_io_write, bk_io_wack = 1'b1;
wire [31:0] bk_io_writedata = c_io_writedata;
wire        bk_sel;
assign      l_blt = bk_sel;
// blitter register 7's diagnostics (rst_cause, the SD card's retries): sampled on clk_cpu (quasi-static)
reg  [31:0] bk_aux1, bk_aux2;
reg  [31:0] bk_aux0;                            // registered on clk first (no logic before the sampling flops)
always @(posedge clk) bk_aux0 <= { rst_cause[31:8], ide_diag };
always @(posedge clk_cpu) begin bk_aux1 <= bk_aux0; bk_aux2 <= bk_aux1; end
wire [31:0] bk_aux = bk_aux2;
`else
wire        bk_clk = clk;
wire        bk_rst_n = rst_n;
wire        bk_crst_n = cpu_rst_n;
wire [15:0] bk_io_address = io_address;
wire [3:0]  bk_io_byteenable = io_byteenable;
wire        bk_io_read = io_read, bk_io_write = io_write, bk_io_wack = !io_waitrequest;
wire [31:0] bk_io_writedata = io_writedata;
wire        bk_sel;
assign      sel_blt = bk_sel;
wire [31:0] bk_aux = { rst_cause[31:8], ide_diag };
`endif
// the blitter's commands pass a 2-entry register slice before the arbiter (timing: avm_slice2.v)
wire [31:0] bs_address, bs_writedata;
wire [3:0]  bs_byteenable;
wire [2:0]  bs_burstcount;
wire        bs_read, bs_write, bs_waitrequest, bs_pend;
avm_slice2 #(.AW(32), .DW(32), .BW(3)) bslice (
    .clk(bk_clk), .rst_n(bk_crst_n),
    .m_address(bs_address), .m_byteenable(bs_byteenable), .m_burstcount(bs_burstcount), .m_read(bs_read),
    .m_write(bs_write), .m_writedata(bs_writedata), .m_waitrequest(bs_waitrequest),
    .s_address(bt_address), .s_byteenable(bt_byteenable), .s_burstcount(bt_burstcount), .s_read(bt_read),
    .s_write(bt_write), .s_writedata(bt_writedata), .s_waitrequest(bt_waitrequest), .pend(bs_pend)
);
wire [7:0] ide_diag;                            // { SD clock fell back to 12.5 MHz, retried blocks (saturates) }: blitter reg 7 [7:0]
blt2d #(.COPY(1), .CURSOR(1), .EXPAND(1), .PAGED(1)) blt (
    .clk(bk_clk), .rst_n(bk_rst_n),
    .io_address(bk_io_address), .io_byteenable(bk_io_byteenable), .io_read(bk_io_read), .io_write(bk_io_write), .io_wack(bk_io_wack),
    .io_writedata(bk_io_writedata), .io_readdata(blt_rd), .sel(bk_sel),
    .m_address(bs_address), .m_byteenable(bs_byteenable), .m_burstcount(bs_burstcount), .m_write(bs_write),
    .m_writedata(bs_writedata), .m_read(bs_read), .m_waitrequest(bs_waitrequest), .m_pend(bs_pend), .busy(blt_busy),
    .m_readdatavalid(bt_readdatavalid), .m_readdata(mq_readdata),
    .mm_write(mq_write && mm_hit && !mm_busy && mq_address[11:5] == 7'd0), .mm_ra(mm_busy ? mm_rra : mq_address[4:2]), .mm_be(mq_byteenable), .mm_wdata(mq_writedata),
    .mm_rdata(blt_mm_rdata), .aux(bk_aux),
    // the mono expansion bit buffer: E0FFF800h-E0FFFFFFh (written only)
    .mb_write(mq_write && mm_hit && !mm_busy && mq_address[11]), .mb_a(mq_address[10:2]), .mb_be(mq_byteenable),
    .mb_wdata(mq_writedata)
);
// synthesis translate_off
always @(posedge bk_clk) if ($test$plusargs("blttrace") && (bt_read || bt_write || bt_readdatavalid || blt_busy && blt.cst != 2'd2 && blt.cp))
    $display("[blt] cst %0d rd %b wr %b addr %h bc %0d wait %b rdv %b own %0d bt_out %0d | rd_left %0d rx_need %0d | pb_wait %b pb_rdv %b",
             blt.cst, bt_read, bt_write, bt_address, bt_burstcount, bt_waitrequest, bt_readdatavalid, arb.own, arb.bt_out,
             blt.rd_left, blt.rx_need, pb_waitrequest, pb_readdatavalid);
// synthesis translate_on
always @(posedge bk_clk) begin
    bio_readdatavalid <= bk_rst_n && bk_io_read && bk_sel;
    bio_readdata      <= blt_rd;
end

// ---------------------------------------------------------------- memory map
wire [31:0] sd_address, sd_writedata, sd_readdata;
wire [3:0]  sd_byteenable;
wire [2:0]  sd_burstcount;
wire        sd_read, sd_write, sd_waitrequest, sd_readdatavalid;

// ---------------------------------------------------------------- memory-mapped blitter registers
// E0FFF000h-E0FFFFFFh (the last page of the framebuffer window, above the 2 MB of video memory): the blitter's
// registers (dword i at offset 4i, 8 of them, repeated through the page), taken here before mem_map. A write is
// taken at once; a read of N beats answers N dwords on the following cycles (the next registers). The CPU reads
// one thing at a time, so these never overlap mem_map's own read data.
// Core 3: the hardware cursor's registers on this page (writes to 020h-7FFh, below) are on clk; they go on to
// mem_map, which sends them to the device port (MMV) - c3_cross - and they are taken on its system side.
`ifdef CORE3
wire        mm_hit = mq_address[31:12] == 20'hE0FFF && (mq_read || mq_address[11] || mq_address[11:5] == 7'd0);
`else
wire        mm_hit = mq_address[31:12] == 20'hE0FFF;
`endif
wire [31:0] pb_readdata;
wire        pb_waitrequest, pb_readdatavalid;
reg  [2:0]  mm_rleft;                           // read beats still to answer
reg  [2:0]  mm_rra;                             // the next register to answer
reg         mm_rst;                             // (D3) the read is of 060h-07Fh: the DirectDraw status
wire [31:0] dd_status;
// (the read data comes from mm_rra, latched when the read was taken: mq_address may already be the CPU's next
//  access in the answer cycle - the driver then saw a wrong register, no ID, and switched acceleration off; 23 Nov 2026)
reg         mm_rv;
reg  [31:0] mm_rq;
wire [31:0] blt_mm_rdata;
wire        mm_busy = mm_rleft != 3'd0;
`ifdef DIFF_SYNC
// (sim only: sim/pc_soc differential record / replay) a read of the blitter's registers waits until the blitter is idle,
// so what the CPU reads there (busy, the registers it moves) does not depend on the CPU's speed: core 2's record and
// core 3's replay see the same values after the same instructions
wire        mm_hold = mq_read && blt_busy;
`else
wire        mm_hold = 1'b0;
`endif
always @(posedge bk_clk) begin
    if (!bk_crst_n) begin mm_rleft <= 3'd0; mm_rv <= 1'b0; end
    else begin
        mm_rv <= 1'b0;
        if (mm_busy) begin
            mm_rv <= 1'b1; mm_rq <= mm_rst ? dd_status : blt_mm_rdata; mm_rra <= mm_rra + 3'd1; mm_rleft <= mm_rleft - 3'd1;
        end else if (mm_hit && mq_read && !mm_hold) begin
            mm_rra <= mq_address[4:2]; mm_rleft <= (mq_burstcount == 3'd0) ? 3'd1 : mq_burstcount;
            mm_rst <= mq_address[11:5] == 7'h03;
        end
    end
end
assign mq_waitrequest   = mm_hit ? (mm_busy || mm_hold) : pb_waitrequest;
// (D3) the DirectDraw status, read anywhere in E0FFF060h-07Fh (the driver reads 064h: a load from 060h right after
// its store may be forwarded by the CPU without a bus read) (bk_clk): { 8'hD3, 6'd0, flip pending, in vertical blank,
// 4'd0, scan line } - the scanout's per-line sample (taken 3 flops after its toggle: stable for a whole line) and its
// flip pending (clk). A load may also pass the 060h store itself (core 3): ARTYDD32 counts a flip pending until it
// has seen this bit set once (or 2 ms).
wire        sv_flip_pend, sv_st_vb, sv_st_tog;
wire [11:0] sv_st_line;
(* ASYNC_REG = "TRUE" *) reg [2:0] dd_tog_s;
(* ASYNC_REG = "TRUE" *) reg [1:0] dd_pend_s;
reg  [11:0] dd_line;
reg         dd_vb;
always @(posedge bk_clk) begin
    dd_tog_s  <= { dd_tog_s[1:0], sv_st_tog };
    dd_pend_s <= { dd_pend_s[0], sv_flip_pend };
    if (dd_tog_s[2] != dd_tog_s[1]) begin dd_line <= sv_st_line; dd_vb <= sv_st_vb; end
end
assign dd_status = { 8'hD3, 6'd0, dd_pend_s[1], dd_vb, 4'd0, dd_line };
assign mq_readdatavalid = mm_rv || pb_readdatavalid;
assign mq_readdata      = mm_rv ? mm_rq : pb_readdata;
// the hardware cursor's registers on the same page (written only): 040h enable [0]; 044h { y[15:0], x[15:0] } of
// its top-left corner (signed: it may start above / left of the screen); 050h-05Ch the 4 XOR colours (24-bit RGB);
// 100h-27Ch the image - 32 AND rows, then the XOR colour code's bit-0 rows, then its bit-1 rows (dword i at
// 100h + 4i, pixel 0 of a row in bit 31). svga_scanout draws it. (clk; core 3: from c3_cross's system side, pw_*)
`ifdef CORE3
wire        cur_wr = pw_write && pw_address[31:12] == 20'hE0FFF;
wire [31:0] cq_address = pw_address, cq_writedata = pw_writedata;
`else
wire        cur_wr = mq_write && mm_hit && !mm_busy;
wire [31:0] cq_address = mq_address, cq_writedata = mq_writedata;
`endif
reg         cur_en;
reg  signed [11:0] cur_x, cur_y;
reg  [95:0] cur_col;
always @(posedge clk) begin
    if (!rst_n) cur_en <= 1'b0;
    else if (cur_wr && cq_address[11:2] == 10'h010) cur_en <= cq_writedata[0];
    if (cur_wr && cq_address[11:2] == 10'h011) begin cur_x <= cq_writedata[11:0]; cur_y <= cq_writedata[27:16]; end
    if (cur_wr && cq_address[11:4] == 8'h05) cur_col[cq_address[3:2] * 24 +: 24] <= cq_writedata[23:0];
end
// (D3, docs/DIRECTDRAW.md section 7) 060h: the one-write display start { 8'd0, byte offset[23:0] } (asvga) - a page
// flip in one store, flip pending until the scanout takes it
wire        ds_we  = cur_wr && cq_address[11:2] == 10'h018;
wire [23:0] ds_val = cq_writedata[23:0];
wire [8:0]  cur_off = cq_address[10:2] - 9'h040;                  // dword index from 100h
wire        cur_we = cur_wr && cq_address[11:2] >= 10'h040 && cq_address[11:2] < 10'h0A0;
wire [6:0]  cur_wa = cur_off[6:0];

// ---------------------------------------------------------------- main memory (DDR3)
// The boot loader owns the memory port while the CPU is in reset.
wire        ddr_readdatavalid;
// our VGA's DDR3 master (vga_core: VGA memory at DDR3 0x09000000) shares the port with mem_map (vga_ports.v)
wire [31:0] vg_address, vg_writedata, x_address, x_writedata;
wire [3:0]  vg_byteenable, x_byteenable;
wire [2:0]  vg_burstcount, x_burstcount;
wire        vg_read, vg_write, vg_waitrequest, vg_readdatavalid, x_read, x_write;
wire [31:0] vg_rdata;                           // its read data (core 2: the bridge's; core 3: its crossing's)
wire [31:0] m_address, m_writedata;
wire [3:0]  m_byteenable;
wire [2:0]  m_burstcount;
wire        m_read, m_write;

wire        l2_hit;                             // statistics

// scanout read port (ui_clk): svga_scanout's (sc_*); with OWN_VGA shared with vga_render (vga_sc_mux)
wire        sc_req, sc_ack, sc_data_valid;
wire [23:0] sc_line;
wire [127:0] sc_data;
wire        ddr_sc_req, ddr_sc_ack, ddr_sc_data_valid;
wire [23:0] ddr_sc_line;

// L2 cache (128 KB): build option L2_CACHE. Off briefly on 2026-11-15 when it no longer fit; on
// again since checkpoint B (the FPU state moved to LUT RAM) - every checkpoint build sets it.
`ifdef L2_CACHE
localparam L2_ON = 1;
`else
localparam L2_ON = 0;
`endif
`ifdef L2_256K
localparam L2_IB = 14;                          // 16384 lines x 16 bytes = 256 KB (+34 block RAM tiles)
`else
localparam L2_IB = 13;                          // 128 KB
`endif

`ifdef CORE3
// ================================================================ core 3: the memory system on clk_cpu (bus75)
// clk_cpu: the arbiter (CPU, blitter, the ISA DMA / debug masters), mem_map, vga_mem_mux, the DDR3 bridge with its
// L2. Crossings:
//   - mem_map's device port (VGA window, cursor registers) and the CPU's I/O: c3_cross (above);
//   - the ISA DMA byte / word masters and the debug snapshot reader, merged on clk by a second avm_dma_arb (darb):
//     avm_cross xdev, then a small arbiter (parb: DMA first, then the blitter) into the arbiter's blitter port;
//   - our VGA's DDR3 master (after the boot loader's writes) into vga_mem_mux: avm_cross xvga;
//   - the DDR3 bridge -> ui_clk: its own FIFOs, as before;
//   - control levels from clk: the ASVGA bank window (win_en / win_bank, I/O written), write combining off: 2-flop
//     synchronizers (they change rarely; a bank switch is synchronized ~2 clk_cpu cycles after the OUT that wrote
//     it, before c3_cross can report that OUT done, which takes a clk cycle more plus a pointer synchronizer).
`ifdef SYS1CLK
wire [1:0]  x_win_en = { asvga_win_en, asvga_win_en };      // (SYS75: same clock, direct, as core 2)
wire [1:0]  x_wc_off = { wc_disable, wc_disable };
wire [7:0]  x_win_b2 = asvga_win_bank;
`else
reg         win_en_q, wc_off_q;                 // registered on clk first (no logic before the synchronizers)
reg  [7:0]  win_bank_q;
always @(posedge clk) begin win_en_q <= asvga_win_en; win_bank_q <= asvga_win_bank; wc_off_q <= wc_disable; end
(* ASYNC_REG = "TRUE" *) reg [1:0] x_win_en, x_wc_off;
(* ASYNC_REG = "TRUE" *) reg [7:0] x_win_b1, x_win_b2;
always @(posedge clk_cpu) begin
    x_win_en <= { x_win_en[0], win_en_q }; x_win_b1 <= win_bank_q; x_win_b2 <= x_win_b1;
    x_wc_off <= { x_wc_off[0], wc_off_q };
end
`endif

// ---- the ISA DMA masters and the debug reader, merged on clk (no CPU, no blitter here)
wire [31:0] dv_address, dv_writedata, dv_readdata;
wire [3:0]  dv_byteenable;
wire [2:0]  dv_burstcount;
wire        dv_read, dv_write, dv_waitrequest, dv_readdatavalid;
avm_dma_arb darb (
    .clk(clk), .rst_n(cpu_rst_n),
    .cpu_address(32'd0), .cpu_byteenable(4'd0), .cpu_burstcount(3'd0),
    .cpu_read(1'b0), .cpu_write(1'b0), .cpu_writedata(32'd0),
    .cpu_waitrequest(), .cpu_readdatavalid(), .cpu_readdata(),
    .dma_address(dma_avm_address), .dma_read(dma_avm_read), .dma_write(dma_avm_write),
    .dma_writedata(dma_avm_writedata), .dma_waitrequest(dma_avm_waitrequest),
    .dma_readdatavalid(dma_avm_readdatavalid), .dma_readdata(dma_avm_readdata),
    .dw_address(dw_avm_address), .dw_read(dw_avm_read), .dw_write(dw_avm_write), .dw_writedata(dw_avm_writedata),
    .dw_waitrequest(dw_avm_waitrequest), .dw_readdatavalid(dw_avm_readdatavalid), .dw_readdata(dw_avm_readdata),
    .dg_address(dg_address), .dg_read(dg_read), .dg_waitrequest(dg_waitrequest),
    .dg_readdatavalid(dg_readdatavalid), .dg_readdata(dg_readdata),
    .bt_address(32'd0), .bt_byteenable(4'd0), .bt_burstcount(3'd0), .bt_read(1'b0),
    .bt_write(1'b0), .bt_writedata(32'd0), .bt_waitrequest(), .bt_readdatavalid(),
    .bus_address(dv_address), .bus_byteenable(dv_byteenable), .bus_burstcount(dv_burstcount),
    .bus_read(dv_read), .bus_write(dv_write), .bus_writedata(dv_writedata),
    .bus_waitrequest(dv_waitrequest), .bus_readdatavalid(dv_readdatavalid), .bus_readdata(dv_readdata)
);
// clk -> clk_cpu. The ISA DMA's writes are not posted (s_np): a transfer's last byte is in memory before the
// 8237 / the device can raise the interrupt that tells the CPU.
wire [31:0] dx_address, dx_writedata, dx_readdata;
wire [3:0]  dx_byteenable;
wire [2:0]  dx_burstcount;
wire        dx_read, dx_write, dx_waitrequest, dx_readdatavalid;
`ifdef SYS1CLK
assign dx_address = dv_address; assign dx_byteenable = dv_byteenable; assign dx_burstcount = dv_burstcount;
assign dx_read = dv_read; assign dx_write = dv_write; assign dx_writedata = dv_writedata;
assign dv_waitrequest = dx_waitrequest; assign dv_readdatavalid = dx_readdatavalid; assign dv_readdata = bm_readdata;
`else
avm_cross xdev (
    .s_clk(clk), .s_rst(!cpu_rst_n),
    .s_address(dv_address), .s_byteenable(dv_byteenable), .s_burstcount(dv_burstcount), .s_read(dv_read),
    .s_write(dv_write), .s_writedata(dv_writedata), .s_np(dma_avm_write || dw_avm_write),
    .s_waitrequest(dv_waitrequest), .s_readdatavalid(dv_readdatavalid), .s_readdata(dv_readdata), .s_pend(),
    .m_clk(clk_cpu), .m_rst(!c_rst_n),
    .m_address(dx_address), .m_byteenable(dx_byteenable), .m_burstcount(dx_burstcount), .m_read(dx_read),
    .m_write(dx_write), .m_writedata(dx_writedata), .m_waitrequest(dx_waitrequest),
    .m_readdatavalid(dx_readdatavalid), .m_readdata(bm_readdata)
);
`endif
// ---- clk_cpu: DMA (on parb's "CPU" port: first) and the blitter (it yields after 64 beats while DMA waits) ...
wire [31:0] pd_address, pd_writedata;
wire [3:0]  pd_byteenable;
wire [2:0]  pd_burstcount;
wire        pd_read, pd_write, pd_waitrequest, pd_readdatavalid;
// (snoop) each DMA write, once the memory side has taken it, is shown to the CPU's caches (c3_mem: they drop the line);
// the next write waits until that is done. (The blitter writes video memory only, which is never cached.)
wire        dx_wr_go = dx_write && !sn_v && !sn_busy;
wire        dx_wq;
assign      dx_waitrequest = dx_wq || (dx_write && (sn_v || sn_busy));
`ifdef C3_SNP_STRESS
// (sim only) lines dropped at random, near where the CPU works: it must not change what any program does
reg [31:0] sn_r = 32'h1234567;
always @(posedge clk_cpu or negedge c_rst_n)
    if (!c_rst_n) sn_v <= 1'b0;
    else begin
        sn_r <= { sn_r[30:0], sn_r[31] ^ sn_r[21] ^ sn_r[1] ^ sn_r[0] };
        sn_v <= !sn_v && !sn_busy && sn_r[3:0] == 4'd0;
        if (avm_read || avm_write) sn_a <= avm_address ^ { 24'd0, sn_r[9:8], 6'd0 };
    end
`else
always @(posedge clk_cpu or negedge c_rst_n)
    if (!c_rst_n) sn_v <= 1'b0; else sn_v <= dx_wr_go && !dx_wq;
always @(posedge clk_cpu) if (dx_wr_go && !dx_wq) sn_a <= dx_address;
`endif
avm_dma_arb parb (
    .clk(clk_cpu), .rst_n(c_rst_n),
    .cpu_address(dx_address), .cpu_byteenable(dx_byteenable), .cpu_burstcount(dx_burstcount),
    .cpu_read(dx_read), .cpu_write(dx_wr_go), .cpu_writedata(dx_writedata),
    .cpu_waitrequest(dx_wq), .cpu_readdatavalid(dx_readdatavalid), .cpu_readdata(),
    .dma_address(32'd0), .dma_read(1'b0), .dma_write(1'b0), .dma_writedata(8'd0), .dma_waitrequest(),
    .dma_readdatavalid(), .dma_readdata(),
    .dw_address(32'd0), .dw_read(1'b0), .dw_write(1'b0), .dw_writedata(16'd0),
    .dw_waitrequest(), .dw_readdatavalid(), .dw_readdata(),
    .dg_address(32'd0), .dg_read(1'b0), .dg_waitrequest(), .dg_readdatavalid(), .dg_readdata(),
    .bt_address(bt_address), .bt_byteenable(bt_byteenable), .bt_burstcount(bt_burstcount), .bt_read(bt_read),
    .bt_write(bt_write), .bt_writedata(bt_writedata), .bt_waitrequest(bt_waitrequest), .bt_readdatavalid(bt_readdatavalid),
    .bus_address(pd_address), .bus_byteenable(pd_byteenable), .bus_burstcount(pd_burstcount),
    .bus_read(pd_read), .bus_write(pd_write), .bus_writedata(pd_writedata),
    .bus_waitrequest(pd_waitrequest), .bus_readdatavalid(pd_readdatavalid), .bus_readdata(bm_readdata)
);
// ... and the CPU against them (the CPU first; the devices between its transfers, as on core 2)
avm_dma_arb arb (
    .clk(clk_cpu), .rst_n(c_rst_n),
    .cpu_address(avm_address), .cpu_byteenable(avm_byteenable), .cpu_burstcount(avm_burstcount),
    .cpu_read(avm_read), .cpu_write(avm_write), .cpu_writedata(avm_writedata),
    .cpu_waitrequest(avm_waitrequest), .cpu_readdatavalid(avm_readdatavalid), .cpu_readdata(avm_readdata),
    .dma_address(32'd0), .dma_read(1'b0), .dma_write(1'b0), .dma_writedata(8'd0), .dma_waitrequest(),
    .dma_readdatavalid(), .dma_readdata(),
    .dw_address(32'd0), .dw_read(1'b0), .dw_write(1'b0), .dw_writedata(16'd0),
    .dw_waitrequest(), .dw_readdatavalid(), .dw_readdata(),
    .dg_address(32'd0), .dg_read(1'b0), .dg_waitrequest(), .dg_readdatavalid(), .dg_readdata(),
    .bt_address(pd_address), .bt_byteenable(pd_byteenable), .bt_burstcount(pd_burstcount), .bt_read(pd_read),
    .bt_write(pd_write), .bt_writedata(pd_writedata), .bt_waitrequest(pd_waitrequest), .bt_readdatavalid(pd_readdatavalid),
    .bus_address(bm_address), .bus_byteenable(bm_byteenable), .bus_burstcount(bm_burstcount),
    .bus_read(bm_read), .bus_write(bm_write), .bus_writedata(bm_writedata),
    .bus_waitrequest(bm_waitrequest), .bus_readdatavalid(bm_readdatavalid), .bus_readdata(bm_readdata)
);
assign mq_address       = bm_address;
assign mq_byteenable    = bm_byteenable;
assign mq_burstcount    = bm_burstcount;
assign mq_read          = bm_read;
assign mq_write         = bm_write;
assign mq_writedata     = bm_writedata;
assign bm_waitrequest   = mq_waitrequest;
assign bm_readdatavalid = mq_readdatavalid;
assign bm_readdata      = mq_readdata;

// the memory map: RAM / BIOS / frame buffer -> DDR3; A0000-BFFFF and the cursor's registers -> the device port
mem_map #(.MMV(1)) bus (
    .clk(clk_cpu), .rst_n(c_rst_n), .win_en(x_win_en[1]), .win_bank(x_win_b2),
    .m_address(mq_address), .m_byteenable(mq_byteenable), .m_burstcount(mq_burstcount),
    .m_read(mq_read && !mm_hit), .m_write(mq_write && !mm_hit), .m_writedata(mq_writedata),
    .m_waitrequest(pb_waitrequest), .m_readdatavalid(pb_readdatavalid), .m_readdata(pb_readdata),
    .d_address(sd_address), .d_byteenable(sd_byteenable), .d_burstcount(sd_burstcount), .d_read(sd_read),
    .d_write(sd_write), .d_writedata(sd_writedata), .d_waitrequest(sd_waitrequest),
    .d_readdatavalid(sd_readdatavalid), .d_readdata(sd_readdata),
    .v_address(mv_address), .v_byteenable(mv_byteenable), .v_burstcount(mv_burstcount), .v_read(mv_read),
    .v_write(mv_write), .v_writedata(mv_writedata), .v_waitrequest(mv_waitrequest),
    .v_readdatavalid(mv_readdatavalid), .v_readdata(mv_readdata)
);
// the device window's system side (c3_cross): the cursor's registers (above), else our VGA
wire        pw_cur = pw_address[31:12] == 20'hE0FFF;
assign vm_address       = pw_address;
assign vm_byteenable    = pw_byteenable;
assign vm_burstcount    = pw_burstcount;
assign vm_read          = pw_read  && !pw_cur;
assign vm_write         = pw_write && !pw_cur;
assign vm_writedata     = pw_writedata;
assign pw_waitrequest   = pw_cur ? 1'b0 : vm_waitrequest;
assign pw_readdatavalid = vm_readdatavalid;
assign pw_readdata      = vm_readdata;

// mem_map's DDR3 commands pass a register slice (timing: the bridge's waitrequest no longer reaches back through
// mem_map and the arbiter to the CPU); read data comes straight back. (mem_map keeps one read in flight, and the
// bridge holds waitrequest until a read's data is back, so vga_mem_mux still sees one read at a time.)
wire [31:0] sa_address, sa_writedata;
wire [3:0]  sa_byteenable;
wire [2:0]  sa_burstcount;
wire        sa_read, sa_write, sa_waitrequest;
avm_slice2 #(.AW(32), .DW(32), .BW(3)) dslice (
    .clk(clk_cpu), .rst_n(c_rst_n),
    .m_address(sd_address), .m_byteenable(sd_byteenable), .m_burstcount(sd_burstcount), .m_read(sd_read),
    .m_write(sd_write), .m_writedata(sd_writedata), .m_waitrequest(sd_waitrequest),
    .s_address(sa_address), .s_byteenable(sa_byteenable), .s_burstcount(sa_burstcount), .s_read(sa_read),
    .s_write(sa_write), .s_writedata(sa_writedata), .s_waitrequest(sa_waitrequest), .pend()
);

// our VGA's DDR3 master and, before it, the boot loader (the CPU is in reset until its writes are in: xg_pend)
wire [31:0] g_address  = bl_done ? vg_address    : bl_address;
wire [3:0]  g_be       = bl_done ? vg_byteenable : bl_byteenable;
wire [2:0]  g_bc       = bl_done ? vg_burstcount : bl_burstcount;
wire        g_read     = bl_done && vg_read;
wire        g_write    = bl_done ? vg_write      : bl_write;
wire [31:0] g_wdata    = bl_done ? vg_writedata  : bl_writedata;
wire        g_waitrequest;
wire [31:0] gx_address, gx_writedata;
wire [3:0]  gx_byteenable;
wire [2:0]  gx_burstcount;
wire        gx_read, gx_write, gx_waitrequest, gx_readdatavalid;
`ifdef SYS1CLK
// (sys100 V4) through a register slice: the VGA core's state no longer reaches the bridge's address compares
// (write combining) and comes back as waitrequest in one clock (-0.906 at 100 MHz). Commands in order, read data
// straight back; +1 clock per command. xg_pend: the boot loader's last writes still in the slice.
avm_slice2 #(.AW(32), .DW(32), .BW(3)) gslice (
    .clk(clk_cpu), .rst_n(rst_n_c),
    .m_address(g_address), .m_byteenable(g_be), .m_burstcount(g_bc), .m_read(g_read), .m_write(g_write),
    .m_writedata(g_wdata), .m_waitrequest(g_waitrequest),
    .s_address(gx_address), .s_byteenable(gx_byteenable), .s_burstcount(gx_burstcount), .s_read(gx_read),
    .s_write(gx_write), .s_writedata(gx_writedata), .s_waitrequest(gx_waitrequest), .pend(xg_pend)
);
assign vg_readdatavalid = gx_readdatavalid; assign vg_rdata = sd_readdata;
`else
avm_cross xvga (
    .s_clk(clk), .s_rst(!rst_n),
    .s_address(g_address), .s_byteenable(g_be), .s_burstcount(g_bc), .s_read(g_read),
    .s_write(g_write), .s_writedata(g_wdata), .s_np(1'b0),
    .s_waitrequest(g_waitrequest), .s_readdatavalid(vg_readdatavalid), .s_readdata(vg_rdata), .s_pend(xg_pend),
    .m_clk(clk_cpu), .m_rst(!rst_n_c),
    .m_address(gx_address), .m_byteenable(gx_byteenable), .m_burstcount(gx_burstcount), .m_read(gx_read),
    .m_write(gx_write), .m_writedata(gx_writedata), .m_waitrequest(gx_waitrequest),
    .m_readdatavalid(gx_readdatavalid), .m_readdata(sd_readdata)
);
`endif
assign bl_waitrequest = g_waitrequest;
assign vg_waitrequest = !bl_done || g_waitrequest;

vga_mem_mux vmux (
    .clk(clk_cpu), .rst_n(rst_n_c),
    .a_address(sa_address), .a_byteenable(sa_byteenable), .a_burstcount(sa_burstcount), .a_read(sa_read),
    .a_write(sa_write), .a_writedata(sa_writedata), .a_waitrequest(sa_waitrequest), .a_readdatavalid(sd_readdatavalid),
    .b_address(gx_address), .b_byteenable(gx_byteenable), .b_burstcount(gx_burstcount), .b_read(gx_read),
    .b_write(gx_write), .b_writedata(gx_writedata), .b_waitrequest(gx_waitrequest), .b_readdatavalid(gx_readdatavalid), .a_own(ln_own),
    .s_address(m_address), .s_byteenable(m_byteenable), .s_burstcount(m_burstcount), .s_read(m_read),
    .s_write(m_write), .s_writedata(m_writedata), .s_waitrequest(mem_waitrequest_i), .s_readdatavalid(ddr_readdatavalid)
);
wire        ddr_clk   = clk_cpu;
wire        ddr_rst_n = rst_n_c;
wire        ddr_wc_en = !x_wc_off[1];
`else
// ================================================================ core 2: everything on clk
avm_dma_arb arb (
    .clk(clk), .rst_n(cpu_rst_n),
    .cpu_address(avm_address), .cpu_byteenable(avm_byteenable), .cpu_burstcount(avm_burstcount),
    .cpu_read(avm_read), .cpu_write(avm_write), .cpu_writedata(avm_writedata),
    .cpu_waitrequest(avm_waitrequest), .cpu_readdatavalid(avm_readdatavalid), .cpu_readdata(avm_readdata),
    .dma_address(dma_avm_address), .dma_read(dma_avm_read), .dma_write(dma_avm_write),
    .dma_writedata(dma_avm_writedata), .dma_waitrequest(dma_avm_waitrequest),
    .dma_readdatavalid(dma_avm_readdatavalid), .dma_readdata(dma_avm_readdata),
    .dw_address(dw_avm_address), .dw_read(dw_avm_read), .dw_write(dw_avm_write), .dw_writedata(dw_avm_writedata),
    .dw_waitrequest(dw_avm_waitrequest), .dw_readdatavalid(dw_avm_readdatavalid), .dw_readdata(dw_avm_readdata),
    .dg_address(dg_address), .dg_read(dg_read), .dg_waitrequest(dg_waitrequest),
    .dg_readdatavalid(dg_readdatavalid), .dg_readdata(dg_readdata),
    .bt_address(bt_address), .bt_byteenable(bt_byteenable), .bt_burstcount(bt_burstcount), .bt_read(bt_read),
    .bt_write(bt_write), .bt_writedata(bt_writedata), .bt_waitrequest(bt_waitrequest), .bt_readdatavalid(bt_readdatavalid),
    .bus_address(bm_address), .bus_byteenable(bm_byteenable), .bus_burstcount(bm_burstcount),
    .bus_read(bm_read), .bus_write(bm_write), .bus_writedata(bm_writedata),
    .bus_waitrequest(bm_waitrequest), .bus_readdatavalid(bm_readdatavalid), .bus_readdata(bm_readdata)
);
assign xg_pend          = 1'b0;
assign mq_address       = bm_address;
assign mq_byteenable    = bm_byteenable;
assign mq_burstcount    = bm_burstcount;
assign mq_read          = bm_read;
assign mq_write         = bm_write;
assign mq_writedata     = bm_writedata;
assign bm_waitrequest   = mq_waitrequest;
assign bm_readdatavalid = mq_readdatavalid;
assign bm_readdata      = mq_readdata;

// the memory map: RAM / BIOS / frame buffer -> DDR3, A0000-BFFFF -> the VGA (hw/rtl/port/mem_map.v)
mem_map bus (
    .clk(clk), .rst_n(cpu_rst_n), .win_en(asvga_win_en), .win_bank(asvga_win_bank),
    .m_address(mq_address), .m_byteenable(mq_byteenable), .m_burstcount(mq_burstcount),
    .m_read(mq_read && !mm_hit), .m_write(mq_write && !mm_hit), .m_writedata(mq_writedata),
    .m_waitrequest(pb_waitrequest), .m_readdatavalid(pb_readdatavalid), .m_readdata(pb_readdata),
    .d_address(sd_address), .d_byteenable(sd_byteenable), .d_burstcount(sd_burstcount), .d_read(sd_read),
    .d_write(sd_write), .d_writedata(sd_writedata), .d_waitrequest(sd_waitrequest),
    .d_readdatavalid(sd_readdatavalid), .d_readdata(sd_readdata),
    .v_address(mv_address), .v_byteenable(mv_byteenable), .v_burstcount(mv_burstcount), .v_read(mv_read),
    .v_write(mv_write), .v_writedata(mv_writedata), .v_waitrequest(mv_waitrequest),
    .v_readdatavalid(mv_readdatavalid), .v_readdata(mv_readdata)
);
assign vm_address       = mv_address;
assign vm_byteenable    = mv_byteenable;
assign vm_burstcount    = mv_burstcount;
assign vm_read          = mv_read;
assign vm_write         = mv_write;
assign vm_writedata     = mv_writedata;
assign mv_waitrequest   = vm_waitrequest;
assign mv_readdatavalid = vm_readdatavalid;
assign mv_readdata      = vm_readdata;

vga_mem_mux vmux (
    .clk(clk), .rst_n(rst_n),
    .a_address(sd_address), .a_byteenable(sd_byteenable), .a_burstcount(sd_burstcount), .a_read(sd_read),
    .a_write(sd_write), .a_writedata(sd_writedata), .a_waitrequest(sd_waitrequest), .a_readdatavalid(sd_readdatavalid),
    .b_address(vg_address), .b_byteenable(vg_byteenable), .b_burstcount(vg_burstcount), .b_read(vg_read),
    .b_write(vg_write), .b_writedata(vg_writedata), .b_waitrequest(vg_waitrequest), .b_readdatavalid(vg_readdatavalid),
    .s_address(x_address), .s_byteenable(x_byteenable), .s_burstcount(x_burstcount), .s_read(x_read),
    .s_write(x_write), .s_writedata(x_writedata), .s_waitrequest(mem_waitrequest_i), .s_readdatavalid(ddr_readdatavalid)
);
wire        m_sel = bl_done;
assign m_address    = m_sel ? x_address    : bl_address;
assign m_byteenable = m_sel ? x_byteenable : bl_byteenable;
assign m_read       = m_sel ? x_read       : 1'b0;
assign m_write      = m_sel ? x_write      : bl_write;
assign m_writedata  = m_sel ? x_writedata  : bl_writedata;
assign m_burstcount = m_sel ? x_burstcount : bl_burstcount;
assign bl_waitrequest = mem_waitrequest_i;
assign vg_rdata       = sd_readdata;
wire        ddr_clk   = clk;
wire        ddr_rst_n = rst_n;
wire        ddr_wc_en = !wc_disable;
`endif

ddr3_bridge #(.APP_ADDR_WIDTH(APP_ADDR_WIDTH), .L2(L2_ON), .L2_IDX_BITS(L2_IB)) ddr (
    .clk              (ddr_clk),
    .rst_n            (ddr_rst_n),
    .wc_en            (ddr_wc_en),
    .address          (m_address),
    .byteenable       (m_byteenable),
    .read             (m_read),
    .write            (m_write),
    .writedata        (m_writedata),
    .burstcount       (m_burstcount),
    .waitrequest      (mem_waitrequest_i),
    .readdatavalid    (ddr_readdatavalid),
    .readdata         (sd_readdata),
    .line_v           (ln_v),
    .line_d           (ln_d),

    .ui_clk           (ui_clk),
    .ui_rst           (ui_rst),
    .app_addr         (app_addr),
    .app_cmd          (app_cmd),
    .app_en           (app_en),
    .app_rdy          (app_rdy),
    .app_wdf_data     (app_wdf_data),
    .app_wdf_mask     (app_wdf_mask),
    .app_wdf_wren     (app_wdf_wren),
    .app_wdf_end      (app_wdf_end),
    .app_wdf_rdy      (app_wdf_rdy),
    .app_rd_data      (app_rd_data),
    .app_rd_data_valid(app_rd_data_valid),

`ifdef MEMLAT_NOSCAN
    .sc_req           (1'b0),                   // (memlat what-if, simulation only: no scanout reads - its cost)
`else
    .sc_req           (ddr_sc_req),
`endif
    .sc_line          (ddr_sc_line),
    .sc_ack           (ddr_sc_ack),
    .sc_data_valid    (ddr_sc_data_valid),
    .sc_data          (sc_data),
    .l2_hit           (l2_hit),
    .l2_miss          ()
);

// ---------------------------------------------------------------- I/O decode
wire sel_pc      = (io_address < 16'h0100) && io_address != 16'h00E8;   // (E9h: the debug port - with sel_pc its wait came from
                                                                        // pio_waitrequest, dbg_stall was ignored and bytes were lost, #40)
wire sel_vga     = (io_address >= 16'h03B0 && io_address < 16'h03E0);
wire sel_console = (io_address == 16'h8888);
wire sel_exit    = (io_address == 16'h888C);
wire sel_hdcfg   = (io_address[15:4] == 12'h889);   // 0x8890 / 0x8894, the CD port 0x8898 / 0x889C (part of sel_local)
wire sel_hdd     = (io_address == 16'h01F0 || io_address == 16'h01F4);
wire sel_ide3f6  = (io_address == 16'h03F4 && io_byteenable == 4'b0100);
// the floppy controller (fdc.v, define FDC): 3F0h-3F5h and 3F7h, a byte at a time (3F6h stays the disk's)
`ifdef FDC
wire sel_fdc     = (io_address == 16'h03F0) || (io_address == 16'h03F4 && io_byteenable != 4'b0100);
`else
wire sel_fdc     = 1'b0;
`endif
wire sel_asvga;                                 // 0x1CE/0x1CF: ASVGA registers
wire sel_net;                                   // 0x300-0x31F: NE2000 (ne2000.v)
wire sel_sb;                                    // 0x220-0x22F: Sound Blaster 16 (sb16.v)
wire sel_blt;                                   // 0x2A0-0x2BF: 2D blitter (blt2d.v)
wire sel_gp;                                    // 0x201: game port (gameport.v: a USB gamepad on either port); 0x204-0x207 USB diagnostics
wire sel_local   = !sel_vga && !sel_pc && !sel_hdd && !sel_ide3f6 && !sel_asvga && !sel_net && !sel_sb && !sel_blt && !sel_gp && !sel_fdc;  // console, exit, all-ones default

wire        vio_waitrequest, vio_readdatavalid;
wire [31:0] vio_readdata;
wire [31:0] vio_rd;                             // vio_readdata, 3DAh patched while ASVGA shows a mode (H2)
wire        pio_waitrequest, pio_readdatavalid;
wire [31:0] pio_readdata;
wire        hio_waitrequest, hio_readdatavalid;
wire [31:0] hio_readdata;
wire        h3f6_waitrequest, h3f6_readdatavalid;
wire [31:0] h3f6_readdata;

wire [7:0] io_byte =
    io_byteenable[0] ? io_writedata[7:0]   :
    io_byteenable[1] ? io_writedata[15:8]  :
    io_byteenable[2] ? io_writedata[23:16] : io_writedata[31:24];

wire uart_ready;
wire dbg_stall;                                 // debug_monitor: hold a debug-port write
wire hdd_irq;                                   // IDE, IRQ 14
reg  local_readdatavalid;

assign io_waitrequest   = sel_vga    ? vio_waitrequest  :
                          sel_pc     ? pio_waitrequest  :
                          sel_hdd    ? hio_waitrequest  :
                          sel_fdc    ? fio_waitrequest :
                          sel_ide3f6 ? h3f6_waitrequest : ((io_write && sel_console && !uart_ready) || dbg_stall);
// Only one I/O access is in flight at a time, so the valids can simply be OR-ed.
reg         dio_readdatavalid;
reg  [31:0] dio_readdata;
wire        nio_readdatavalid, sio_readdatavalid, gio_readdatavalid;
wire [31:0] nio_readdata, sio_readdata, gio_readdata;
wire        fio_waitrequest, fio_readdatavalid;
wire [31:0] fio_readdata;
`ifdef CORE3
assign      sel_blt = 1'b0;                     // (core 3: the blitter is on clk_cpu, its ports never come here)
wire        bio_rdv_s = 1'b0;
wire [31:0] bio_rd_s  = 32'd0;
`else
reg         bio_readdatavalid;
reg  [31:0] bio_readdata;
wire        bio_rdv_s = bio_readdatavalid;
wire [31:0] bio_rd_s  = bio_readdata;
`endif
wire [15:0] nv_rdata;
wire [31:0] hdcfg_rd;                           // ide_sd's ports: all ones unless 0x8890-0x889C was read
assign io_readdatavalid = vio_readdatavalid | pio_readdatavalid | hio_readdatavalid | h3f6_readdatavalid |
                          dio_readdatavalid | local_readdatavalid | nio_readdatavalid | sio_readdatavalid | bio_rdv_s | gio_readdatavalid | fio_readdatavalid;
assign io_readdata      = nio_readdatavalid  ? nio_readdata  :
                          sio_readdatavalid  ? sio_readdata  :
                          gio_readdatavalid  ? gio_readdata  :
                          vio_readdatavalid  ? vio_rd        :
                          pio_readdatavalid  ? pio_readdata  :
                          hio_readdatavalid  ? hio_readdata  :
                          fio_readdatavalid  ? fio_readdata  :
                          h3f6_readdatavalid ? h3f6_readdata :
                          dio_readdatavalid  ? dio_readdata  :
                          bio_rdv_s          ? bio_rd_s      : { nv_rdata, 16'hFFFF } & hdcfg_rd;

// the CD-ROM disc menu's signals (cd_menu, kbd_hotkey, ide_sd, flash_nv, osd_overlay: below)
wire        mn_open, mn_close, mn_kev, mn_ld, mn_none, mn_ok, mn_present, mn_nv_req, mn_show, mn_cb_we;
wire [8:0]  mn_kcode, mn_cb_d;
wire [9:0]  mn_cb_a;
wire [12:0] mn_ta;
wire        mn_fd, mf_ok, mf_present;            // (FLOPPY: the floppy drive's image, docs/FLOPPY.md)
wire [7:0]  mf_cur;
wire [31:0] mn_tq, mn_nv_size;
wire [7:0]  mn_idx, mn_cur, mn_nv_flags;
wire [15:0] mn_nv_ncrc;

// ---------------------------------------------------------------- settings flash (888Eh, word accesses)
// Its read data is the default of the read multiplexer above (FFFFh unless 888Eh was read): sel_local's timing.
flash_nv #(.POLL(BOOT_FLASH)) nvflash (
    .clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write),
    .io_writedata(io_writedata), .rdata(nv_rdata),
    .idle_ok(nv_idle_ok), .enable(bl_done),
    .hw_req(mn_nv_req), .hw_fd(mn_fd), .hw_flags(mn_nv_flags), .hw_ncrc(mn_nv_ncrc), .hw_size(mn_nv_size),
    .spi_cs_n(nv_cs_n), .spi_sck(nv_sck), .spi_mosi(nv_mosi), .spi_miso(spi_miso)
);

// ---------------------------------------------------------------- NE2000 network card (port 0x300, IRQ 3)
wire net_irq;
`ifndef NO_NE2000
ne2000 #(.BASE(16'h0300)) net (
    .clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write),
    .io_writedata(io_writedata), .sel(sel_net), .io_readdatavalid(nio_readdatavalid), .io_readdata(nio_readdata),
    .irq(net_irq),
    .mii_tx_clk(eth_tx_clk), .mii_tx_en(eth_tx_en), .mii_txd(eth_txd),
    .mii_rx_clk(eth_rx_clk), .mii_rx_dv(eth_rx_dv), .mii_rx_er(eth_rx_er), .mii_rxd(eth_rxd)
);
`else
// NO_NE2000 (debug builds short of room): no network card; the ports read as empty
assign sel_net = 1'b0;
assign nio_readdatavalid = 1'b0;
assign nio_readdata = 32'hFFFF_FFFF;
assign net_irq = 1'b0;
assign eth_tx_en = 1'b0;
assign eth_txd = 4'd0;
`endif

// ---------------------------------------------------------------- Sound Blaster 16 (0x220, IRQ 5, DMA 1)
wire       sb_irq, sb_dma_req, sb_dma_ack, sb_dma16_req, sb_dma16_ack;
wire [7:0] sb_dma_readdata, sb_dma_writedata;
wire [15:0] sb_dma16_readdata, sb_dma16_writedata;
wire [15:0] cd_aud_l, cd_aud_r;                 // CD audio: ide_sd -> sb16
`ifndef NO_SB16
sb16 #(.BASE(16'h0220), .CLK_HZ(CLK_HZ)) sb (
    .clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write),
    .io_writedata(io_writedata), .sel(sel_sb), .io_readdatavalid(sio_readdatavalid), .io_readdata(sio_readdata),
    .irq(sb_irq),
    .dma_req(sb_dma_req), .dma_ack(sb_dma_ack), .dma_readdata(sb_dma_readdata), .dma_writedata(sb_dma_writedata),
    .dma16_req(sb_dma16_req), .dma16_ack(sb_dma16_ack), .dma16_readdata(sb_dma16_readdata), .dma16_writedata(sb_dma16_writedata),
    .audio_l(audio_l), .audio_r(audio_r), .pcm_l(audio_pcm_l), .pcm_r(audio_pcm_r), .cd_l(cd_aud_l), .cd_r(cd_aud_r),
    .test_tone(sb_test_tone), .led_active(sb_led_active), .led_signal(sb_led_signal)
);
`else
// NO_SB16 (100 MHz timing work: room): no Sound Blaster / OPL3; the ports read as empty, the audio pins are quiet
assign sel_sb = 1'b0;
assign sio_readdatavalid = 1'b0;
assign sio_readdata = 32'hFFFF_FFFF;
assign sb_irq = 1'b0;
assign sb_dma_req = 1'b0;
assign sb_dma16_req = 1'b0;
assign sb_dma_writedata = 8'hFF;
assign sb_dma16_writedata = 16'hFFFF;
assign audio_l = 1'b0;
assign audio_r = 1'b0;
assign audio_pcm_l = 16'd0;
assign audio_pcm_r = 16'd0;
assign sb_led_active = 1'b0;
assign sb_led_signal = 1'b0;
`endif

// ---------------------------------------------------------------- ASVGA (SVGA modes)
wire [31:0] asvga_rd;
wire        asvga_enabled, asvga_dac8;
wire [15:0] asvga_xres, asvga_yres, asvga_virt_width;
wire [7:0]  asvga_bpp;
wire [23:0] asvga_start;
// (D3 H3, docs/DIRECTDRAW.md section 7) video memory reported to the VBE BIOS and the driver: core 3 the whole
// 16 MB window less its last 64 KB (the blitter's register page is the last 4 KB); core 2 keeps 2 MB
`ifdef CORE3
localparam [15:0] VRAM_64K = 16'd255;
`else
localparam [15:0] VRAM_64K = 16'd32;
`endif
wire [17:0] asvga_stride;
wire [7:0]  asvga_offw;
wire [79:0] asvga_pos;                          // picture positions (ASVGA 20h-24h; BIOS Setup)
wire        asvga_win_en;                       // (H1) the bank window at A0000 (mem_map)
wire [7:0]  asvga_win_bank;

asvga #(.VRAM_64K(VRAM_64K)) asvga_regs (
    .clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable),
    .io_read(io_read), .io_write(io_write), .io_writedata(io_writedata),
    .io_readdata(asvga_rd), .sel(sel_asvga),
    .enabled(asvga_enabled), .dac8(asvga_dac8), .xres(asvga_xres), .yres(asvga_yres), .bpp(asvga_bpp),
    .virt_width(asvga_virt_width), .start_offset(asvga_start), .stride(asvga_stride), .offw_cnt(asvga_offw),
    .pos(asvga_pos), .win_en(asvga_win_en), .win_bank(asvga_win_bank),
    .ds_we(ds_we), .ds_val(ds_val)
);

always @(posedge clk) begin
    dio_readdatavalid <= rst_n && io_read && sel_asvga;
    dio_readdata      <= asvga_rd;
end

// VGA DAC writes, snooped for the SVGA palette: 0x3C8 = write index (byte 0 of dword
// 0x3C8), 0x3C9 = data (byte 1): R, G, B, then the index advances. Our VGA gets the
// same writes for its own DAC.
reg  [7:0]  pal_idx;
reg  [1:0]  pal_comp;
reg  [15:0] pal_rg;
reg         pal_we;
reg  [7:0]  pal_we_idx;
reg  [23:0] pal_rgb;
wire        dac_wr = io_write && !io_waitrequest && io_address == 16'h03C8;
always @(posedge clk) begin : dac_snoop
    reg [7:0] idx;
    reg [1:0] comp;
    pal_we <= 1'b0;
    if (!rst_n) begin
        pal_idx <= 8'd0; pal_comp <= 2'd0;
    end else if (dac_wr) begin
        idx = pal_idx; comp = pal_comp;
        if (io_byteenable[0]) begin idx = io_writedata[7:0]; comp = 2'd0; end
        if (io_byteenable[1]) begin
            case (comp)
            2'd0: pal_rg[15:8] <= io_writedata[15:8];
            2'd1: pal_rg[7:0]  <= io_writedata[15:8];
            default: begin
                pal_we <= 1'b1; pal_we_idx <= idx; pal_rgb <= { pal_rg, io_writedata[15:8] };
                idx = idx + 8'd1;
            end
            endcase
            comp = (comp == 2'd2) ? 2'd0 : comp + 2'd1;
        end
        pal_idx <= idx; pal_comp <= comp;
    end
end

// ---------------------------------------------------------------- motherboard devices
// The virtual keyboard and mouse (ps2_device, fed from USB) on byte links to the 8042 (kbc8042 in pc_peripherals).
wire       kb_h_valid, kb_d_valid, kb_d_pop, ms_h_valid, ms_d_valid, ms_d_pop;
wire [7:0] kb_h_data, kb_d_data, ms_h_data, ms_d_data;

wire       ukb_valid, ukb_ready;
wire [7:0] ukb_data;
wire [2:0] kbd_leds;                    // the 8042's LED command, back to the USB keyboard

// The two USB ports (usb_ports): a keyboard, mouse or gamepad on either one; keyboard reports go to usb_keyboard,
// mouse reports to usb_mouse, whichever port they come from.
wire [11:0] pad;                                // a gamepad on either port (usb_clk domain) -> gameport / pad keys
wire        pad_on = usb_dev_type == 2'd3 || usb2_dev_type == 2'd3;
wire [7:0]  usb2_dbg_wd; wire [13:0] usb2_dbg_pc; wire usb2_dbg_conn, usb2_conerr;
wire        pad_kbmode;                         // usb_keyboard -> gameport: the pad is in keyboard mode
wire        uk_rep, uk_on, um_rep, um_on;
wire [7:0]  uk_mod, uk_1, uk_2, uk_3, uk_4, um_btn, um_dx, um_dy;
usb_ports uports (
    .usbclk(usb_clk), .usbrst_n(usb_rst_n),
    .usb1_dp(usb_dp), .usb1_dm(usb_dm), .usb2_dp(usb2_dp), .usb2_dm(usb2_dm),
    .leds(kbd_leds),
    .typ1(usb_dev_type), .typ2(usb2_dev_type), .conerr1(), .conerr2(usb2_conerr),
    .k_rep(uk_rep), .k_on(uk_on), .k_mod(uk_mod), .k_1(uk_1), .k_2(uk_2), .k_3(uk_3), .k_4(uk_4),
    .m_rep(um_rep), .m_on(um_on), .m_btn(um_btn), .m_dx(um_dx), .m_dy(um_dy),
    .pad(pad),
    .dbg_wd(usb2_dbg_wd), .dbg_diag(usb2_dbg_pc), .dbg_conn(usb2_dbg_conn)
);
usb_keyboard #(.CLK_HZ(CLK_HZ)) ukbd (
    .clk      (clk),
    .rst_n    (rst_n),
    .usbclk   (usb_clk),
    .usbrst_n (usb_rst_n),
    .u_rep(uk_rep), .u_on(uk_on), .u_mod(uk_mod), .u_k1(uk_1), .u_k2(uk_2), .u_k3(uk_3), .u_k4(uk_4),
    .out_valid(ukb_valid),
    .out_data (ukb_data),
    .out_ready(ukb_ready),
    .pad      (pad),
    .pad_kbmode(pad_kbmode)
);

// UART_KBD (debug, unattended board runs): bytes from the PC's UART are typed as scan codes; the
// USB keyboard goes first. The sender paces the bytes (PS/2 sends ~1 per ms; the FIFO holds 12)
wire       kin_valid, kin_ready;
wire [7:0] kin_data;
`ifdef UART_KBD
wire       urx_valid;
wire [7:0] urx_data;
reg        uk_full;
reg  [7:0] uk_byte;
uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) urx (.clk(clk), .rst_n(rst_n), .rx(uart_rx), .valid(urx_valid), .data(urx_data));
`ifdef CORE3
`ifdef DEBUG_SNAP
// (core 3 DEBUG_SNAP) the escape byte C3h (no set-2 scan code) and the 8 bytes after it (least significant first) set
// c3_dbg's run-time freeze rule (dbg_cfg; tools/board_run.py --freeze); they are not typed
// (stallw) the bytes go into a shift register and dbg_cfg takes all 8 at once: shifted in place, the partial values
// passed through the rule (any rule's bit 8 went through bit 24 = "freeze now" - C3w5 froze at once on every --freeze)
reg  [3:0]  esc_n;
reg  [55:0] dbg_sh;
wire        urx_key = urx_valid && esc_n == 4'd0 && urx_data != 8'hC3;
always @(posedge clk) begin
    if (!rst_n) begin esc_n <= 4'd0; dbg_cfg <= 64'd0; end
    else if (urx_valid) begin
        if (esc_n != 4'd0) begin
            dbg_sh <= { urx_data, dbg_sh[55:8] }; esc_n <= esc_n - 4'd1;
            if (esc_n == 4'd1) dbg_cfg <= { urx_data, dbg_sh };
        end
        else if (urx_data == 8'hC3) esc_n <= 4'd8;
    end
end
`else
wire        urx_key = urx_valid;
`endif
`else
wire        urx_key = urx_valid;
`endif
always @(posedge clk) begin
    if (!rst_n) uk_full <= 1'b0;
    else if (urx_key) begin uk_full <= 1'b1; uk_byte <= urx_data; end
    else if (uk_full && !ukb_valid && kin_ready) uk_full <= 1'b0;
end
assign kin_valid = ukb_valid || uk_full;
assign kin_data  = ukb_valid ? ukb_data : uk_byte;
`else
assign kin_valid = ukb_valid;
assign kin_data  = ukb_data;
wire   unused_uart_rx = uart_rx;
`ifdef CORE3
`ifdef DEBUG_SNAP
always @(posedge clk) dbg_cfg <= 64'd0;
`endif
`endif
`endif
assign ukb_ready = kin_ready;

// the CD-ROM menu's hotkey: Ctrl+Alt+Scroll Lock takes the keyboard from the PC (USB and UART_KBD bytes alike)
wire       hk_valid, hk_ready;
wire [7:0] hk_data;
kbd_hotkey hotkey (
    .clk(clk), .rst_n(rst_n),
    .in_valid(kin_valid), .in_data(kin_data), .in_ready(kin_ready),
    .out_valid(hk_valid), .out_data(hk_data), .out_ready(hk_ready),
    .open(mn_open), .close(mn_close), .kev(mn_kev), .kcode(mn_kcode)
);

ps2_device #(.MOUSE(0)) keyboard (
    .clk(clk), .rst_n(rst_n),
    .h_valid(kb_h_valid), .h_data(kb_h_data), .d_valid(kb_d_valid), .d_data(kb_d_data), .d_pop(kb_d_pop),
    .in_valid(hk_valid), .in_data(hk_data), .in_ready(hk_ready), .enabled(), .leds(kbd_leds), .flushed()
);

wire       umo_valid, umo_ready, mouse_enabled, mouse_flushed;
wire [7:0] umo_data;

usb_mouse umouse (
    .clk      (clk),
    .rst_n    (rst_n),
    .usbclk   (usb_clk),
    .usbrst_n (usb_rst_n),
    .u_rep(um_rep), .u_on(um_on), .u_btn(um_btn), .u_dx(um_dx), .u_dy(um_dy),
    .enabled  (mouse_enabled),
    .abort    (mouse_flushed),
    .out_valid(umo_valid),
    .out_data (umo_data),
    .out_ready(umo_ready)
);

// ---------------------------------------------------------------- game port (0x201): a USB gamepad on either port
gameport #(.CLK_HZ(CLK_HZ)) gp (
    .clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write),
    .sel(sel_gp), .io_readdatavalid(gio_readdatavalid), .io_readdata(gio_readdata),
    .dev_type({ pad_on, pad_on }),
    .pad_l(pad[11]), .pad_r(pad[10]), .pad_u(pad[9]), .pad_d(pad[8]),
    .pad_a(pad[7]), .pad_b(pad[6]), .pad_x(pad[5]), .pad_y(pad[4]), .kbmode(pad_kbmode),
    .dbg_wd(usb2_dbg_wd), .dbg_type_kbd(usb_dev_type), .dbg_type_mouse(usb2_dev_type), .dbg_conerr(usb2_conerr),
    .dbg_conn(usb2_dbg_conn), .dbg_pc(usb2_dbg_pc)
);

ps2_device #(.MOUSE(1)) mouse (
    .clk(clk), .rst_n(rst_n),
    .h_valid(ms_h_valid), .h_data(ms_h_data), .d_valid(ms_d_valid), .d_data(ms_d_data), .d_pop(ms_d_pop),
    .in_valid(umo_valid), .in_data(umo_data), .in_ready(umo_ready), .enabled(mouse_enabled),
    .flushed(mouse_flushed)
);

wire [71:0] pic_dbg;
`ifdef CORE3
wire [71:0] pic_dbg_m = { x_pst, pic_dbg[23:8], 8'd0 };   // (the PIC's state sampled from clk_cpu; last 20h byte: not kept)
`else
wire [71:0] pic_dbg_m = pic_dbg;
`endif
`ifdef DEBUG_SNAP
`ifdef CORE3
// (the debug snapshot's dwords 21-23: master / slave { IMR, ISR, IRR }, { INTR, hold, vector } as the PIC presents them;
//  bus75: the PIC is on clk_cpu, no irq_hold handshake any more - the hold bit is 0)
assign snap_pic = { irq_do, 1'b0, 6'd0, irq_vector, 16'd0, 8'd0, pic_dbg_m[47:24], 8'd0, pic_dbg_m[71:48] };
`endif
`endif
`ifndef CORE3
wire        pp_int_do;
wire [7:0]  pp_int_vec;
`endif
`ifdef SYS1CLK
localparam PP_PIC = 1;
`elsif CORE3
localparam PP_PIC = 0;                          // the PIC is on clk_cpu (above)
`else
localparam PP_PIC = 1;
assign irq_do     = pp_int_do;
assign irq_vector = pp_int_vec;
wire [15:0] pp_irq_lines;
`endif
pc_peripherals #(.CLK_HZ(CLK_HZ), .PIC(PP_PIC)) periph (
    .clk             (clk),
    .rst_n           (rst_n),                 // system reset: a CPU-only reset keeps the devices (and their config)
    .warm            (cfg_warm),
    .io_address      (io_address),
    .io_byteenable   (io_byteenable),
    .io_read         (io_read  && sel_pc),
    .io_write        (io_write && sel_pc),
    .io_writedata    (io_writedata),
    .io_waitrequest  (pio_waitrequest),
    .io_readdatavalid(pio_readdatavalid),
    .io_readdata     (pio_readdata),
    .interrupt_do    (pp_int_do),
    .interrupt_vector(pp_int_vec),
    .interrupt_done  (irq_done),
    .irq_lines       (pp_irq_lines),
    .cfg_dev         (cfg_dev),
    .cfg_addr        (cfg_addr),
    .cfg_data        (cfg_data),
    .cfg_write       (cfg_write),
    .kb_h_valid(kb_h_valid), .kb_h_data(kb_h_data), .kb_d_valid(kb_d_valid), .kb_d_data(kb_d_data), .kb_d_pop(kb_d_pop),
    .ms_h_valid(ms_h_valid), .ms_h_data(ms_h_data), .ms_d_valid(ms_d_valid), .ms_d_data(ms_d_data), .ms_d_pop(ms_d_pop),
    .cpu_reset_req   (cpu_reset_req),
    .irq_ide         (hdd_irq),
    .irq_net         (net_irq),
    .irq_sb          (sb_irq),
    .dma_avm_address       (dma_avm_address),
    .dma_avm_read          (dma_avm_read),
    .dma_avm_write         (dma_avm_write),
    .dma_avm_writedata     (dma_avm_writedata),
    .dma_avm_waitrequest   (dma_avm_waitrequest),
    .dma_avm_readdatavalid (dma_avm_readdatavalid),
    .dma_avm_readdata      (dma_avm_readdata),
    .fd_dma_req(fd_dma_req), .fd_dma_ack(fd_dma_ack), .fd_dma_tc(fd_dma_tc), .fd_dma_writedata(fd_dma_wd), .irq_fdc(fdc_irq),
    .sb_dma_req            (sb_dma_req),
    .sb_dma_ack            (sb_dma_ack),
    .sb_dma_readdata       (sb_dma_readdata),
    .sb_dma_writedata      (sb_dma_writedata),
    .dw_avm_address        (dw_avm_address),
    .dw_avm_read           (dw_avm_read),
    .dw_avm_write          (dw_avm_write),
    .dw_avm_writedata      (dw_avm_writedata),
    .dw_avm_waitrequest    (dw_avm_waitrequest),
    .dw_avm_readdatavalid  (dw_avm_readdatavalid),
    .dw_avm_readdata       (dw_avm_readdata),
    .sb_dma16_req          (sb_dma16_req),
    .sb_dma16_ack          (sb_dma16_ack),
    .sb_dma16_readdata     (sb_dma16_readdata),
    .sb_dma16_writedata    (sb_dma16_writedata),
    .irq_fpu         (fpu_irq13),
    .speaker         (),
    .pic_dbg         (pic_dbg)
);

// ---------------------------------------------------------------- IDE hard disk on the SD card
// ide_sd: the ATA registers (1F0h-1F7h, 3F6h, IRQ 14), a sector ring buffer and the SD card through sd_host
// (read-ahead streams; docs/IDE_SD.md). boot_config writes the IDENTIFY data and the geometry (dev 3) before
// the CPU starts.
wire        hdd_io_read, hdd_io_write;
wire [31:0] hdd_io_readdata;
wire        h3f6_read, h3f6_write;
wire [7:0]  h3f6_rd8;
wire        hdd_io_a2;
wire [3:0]  hdd_io_be;
wire [31:0] hdd_io_wd;

// (sys100 V3) 1F0h-1F7h through a register: +1 clock per port read (1F0h data: 3 clocks in place of 2), writes as before
avalon_wait1r #(.DW(32), .AW(1)) hdd_io_wait (
    .clk(clk), .rst_n(rst_n),
    .m_read(io_read && sel_hdd), .m_write(io_write && sel_hdd),
    .m_address(io_address[2]), .m_byteenable(io_byteenable), .m_writedata(io_writedata),
    .m_waitrequest(hio_waitrequest), .m_readdatavalid(hio_readdatavalid), .m_readdata(hio_readdata),
    .s_read(hdd_io_read), .s_write(hdd_io_write), .s_address(hdd_io_a2), .s_byteenable(hdd_io_be),
    .s_writedata(hdd_io_wd), .s_readdata(hdd_io_readdata)
);

avalon_wait1 hdd_3f6_wait (
    .clk(clk), .rst_n(rst_n),
    .m_read(io_read && sel_ide3f6), .m_write(io_write && sel_ide3f6),
    .m_waitrequest(h3f6_waitrequest), .m_readdatavalid(h3f6_readdatavalid), .m_readdata(h3f6_readdata),
    .s_read(h3f6_read), .s_write(h3f6_write), .s_readdata({ 8'hFF, h3f6_rd8, 16'hFFFF })
);

// ours: ATA on the SD card with read-ahead (hw/rtl/port/ide_sd.v + sd_host.v, docs/IDE_SD.md)
// CD-ROM drive (the primary channel's slave): CD_DISCS disc slots, 32 extents each (define CD_DISCS=64 / 128 to change)
`ifdef CD_DISCS
localparam integer CD_DISCS = `CD_DISCS;
`else
localparam integer CD_DISCS = 32;
`endif
wire [15:0] ide_retries;
wire        ide_slow;
assign      ide_diag = { ide_slow, ide_retries > 16'd127 ? 7'd127 : ide_retries[6:0] };
ide_sd #(.CLK_HZ(CLK_HZ), .CD_DISCS(CD_DISCS)) hdd_inst (
    .cd_l                   (cd_aud_l),                 // CD audio into the SB16's mix (CD_AUDIO; else 0)
    .cd_r                   (cd_aud_r),
    .clk                    (clk),
    .rst_n                  (rst_n),
    .irq                    (hdd_irq),
    .io_address             (hdd_io_a2),
    .io_byteenable          (hdd_io_be),
    .io_read                (hdd_io_read),
    .io_readdata            (hdd_io_readdata),
    .io_write               (hdd_io_write),
    .io_writedata           (hdd_io_wd),
    .ide_3f6_read           (h3f6_read),
    .ide_3f6_readdata       (h3f6_rd8),
    .ide_3f6_write          (h3f6_write),
    .ide_3f6_writedata      (io_writedata[23:16]),
    .mgmt_address           (cfg_addr[2:0]),
    .mgmt_write             (cfg_write && cfg_dev == 8'd3),
    .mgmt_writedata         (cfg_data),
    .cp_write               (io_write && sel_hdcfg),
    .cp_read                (io_read && sel_hdcfg),
    .cp_a2                  (io_address[2]),
    .cp_a3                  (io_address[3]),
    .cp_wd                  (io_writedata),
    .cp_rd                  (hdcfg_rd),
    .fx_ins(fx_ins), .fx_go(fx_go), .fx_dir(fx_dir), .fx_lba(fx_lba), .fx_done(fx_done), .fx_err(fx_err),
    .fx_use(fx_use), .fx_we(fx_we), .fx_a(fx_a), .fx_wd(fx_wd), .fx_q(fx_q),
    .mn_ta                  (fx_tb ? (CD_DISCS * 32) | { 3'd0, fx_ta } : mn_ta), .mn_tq(mn_tq), .mn_ld(mn_ld), .mn_none(mn_none), .mn_idx(mn_idx),
    .mn_ok                  (mn_ok), .mn_present(mn_present), .mn_cur(mn_cur),
    .mn_fd                  (mn_fd), .mf_ok(mf_ok), .mf_present(mf_present), .mf_cur(mf_cur),
    .stat_retries           (ide_retries), .stat_slow(ide_slow),
    .sd_clk                 (sd_clk),
    .sd_cmd                 (sd_cmd),
    .sd_dat                 (sd_dat)
);

// ---------------------------------------------------------------- floppy controller (FDC; docs/FLOPPY.md "Option B")
wire        fx_ins, fx_go, fx_dir, fx_done, fx_err, fx_use, fx_we, fx_trd, mn_busy;
wire [31:0] fx_lba, fx_wd, fx_q;
wire [6:0]  fx_a;
wire [9:0]  fx_ta;
wire        fx_tb = fx_trd && !mn_busy;
wire        fd_dma_req, fd_dma_ack, fd_dma_tc, fdc_irq;
wire [7:0]  fd_dma_wd;
`ifdef FDC
wire        fio_rd, fio_wr, fio_a2;
wire [3:0]  fio_be;
wire [31:0] fio_wd;
wire [7:0]  fio_q;
reg         fio_rd_q;
always @(posedge clk) fio_rd_q <= rst_n && fio_rd;
wire [1:0]  fio_ln = fio_be[0] ? 2'd0 : fio_be[1] ? 2'd1 : fio_be[2] ? 2'd2 : 2'd3;
reg  [1:0]  fio_lq;
always @(posedge clk) fio_lq <= fio_ln;
avalon_wait1r #(.DW(32), .AW(1)) fdc_wait (
    .clk(clk), .rst_n(rst_n), .m_read(io_read && sel_fdc), .m_write(io_write && sel_fdc),
    .m_address(io_address[2]), .m_byteenable(io_byteenable), .m_writedata(io_writedata),
    .m_waitrequest(fio_waitrequest), .m_readdatavalid(fio_readdatavalid), .m_readdata(fio_readdata),
    .s_read(fio_rd), .s_write(fio_wr), .s_address(fio_a2), .s_byteenable(fio_be), .s_writedata(fio_wd),
    .s_readdata({ fio_lq == 2'd3 ? fio_q : 8'hFF, fio_lq == 2'd2 ? fio_q : 8'hFF, fio_lq == 2'd1 ? fio_q : 8'hFF, fio_lq == 2'd0 ? fio_q : 8'hFF })
);
fdc #(.CLK_HZ(CLK_HZ)) fdc_inst (
    .clk(clk), .rst_n(rst_n), .a({ fio_a2, fio_ln }), .wr(fio_wr), .rd(fio_rd && !fio_rd_q), .wdata(fio_wd[8 * fio_ln +: 8]), .rdata(fio_q),
    .irq(fdc_irq), .dreq(fd_dma_req), .dack(fd_dma_ack), .dtc(fd_dma_tc), .dma_rd(sb_dma_readdata), .dma_wd(fd_dma_wd),
    .f_ok(mf_ok), .f_pres(mf_present), .f_idx(mf_cur[4:0]), .f_ins(fx_ins), .tb_busy(mn_busy), .tb_rd(fx_trd), .tb_a(fx_ta), .tb_q(mn_tq),
    .bx_go(fx_go), .bx_dir(fx_dir), .bx_lba(fx_lba), .bx_done(fx_done), .bx_err(fx_err),
    .bf_use(fx_use), .bf_a(fx_a), .bf_we(fx_we), .bf_wd(fx_wd), .bf_q(fx_q)
);
`else
assign { fio_waitrequest, fio_readdatavalid, fx_go, fx_dir, fx_use, fx_we, fx_trd, fd_dma_req, fdc_irq } = 9'd0;
assign fio_readdata = 32'd0;
assign fx_lba = 32'd0;
assign fx_wd = 32'd0;
assign fx_a = 7'd0;
assign fx_ta = 10'd0;
assign fd_dma_wd = 8'hFF;
`endif

// The CD-ROM disc menu (docs/IDE_SD.md "The disc menu"): Ctrl+Alt+Scroll Lock (kbd_hotkey, in the keyboard's byte
// stream below) opens it; cd_menu reads the drive's disc table, changes the disc, asks flash_nv for the settings
// record and fills the overlays' character buffer (osd_overlay, one per video path, below).
cd_menu #(.CD_DISCS(CD_DISCS)) cdmenu (
    .clk(clk), .rst_n(rst_n),
    .open(mn_open), .close(mn_close), .kev(mn_kev), .kcode(mn_kcode),
    .t_a(mn_ta), .t_q(mn_tq), .drv_ok(mn_ok), .m_present(mn_present), .m_idx(mn_cur),
    .f_ok(mf_ok), .f_present(mf_present), .f_idx(mf_cur), .ld_fd(mn_fd),
    .ld_req(mn_ld), .ld_none(mn_none), .ld_idx(mn_idx),
    .nv_req(mn_nv_req), .nv_flags(mn_nv_flags), .nv_ncrc(mn_nv_ncrc), .nv_size(mn_nv_size),
    .busy(mn_busy), .show(mn_show), .cb_we(mn_cb_we), .cb_a(mn_cb_a), .cb_d(mn_cb_d)
);

// BIOS diagnostics (debug ports, POST codes, hang locator) share the UART with the
// console port; the console has priority.
wire       dbg_valid;
wire [7:0] dbg_data;
wire       console_wr = io_write && sel_console;

// SW2 I/O trace and the heartbeat's user-IP field: build option DEBUG_TRACE (off: the
// logic behind them is optimized away; the heartbeat, POST codes and port E9 stay)
`ifdef DEBUG_TRACE
wire dbg_trace_on = 1'b1;
`else
wire dbg_trace_on = 1'b0;
`endif
// the debug monitor's memory taps (heartbeat: the last read address "@", memory counters, L2 hits)
wire [31:0] dm_address;
wire [2:0]  dm_burstcount;
wire        dm_read, dm_write, dm_readdatavalid, dm_waitrequest, dm_l2_hit;
`ifdef CORE3
// core 3: the CPU's memory master and the L2 are on clk_cpu. The last read address is kept there and sampled on clk
// (quasi-static, may be torn mid-change); each new value is shown to the monitor as one single-beat read. L2 hits: a
// toggle per hit (a lookup takes >= 3 clk_cpu cycles: one clk cycle at least). The write / stall / idle counters
// see nothing (zero).
reg  [31:0] lr_c;                               // clk_cpu: the CPU's last read address
reg         l2t_c;
always @(posedge clk_cpu) begin
    if (avm_read && !avm_waitrequest) lr_c <= avm_address;
    if (!rst_n_c) l2t_c <= 1'b0; else if (l2_hit) l2t_c <= ~l2t_c;
end
reg  [31:0] lr_s1, lr_s2, lr_s3;
(* ASYNC_REG = "TRUE" *) reg [2:0] l2t_s;
reg         lr_rv;
always @(posedge clk) begin
    lr_s1 <= lr_c; lr_s2 <= lr_s1; lr_s3 <= lr_s2; lr_rv <= lr_s3 != lr_s2;
    l2t_s <= { l2t_s[1:0], l2t_c };
end
assign dm_address       = lr_s2;
assign dm_burstcount    = 3'd1;
assign dm_read          = lr_s3 != lr_s2;
assign dm_write         = 1'b0;
assign dm_readdatavalid = lr_rv;
assign dm_waitrequest   = 1'b0;
assign dm_l2_hit        = l2t_s[2] ^ l2t_s[1];
`else
assign dm_address       = avm_address;
assign dm_burstcount    = avm_burstcount;
assign dm_read          = avm_read;
assign dm_write         = avm_write;
assign dm_readdatavalid = avm_readdatavalid;
assign dm_waitrequest   = avm_waitrequest;
assign dm_l2_hit        = l2_hit;
`endif
`ifdef PROFILE_WHY
// (a sample every ~2 ms at 90 MHz: 12 bytes, ~6 kB/s of the UART's 11.5; not a round number, so that it drifts against timers)
debug_monitor #(.HB_CYCLES(HB_CYCLES), .PROF_CYCLES(178931)) dbgmon (
    .why            (c_why),
`else
debug_monitor #(.HB_CYCLES(HB_CYCLES)) dbgmon (
`endif
    .clk            (clk),
    .rst_n          (rst_n),
    .io_address     (io_address),
    .io_byteenable  (io_byteenable),
    .io_read        (io_read),
    .io_write       (io_write),
    .io_writedata   (io_writedata),
    .io_waitrequest (io_waitrequest),
    .io_readdatavalid(io_readdatavalid),
    .io_readdata    (io_readdata),
    .io_trace       (dbg_trace_on && io_trace),
    .snap_valid     (snap_valid),
    .snap_data      (snap_data),
    .snap_ready     (snap_ready),
    .dbg_stall      (dbg_stall),
    .mem_address    (dm_address),
    .mem_read       (dm_read),
    .mem_write      (dm_write),
    .mem_burstcount (dm_burstcount),
    .mem_readdatavalid(dm_readdatavalid),
    .mem_waitrequest(dm_waitrequest),
    .l2_hit         (dm_l2_hit),
    .linear_ip      (cpu_linear_ip),
    .user_code      (dbg_trace_on && cpu_user),
    .irq_done       (irq_done),
    .irq_vector     (irq_vector),
`ifdef PIC_DBG
    // heartbeat ID = { PIC master IMR, ISR, IRR, PIT IRQ 0 edges (running) },
    // IV[31:8] = { slave ISR, last 43h byte, last 20h byte }
    .vdbg_a         ({ pic_dbg_m[71:48], pic_dbg_m[23:16] }),
    .vdbg_b         ({ pic_dbg_m[39:32], pic_dbg_m[15:0] }),
`elsif IRQ_DBG
    .vdbg_a         ({ iq_if[31:16], iq_req[31:16] }),
    .vdbg_b         ({ iq_both[31:16], 8'd0 }),
`else
    // (stallw) while the CPU is held in reset (a warm reset that does not come back: BTN0 on C3w6), vdbg_a shows
    // why: { A5h, 8'd0, 8'd0, bl_rst_n nv_idle_ok bl_done bl_in xg_pend cfg_done kbc_rst_cnt==0 c_rst_n }
    .vdbg_a         (cpu_rst_n ? { sv_drops, asvga_start } :
                     { 8'hA5, 16'd0, bl_rst_n, nv_idle_ok, bl_done, bl_in, xg_pend, cfg_done, kbc_rst_cnt == 5'd0, c_rst_n }),
    .vdbg_b         ({ g2b8(uf_g2), g2b8(ov_g2), asvga_offw }),
`endif
    .out_valid      (dbg_valid),
    .out_data       (dbg_data),
    .out_ready      (uart_ready && !console_wr)
);

uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) uart (
    .clk  (clk),
    .rst_n(rst_n),
    .valid(console_wr || dbg_valid),
    .data (console_wr ? io_byte : dbg_data),
    .ready(uart_ready),
    .tx   (uart_tx)
);

always @(posedge clk) begin
    if (!rst_n) begin
        done                <= 1'b0;
        exit_code           <= 8'd0;
        local_readdatavalid <= 1'b0;
    end else begin
        local_readdatavalid <= io_read && sel_local;
        if (io_write && sel_exit && io_byteenable[0]) begin
            done      <= 1'b1;
            exit_code <= io_byte;
        end
    end
end

// ---------------------------------------------------------------- VGA
// Our VGA (docs/VGA_OWN.md): registers + CPU data path on clk, VGA memory in DDR3, drawn by vga_render on the
// pixel clock from DDR3 lines it fetches on the scanout port (shared with svga_scanout).
wire        std_graphic;                        // attribute mode control bit 0 (clk domain)
wire        vr_sc_req, vr_sc_ack, vr_sc_data_valid;
wire [23:0] vr_sc_line;
wire [15:0] vga_late;                           // (debug) scan lines not fetched in time
// (sys100 V4, SYS1CLK) the VGA memory window through a register slice: a request from the arbiter / mem_map (CPU,
// DMA, blitter) no longer reaches the VGA core's take_m / take_i in the same clock (parb -> palette / DMA / VGA
// state, -0.83 at 100 MHz). Writes are posted in it; a port access after them still comes second: the core takes
// a memory command before a port access, and the slice shows a command the clock after it took it, before the
// CPU's next I/O can arrive. +1 clock per window access.
wire [31:0] vq_address, vq_writedata;
wire [3:0]  vq_byteenable;
wire [2:0]  vq_burstcount;
wire        vq_read, vq_write, vq_waitrequest;
`ifdef SYS1CLK
avm_slice2 #(.AW(32), .DW(32), .BW(3)) vslice (
    .clk(clk), .rst_n(rst_n),
    .m_address(vm_address), .m_byteenable(vm_byteenable), .m_burstcount(vm_burstcount), .m_read(vm_read),
    .m_write(vm_write), .m_writedata(vm_writedata), .m_waitrequest(vm_waitrequest),
    .s_address(vq_address), .s_byteenable(vq_byteenable), .s_burstcount(vq_burstcount), .s_read(vq_read),
    .s_write(vq_write), .s_writedata(vq_writedata), .s_waitrequest(vq_waitrequest), .pend()
);
`else
assign vq_address = vm_address; assign vq_byteenable = vm_byteenable; assign vq_burstcount = vm_burstcount;
assign vq_read = vm_read; assign vq_write = vm_write; assign vq_writedata = vm_writedata;
assign vm_waitrequest = vq_waitrequest;
`endif
vga_own vga_inst (
    .clk(clk), .rst_n(rst_n),
    .m_address(vq_address), .m_byteenable(vq_byteenable), .m_read(vq_read), .m_write(vq_write),
    .m_writedata(vq_writedata), .m_burstcount(vq_burstcount), .m_waitrequest(vq_waitrequest),
    .m_readdatavalid(vm_readdatavalid), .m_readdata(vm_readdata),
    .i_address(io_address), .i_byteenable(io_byteenable), .i_read(io_read && sel_vga), .i_write(io_write && sel_vga),
    .i_writedata(io_writedata), .i_waitrequest(vio_waitrequest), .i_readdatavalid(vio_readdatavalid), .i_readdata(vio_readdata),
    .d_address(vg_address), .d_byteenable(vg_byteenable), .d_read(vg_read), .d_write(vg_write),
    .d_writedata(vg_writedata), .d_burstcount(vg_burstcount), .d_waitrequest(vg_waitrequest),
    .d_readdatavalid(vg_readdatavalid), .d_readdata(vg_rdata),
    .ui_clk(ui_clk), .ui_rst(ui_rst),
    .sc_req(vr_sc_req), .sc_line(vr_sc_line), .sc_ack(vr_sc_ack), .sc_data_valid(vr_sc_data_valid), .sc_data(sc_data),
    .svga_active(sv_active),
    .clk_px(clk_vga), .rst_px_n(rst_vga_n),
    .hs(std_hs), .vs(std_vs), .blank_n(std_blank_n), .r(std_r), .g(std_g), .b(std_b),
    .clock_select(std_clock_select), .graphic_mode(std_graphic), .dbg_late(vga_late), .pos(asvga_pos[47:0])
);
vga_sc_mux scmux (
    .clk(ui_clk), .rst(ui_rst),
    .a_req(sc_req), .a_line(sc_line), .a_ack(sc_ack), .a_data_valid(sc_data_valid),
    .b_req(vr_sc_req), .b_line(vr_sc_line), .b_ack(vr_sc_ack), .b_data_valid(vr_sc_data_valid),
    .s_req(ddr_sc_req), .s_line(ddr_sc_line), .s_ack(ddr_sc_ack), .s_data_valid(ddr_sc_data_valid)
);

// ---------------------------------------------------------------- SVGA scanout
// ASVGA modes are shown from the linear framebuffer (DDR3 128 MB+) on their own pixel
// clock; otherwise the standard VGA output. The two are registered in their own
// clock domains and selected here (a switch glitch only lasts until the next frame).
wire        std_blank_n, std_hs, std_vs;
wire [7:0]  std_r, std_g, std_b;
wire [1:0]  std_clock_select;
wire        sv_active, sv_blank_n, sv_hs, sv_vs, sv_vretrace;
wire [7:0]  sv_uf_gray, sv_ovf_gray, sv_inflight, sv_drops;
wire [7:0]  sv_r, sv_g, sv_b;

`ifdef SCAN_BRAM
localparam SCAN_ABITS = 9;                      // 512 lines of 16 bytes (block RAM): ~6 rows at 640x480x16 - rides out
`else                                           // DDR3 stalls that underflowed 128 (one shifted frame, 22 Nov 2026)
localparam SCAN_ABITS = 7;
`endif
svga_scanout #(.ABITS(SCAN_ABITS)) scanout (
    .clk(clk), .clk_sel(svga_clock_select), .mode_dac8(asvga_dac8), .pos(asvga_pos[79:32]),
    .cur_en(cur_en), .cur_x(cur_x), .cur_y(cur_y), .cur_we(cur_we), .cur_wa(cur_wa), .cur_wd(cq_writedata), .cur_col(cur_col),
    .pal_we(pal_we), .pal_index(pal_we_idx), .pal_rgb(pal_rgb),
    .ds_we(ds_we), .flip_pend(sv_flip_pend), .st_line(sv_st_line), .st_vb(sv_st_vb), .st_tog(sv_st_tog),
    .mode_enabled(asvga_enabled), .mode_xres(asvga_xres), .mode_yres(asvga_yres), .mode_bpp(asvga_bpp),
    .mode_start(asvga_start), .mode_stride(asvga_stride),
    .ui_clk(ui_clk), .ui_rst(ui_rst),
    .sc_req(sc_req), .sc_line(sc_line), .sc_ack(sc_ack), .sc_data_valid(sc_data_valid), .sc_data(sc_data),
    .clk_px(clk_svga), .rst_px_n(rst_svga_n),
    .active(sv_active), .hs(sv_hs), .vs(sv_vs), .blank_n(sv_blank_n), .vretrace(sv_vretrace), .r(sv_r), .g(sv_g), .b(sv_b),
    .dbg_uf_gray(sv_uf_gray), .dbg_ovf_gray(sv_ovf_gray), .dbg_inflight(sv_inflight), .dbg_mode_drops(sv_drops)
);
// (H2, 5 Dec 2026) while ASVGA shows a mode, a 3DAh read reports the SVGA's retrace: bit 3 = vertical sync, bit 0 =
// blanking (display disabled). The read still goes to the VGA (its attribute flip-flop reset, the other bits).
reg  [2:0]  sv_vr_s, sv_bl_s, sv_act_s;         // clk_svga -> clk
reg         vio_3da;                            // the VGA read in flight is of 3DAh
always @(posedge clk) begin
    sv_vr_s  <= { sv_vr_s[1:0], sv_vretrace };
    sv_bl_s  <= { sv_bl_s[1:0], !sv_blank_n };
    sv_act_s <= { sv_act_s[1:0], sv_active };
    if (io_read && sel_vga) vio_3da <= io_address == 16'h03D8 && io_byteenable[2];
end
wire        sv_retr = asvga_enabled && sv_act_s[2] && vio_3da;

// (H3) 8-bit DAC read-back: our VGA keeps 6 bits per DAC entry, so while ASVGA is on with the 8-bit DAC (ENABLE
// bit 5) a 3C9h read returns the value as written, from a copy of the SVGA palette (written by dac_snoop). The read
// index follows the VGA's: 3C7h sets it (and read mode), 3C8h ends read mode, each 3C9h read takes R, G, B in turn.
(* ram_style = "block" *) reg [23:0] pal_shadow [0:255];
reg  [23:0] pal_sq;
reg  [7:0]  pr_idx;
reg  [1:0]  pr_comp;
reg         pr_mode, vio_dac;
reg  [7:0]  pr_byte;
always @(posedge clk) begin
    if (pal_we) pal_shadow[pal_we_idx] <= pal_rgb;
    pal_sq <= pal_shadow[pr_idx];
end
always @(posedge clk) begin
    if (!rst_n) begin
        pr_idx <= 8'd0; pr_comp <= 2'd0; pr_mode <= 1'b0; vio_dac <= 1'b0;
    end else begin
        if (io_write && !io_waitrequest && io_address == 16'h03C4 && io_byteenable[3]) begin
            pr_idx <= io_writedata[31:24]; pr_comp <= 2'd0; pr_mode <= 1'b1;
        end
        if (io_write && !io_waitrequest && io_address == 16'h03C8 && io_byteenable[0]) pr_mode <= 1'b0;
        if (io_read && !io_waitrequest && sel_vga) begin
            vio_dac <= io_address == 16'h03C8 && io_byteenable[1] && pr_mode;
            if (io_address == 16'h03C8 && io_byteenable[1]) begin
                pr_byte <= pr_comp == 2'd0 ? pal_sq[23:16] : pr_comp == 2'd1 ? pal_sq[15:8] : pal_sq[7:0];
                if (pr_comp == 2'd2) begin pr_comp <= 2'd0; pr_idx <= pr_idx + 8'd1; end
                else pr_comp <= pr_comp + 2'd1;
            end
        end
    end
end
wire        sv_dac8 = asvga_enabled && asvga_dac8 && vio_dac;
assign vio_rd = sv_retr ? { vio_readdata[31:20], sv_vr_s[2], vio_readdata[18:17], sv_bl_s[2], vio_readdata[15:0] } :
                sv_dac8 ? { vio_readdata[31:16], pr_byte, vio_readdata[7:0] }
                        : vio_readdata;
// VIDEO_DBG: the scanout's counters into clk, for the heartbeat (gray counts stay
// readable through the synchronizers; inflight changes once a frame)
(* ASYNC_REG = "TRUE" *) reg [7:0] uf_g1, uf_g2, ov_g1, ov_g2, infl1, infl2;
always @(posedge clk) begin
    uf_g1 <= sv_uf_gray; uf_g2 <= uf_g1; ov_g1 <= sv_ovf_gray; ov_g2 <= ov_g1; infl1 <= sv_inflight; infl2 <= infl1;
end
function [7:0] g2b8(input [7:0] g);
    integer k;
    begin g2b8[7] = g[7]; for (k = 6; k >= 0; k = k - 1) g2b8[k] = g2b8[k + 1] ^ g[k]; end
endfunction

// the CD-ROM menu over each path's picture, in its own pixel clock domain (one font ROM, a port each)
wire        ov_std_blank_n, ov_std_hs, ov_std_vs, ov_sv_blank_n, ov_sv_hs, ov_sv_vs;
wire [7:0]  ov_std_r, ov_std_g, ov_std_b, ov_sv_r, ov_sv_g, ov_sv_b, ov_std_fq, ov_sv_fq;
wire [10:0] ov_std_fa, ov_sv_fa;
osd_font osdfont (.clk_a(clk_vga), .a_a(ov_std_fa), .q_a(ov_std_fq), .clk_b(clk_svga), .a_b(ov_sv_fa), .q_b(ov_sv_fq));
osd_overlay osd_std (
    .clk(clk), .cb_we(mn_cb_we), .cb_a(mn_cb_a), .cb_d(mn_cb_d), .show(mn_show),
    .clk_px(clk_vga), .rst_px_n(rst_vga_n),
    .hs_i(std_hs), .vs_i(std_vs), .blank_n_i(std_blank_n), .r_i(std_r), .g_i(std_g), .b_i(std_b),
    .hs_o(ov_std_hs), .vs_o(ov_std_vs), .blank_n_o(ov_std_blank_n), .r_o(ov_std_r), .g_o(ov_std_g), .b_o(ov_std_b),
    .f_a(ov_std_fa), .f_q(ov_std_fq)
);
osd_overlay osd_sv (
    .clk(clk), .cb_we(mn_cb_we), .cb_a(mn_cb_a), .cb_d(mn_cb_d), .show(mn_show),
    .clk_px(clk_svga), .rst_px_n(rst_svga_n),
    .hs_i(sv_hs), .vs_i(sv_vs), .blank_n_i(sv_blank_n), .r_i(sv_r), .g_i(sv_g), .b_i(sv_b),
    .hs_o(ov_sv_hs), .vs_o(ov_sv_vs), .blank_n_o(ov_sv_blank_n), .r_o(ov_sv_r), .g_o(ov_sv_g), .b_o(ov_sv_b),
    .f_a(ov_sv_fa), .f_q(ov_sv_fq)
);

assign vga_blank_n      = sv_active ? ov_sv_blank_n : ov_std_blank_n;
assign vga_hs           = sv_active ? ov_sv_hs      : ov_std_hs;
assign vga_vs           = sv_active ? ov_sv_vs      : ov_std_vs;
assign vga_r            = sv_active ? ov_sv_r       : ov_std_r;
assign vga_g            = sv_active ? ov_sv_g       : ov_std_g;
assign vga_b            = sv_active ? ov_sv_b       : ov_std_b;
assign vga_clock_select = std_clock_select;

// status LEDs
reg  std_graphic_s0, std_graphic_s1;
always @(posedge clk) begin std_graphic_s0 <= std_graphic; std_graphic_s1 <= std_graphic_s0; end
assign text_mode = !asvga_enabled && !std_graphic_s1;
assign disk_rd   = io_read  && !io_waitrequest && io_address == 16'h01F0;
assign disk_wr   = io_write && !io_waitrequest && io_address == 16'h01F0;

// ---------------------------------------------------------------- activity
reg activity;
`ifdef CORE3
// (the CPU's memory master is on clk_cpu: the toggle there, synchronized into clk)
always @(posedge clk_cpu) if (!rst_n_c) activity <= 1'b0; else if ((avm_read || avm_write) && !avm_waitrequest) activity <= ~activity;
(* ASYNC_REG = "TRUE" *) reg [1:0] x_act;
always @(posedge clk) x_act <= { x_act[0], activity };
assign cpu_activity = x_act[1];
`else
always @(posedge clk) if (!rst_n) activity <= 1'b0; else if ((avm_read || avm_write) && !avm_waitrequest) activity <= ~activity;
assign cpu_activity = activity;
`endif

endmodule
