// Arty A7-100T top for the PC SoC (pc_soc.v).
//
// Clocks (from the 100 MHz board oscillator: mmcm, VCO 1000 MHz, and mmcm_v for the video clocks, VCO 1104.17 MHz):
//   clk_sys 50.000 MHz  (CLKOUT1, /20)    CPU, bus, RAM, UART
//   clk_vga 25.166 MHz  (mmcm_v)           VGA pixel clock (standard 25.175), or 28.312 MHz (28.322) for 9-dot text;
//                                         a BUFGMUX switches glitch-free between the two
//   clk200  200.00 MHz  (CLKOUT2, /5)     MIG sys_clk_i + IDELAYCTRL reference
//   clk_usb 12.048 MHz  (CLKOUT4, /83)    USB low-speed host (0.4% fast; USB allows 1.5%)
//   clk_cpu 75.000 MHz  (pll_c, CORE3)    core 3; clk_fpu 66.667 MHz (pll_c) its x87 FPU - see "CORE3" below
//   clk_svga            SVGA (ASVGA) pixel clock, chosen by the mode through two BUFGMUXes:
//                       25.166 (mmcm_v), 40.000 (mmcm CLKOUT5) or 64.951 MHz (mmcm_v; 65.000)
// The MIG makes its own ui_clk (81.25 MHz) for the DDR3 side of ddr3_bridge.
//
// Memory: 256 MB DDR3L through the MIG; mem_map uses the low 128 MB. The PC is held in
// reset until the MIG reports calibration done.
//
// LEDs: LD4 (led[0]) = PASS, LD5 (led[1]) = FAIL, LD6 (led[2]) = CPU activity,
//       LD7 (led[3]) = 1 Hz heartbeat (steady on until DDR3 calibration completes).
// RGB LD0: green = Sound Blaster transfer active, blue = audio signal; SW3 = 1 kHz test tone.
// Audio out: sigma-delta on the shield header IO0 / IO1 (default, AUDIO_SD), or with AUDIO_I2S an I2S DAC on a Pmod
// (Pmod I2S2: MCLK 12.2685 MHz from mmcm_v, Fs 47.92 kHz; pins in arty_audio_i2s_jd.xdc, or _ja.xdc with EXTBOARD) - docs/AUDIO.md.
// RESET button (ck_rst_n) or BTN0 restarts. Console: USB-UART, 115200 8N1.
// VGA: Pmod VGA on JB (red/blue) + JC (green/sync), 4 bits per channel.
// SD card (the PC's IDE hard disk) on JA, 4-bit SD bus, Digilent Pmod MicroSD pinout:
//   JA1 DAT3, JA2 CMD, JA3 DAT0, JA4 CLK, JA7 DAT1, JA8 DAT2.
// EXTBOARD (build define, constraints only - hw/scripts/pc_xdc.tcl): the VGA + USB + SD extension board on JB / JC / JD
// instead (JB R + B, JC G + sync + SD CLK / CMD, JD USB + SD DAT0-3; arty_extboard.xdc); JA then free for the Pmod I2S2.
// No card-detect pin on either layout (the SD host finds the card by initializing it).
// USB port 1 on JD: JD1 = D+, JD2 = D-; port 2: JD3 / JD4 (15k pull-downs to GND), VBUS from the 5V pin.
// A keyboard, mouse or gamepad works on either port. LD4 / LD5 (led[0] / led[1]) light while port 1 / 2
// has a recognised device (or show PASS / FAIL after a test ROM exits).
// (the DDR3_LITE controller prints on the UART before the PC starts)
`ifdef DDR3_LITE
`define DDR3_OWN_UART
`endif
module arty_pc_top (
    input           clk100,
    input           ck_rst_n,
    input   [3:0]   btn,
    input   [3:0]   sw,
    output  [3:0]   led,
    output          uart_tx,
    input           uart_rx,

    // Quad-SPI configuration flash (the BIOS image at 12 MB, read once at power-up). Its
    // clock is the configuration clock pin, reached through STARTUPE2.
    output          qspi_cs_n,
    output          qspi_dq0,                   // MOSI
    input           qspi_dq1,                   // MISO
    output          qspi_dq2,                   // /WP: held high
    output          qspi_dq3,                   // /HOLD: held high

    output     [3:0] vga_r,
    output     [3:0] vga_g,
    output     [3:0] vga_b,
    output           vga_hs,
    output           vga_vs,

    inout           usb_dp,
    inout           usb_dm,
    inout           usb2_dp,                    // JD3: second USB port D+
    inout           usb2_dm,                    // JD4: second USB port D-

    output          sd_clk,
    inout           sd_cmd,
    inout   [3:0]   sd_dat,

    // Ethernet PHY (TI DP83848J, MII)
    output          eth_ref_clk,                // 25 MHz
    output          eth_rstn,
    input           eth_tx_clk,
    output          eth_tx_en,
    output  [3:0]   eth_txd,
    input           eth_rx_clk,
    input           eth_rx_dv,
    input           eth_rxerr,
    input   [3:0]   eth_rxd,
    output          eth_mdc,
    inout           eth_mdio,

`ifdef AUDIO_I2S
    // audio (Sound Blaster): an I2S DAC on a Pmod (Pmod I2S2 top row: MCLK, LRCK, SCLK, SDIN)
    output          i2s_mclk,
    output          i2s_lrck,
    output          i2s_sclk,
    output          i2s_sdin,
`ifdef I2S_XSMT
    output          i2s_xsmt,                   // JA10 (with EXTBOARD): the DAC's soft-mute input (PCM5102A XSMT), high = play
`endif
`else
    // audio (Sound Blaster): shield header IO0 = left, IO1 = right (RC low-pass each)
    output          audio_l,
    output          audio_r,
`endif
    output          led0_g,                     // RGB LD0: green = SB16 transfer, blue = audio signal
    output          led0_b,
    output          led1_b,                     // RGB LD1 blue: the display is in a VGA text mode
    output          led2_g,                     // RGB LD2 green: disk (IDE) read
    output          led3_r,                     // RGB LD3 red: disk (IDE) write

    inout   [15:0]  ddr3_dq,
    inout   [1:0]   ddr3_dqs_n,
    inout   [1:0]   ddr3_dqs_p,
    output  [13:0]  ddr3_addr,
    output  [2:0]   ddr3_ba,
    output          ddr3_ras_n,
    output          ddr3_cas_n,
    output          ddr3_we_n,
    output          ddr3_reset_n,
    output  [0:0]   ddr3_ck_p,
    output  [0:0]   ddr3_ck_n,
    output  [0:0]   ddr3_cke,
    output  [0:0]   ddr3_cs_n,
    output  [1:0]   ddr3_dm,
    output  [0:0]   ddr3_odt
);

// SYS60: the system clock at 60 MHz (VCO 1200 MHz) in place of 50 (VCO 1000 MHz); SYS55: 55.556 MHz (VCO 1000 MHz / 18);
// SYS59: 58.824 MHz (VCO 1000 MHz / 17).
// Everything that counts time in system clocks takes SYS_HZ (pc_soc CLK_HZ); the Ethernet PHY's 25 MHz then comes from
// its own MMCM output (SYS_CLK25).
`include "c3_sysclk.vh"                        // SYS1CLK: SYS75 / SYS80 / SYS85 / SYS90 / SYS95 / SYS100
`ifdef SYS1CLK
// SYS75 / SYS80 / SYS85 / SYS90 / SYS95 / SYS100 (CORE3 only, one of them, on its own): no system clock of its own - the
// CPU's clock (pll_c) runs the memory system and the devices; the main MMCM keeps SYS59's settings for its other
// outputs (25 MHz Ethernet, 200 MHz, USB, 40 MHz SVGA)
`define SYS59
`define SYS_CLK25
`ifdef SYS100
// SYS100: 100 MHz - pll_c's VCO 1000 MHz (x10) / 10; SD clock clk / 4 = 25.0 MHz (the SD default-speed maximum)
`define CPU_DIV 10
`define CPU_MULT 10
localparam SYS_HZ = 100_000_000;
`elsif SYS95
// SYS95: 95 MHz - pll_c's VCO 950 MHz (x19 / 2) / 10; SD clock clk / 4 = 23.75 MHz
`define CPU_DIV 10
`define CPU_MULT 19
`define CPU_DDIV 2
localparam SYS_HZ = 95_000_000;
`elsif SYS90
// SYS90: 90 MHz - pll_c's VCO 900 MHz (x9) / 10; SD clock clk / 4 = 22.5 MHz
`define CPU_DIV 10
`define CPU_MULT 9
localparam SYS_HZ = 90_000_000;
`elsif SYS85
// SYS85: 85 MHz - pll_c's VCO 850 MHz (x17 / 2) / 10
`define CPU_DIV 10
`define CPU_MULT 17
`define CPU_DDIV 2
localparam SYS_HZ = 85_000_000;
`elsif SYS80
// SYS80: 80 MHz - pll_c's VCO 1200 MHz / 15
`define CPU_DIV 15
localparam SYS_HZ = 80_000_000;
`else
// SYS75: 75 MHz
localparam SYS_HZ = 75_000_000;
`endif
`elsif SYS60
`define SYS_CLK25
localparam SYS_HZ = 60_000_000;
`elsif SYS59
`define SYS_CLK25
localparam SYS_HZ = 58_823_529;
`elsif SYS55
`define SYS_CLK25
localparam SYS_HZ = 55_555_556;
`else
localparam SYS_HZ = 50_000_000;
`endif

// ---------------------------------------------------------------- clocking
wire clk_fb, clk_vga_unbuf, clk_sys_unbuf, clk200_unbuf, clk28_unbuf, clk_usb_unbuf, clk_vga, clk_sys, clk200, clk_usb, locked;
wire clk40_unbuf, clk65_unbuf, clk_svga_a, clk_svga;
wire clk25_unbuf;

MMCME2_BASE #(
    .CLKIN1_PERIOD   (10.0),
    .DIVCLK_DIVIDE   (1),
`ifdef SYS60
    .CLKFBOUT_MULT_F (12.0),                    // VCO 1200 MHz
    .CLKOUT1_DIVIDE  (20),                      // 60 MHz
    .CLKOUT2_DIVIDE  (6),                       // 200 MHz
    .CLKOUT3_DIVIDE  (48),                      // 25 MHz (Ethernet PHY reference)
    .CLKOUT4_DIVIDE  (100),                     // 12.000 MHz
    .CLKOUT5_DIVIDE  (30)                       // 40 MHz
`else
    .CLKFBOUT_MULT_F (10.0),                    // VCO 1000 MHz
`ifdef SYS59
    .CLKOUT1_DIVIDE  (17),                      // 58.824 MHz
`elsif SYS55
    .CLKOUT1_DIVIDE  (18),                      // 55.556 MHz
`else
    .CLKOUT1_DIVIDE  (20),                      // 50 MHz
`endif
    .CLKOUT2_DIVIDE  (5),                       // 200 MHz
    .CLKOUT3_DIVIDE  (40),                      // 25 MHz (Ethernet PHY reference with SYS55 / SYS59; else unused: clk_sys / 2)
    .CLKOUT4_DIVIDE  (83),                      // 12.048 MHz
    .CLKOUT5_DIVIDE  (25)                       // 40 MHz
`endif
) mmcm (
    .CLKIN1  (clk100),
    .CLKFBIN (clk_fb),
    .CLKFBOUT(clk_fb),
    .CLKOUT0 (),
    .CLKOUT1 (clk_sys_unbuf),
    .CLKOUT2 (clk200_unbuf),
    .CLKOUT3 (clk25_unbuf),
    .LOCKED  (locked),
    .PWRDWN  (1'b0),
    .RST     (1'b0),
    .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2B(),
    .CLKOUT3B(), .CLKOUT4(clk_usb_unbuf), .CLKOUT5(clk40_unbuf), .CLKOUT6()
);

// The VGA / SVGA pixel clocks: their own MMCM, all three within 0.08 % of the standards (#43; the first MMCM's
// 1000 MHz gave text 28.571 and 1024x768 66.667). VCO = 100 / 3 * 33.125 = 1104.17 MHz.
// AUDIO_I2S: CLKOUT3 = the I2S DAC's MCLK, 1104.17 MHz / I2S_MCLK_DIV, I2S_MCLK_FS x Fs; SCLK = 64 x Fs. Defaults 90 / 256:
// 12.2685 MHz, Fs = 47.924 kHz. Other pairs: 60 / 384 (Fs 47.92k), 45 / 256 (Fs 95.85k, the CS4344's double speed).
// Fixed whatever the system clock (SYS75 .. SYS100). (CLKOUT5 / 6 are not usable: CLKOUT0 and CLKFBOUT are fractional.)
`ifndef I2S_MCLK_DIV
`define I2S_MCLK_DIV 90
`endif
`ifndef I2S_MCLK_FS
`define I2S_MCLK_FS 256
`endif
wire clk_vfb, locked_v, clk100_v, clk_i2s_unbuf;
BUFG bufg_100v (.I(clk100), .O(clk100_v));
MMCME2_BASE #(
    .CLKIN1_PERIOD   (10.0),
    .DIVCLK_DIVIDE   (3),
    .CLKFBOUT_MULT_F (33.125),
    .CLKOUT0_DIVIDE_F(43.875),                  // 25.166 MHz (25.175)
    .CLKOUT1_DIVIDE  (39),                      // 28.312 MHz (28.322)
    .CLKOUT2_DIVIDE  (17),                      // 64.951 MHz (65.000)
    .CLKOUT3_DIVIDE  (`I2S_MCLK_DIV)            // 12.2685 MHz (AUDIO_I2S: the DAC's MCLK)
) mmcm_v (
    .CLKIN1(clk100_v), .CLKFBIN(clk_vfb), .CLKFBOUT(clk_vfb),
    .CLKOUT0(clk_vga_unbuf), .CLKOUT1(clk28_unbuf), .CLKOUT2(clk65_unbuf), .LOCKED(locked_v),
    .PWRDWN(1'b0), .RST(1'b0),
    .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2B(), .CLKOUT3(clk_i2s_unbuf), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
);

`ifndef SYS1CLK
BUFG bufg_sys (.I(clk_sys_unbuf), .O(clk_sys));
`endif

// CORE3: the CPU's own clock (and the x87 FPU's, core 3 step 5) from a PLL on the board clock, VCO 1200 MHz:
//   clk_cpu  75.000 MHz  (CLKOUT0, /CPU_DIV = 16)   core 3 (hw/rtl/cpu/core3; c3_cross crosses to clk_sys)
//   clk_fpu  66.667 MHz  (CLKOUT1, /FPU_DIV = 18)   the FPU's domain (c3_fpu; 20 = 60 MHz, 17 = 70.6 MHz)
// Both are asynchronous to clk_sys as far as the design goes (FIFO / synchronizer crossings; build_pc.tcl constrains
// them datapath-only). Without CORE3 both are clk_sys.
`ifndef CPU_DIV
`define CPU_DIV 16
`endif
`ifndef FPU_DIV
`define FPU_DIV 18
`endif
`ifndef CPU_MULT
`define CPU_MULT 12
`endif
`ifndef CPU_DDIV
`define CPU_DDIV 1
`endif
// DDR1CLK (with SYS100 and DDR3_LITE): no PLL here - the CPU, the devices and the DDR3 controller run on one clock, the
// controller's own 100 MHz (LiteDRAM's PLL: its phase to the DDR3 pins' clocks is fixed there); clk_cpu below, "DDR3".
wire clk_cpu, clk_fpu, locked_c;
`ifdef CORE3
`ifdef DDR1CLK
assign clk_sys = clk_cpu;
assign clk_fpu = clk_cpu;
`else
wire clk_cfb, clk_cpu_unbuf, clk_fpu_unbuf;
PLLE2_BASE #(
    .CLKIN1_PERIOD  (10.0),
    .DIVCLK_DIVIDE  (`CPU_DDIV),
    .CLKFBOUT_MULT  (`CPU_MULT),                // VCO 1200 MHz (SYS85: 850)
    .CLKOUT0_DIVIDE (`CPU_DIV),
    .CLKOUT1_DIVIDE (`FPU_DIV)
) pll_c (
    .CLKIN1(clk100_v), .CLKFBIN(clk_cfb), .CLKFBOUT(clk_cfb),
    .CLKOUT0(clk_cpu_unbuf), .CLKOUT1(clk_fpu_unbuf), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
    .LOCKED(locked_c), .PWRDWN(1'b0), .RST(1'b0)
);
BUFG bufg_cpu (.I(clk_cpu_unbuf), .O(clk_cpu));
`ifdef SYS1CLK
assign clk_sys = clk_cpu;
`endif
`ifdef FPU_OLD
BUFG bufg_fpu (.I(clk_fpu_unbuf), .O(clk_fpu));
`else
assign clk_fpu = clk_cpu;                       // (docs/CORE3_FPU.md) fpu3 runs on the CPU's clock
`endif
`endif
`else
assign clk_cpu  = clk_sys;
assign clk_fpu  = clk_sys;
assign locked_c = 1'b1;
`endif
wire [1:0] vga_clock_select;
BUFGMUX bufg_vga (.I0(clk_vga_unbuf), .I1(clk28_unbuf), .S(vga_clock_select[0]), .O(clk_vga));
wire [1:0] svga_clock_select;                   // clk_sys domain (BUFGMUX switches glitch-free)
BUFGMUX bufg_svga_a (.I0(clk_vga_unbuf), .I1(clk40_unbuf), .S(svga_clock_select[0]), .O(clk_svga_a));
BUFGMUX bufg_svga   (.I0(clk_svga_a),    .I1(clk65_unbuf), .S(svga_clock_select[1]), .O(clk_svga));
BUFG bufg_200 (.I(clk200_unbuf),  .O(clk200));
BUFG bufg_usb (.I(clk_usb_unbuf), .O(clk_usb));

// SW3: Sound Blaster 1 kHz test tone; RGB LD0 status from the card
reg sw3_s0 = 1'b0, sw3_s1 = 1'b0;
always @(posedge clk_sys) begin sw3_s0 <= sw[3]; sw3_s1 <= sw3_s0; end
wire sb_led_a, sb_led_s;

// Sound Blaster output. AUDIO_I2S: the card's 16-bit mix (clk_sys) -> i2s_tx (box average per frame, a toggle
// handshake into clk_i2s) -> an I2S DAC (Pmod I2S2's CS4344, slave). MCLK leaves through an ODDR (clock forwarding).
// Otherwise the card's sigma-delta bit streams go straight to the pins.
wire [15:0] audio_pcm_l, audio_pcm_r;
`ifdef AUDIO_I2S
wire clk_i2s;
BUFG bufg_i2s (.I(clk_i2s_unbuf), .O(clk_i2s));
// I2S_NO_MCLK: MCLK held low - a PCM5102A then runs from its own PLL on BCK (3-wire mode; a DAC-board test)
`ifdef I2S_NO_MCLK
localparam I2S_MCLK_ON = 1'b0;
`else
localparam I2S_MCLK_ON = 1'b1;
`endif
ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) i2s_mclk_oddr (
    .Q(i2s_mclk), .C(clk_i2s), .CE(1'b1), .D1(I2S_MCLK_ON), .D2(1'b0), .R(1'b0), .S(1'b0));
i2s_tx #(.MCLK_FS(`I2S_MCLK_FS), .BITS(24)) i2s (
    .clk(clk_sys), .pcm_l(audio_pcm_l), .pcm_r(audio_pcm_r),
    .mclk(clk_i2s), .lrck(i2s_lrck), .sclk(i2s_sclk), .sdin(i2s_sdin));
`ifdef I2S_XSMT
// I2S_XSMT (a PCM5102A board, its XSMT pulled down by 10K and wired to JA10): unmuted once the I2S clock runs
assign i2s_xsmt = locked_v;
`endif
`endif

// Ethernet PHY: 25 MHz reference clock (clk_sys / 2, or with SYS60 / SYS59 / SYS55 the MMCM's 25 MHz output, through an
// output DDR register), reset held ~20 ms after the MMCM locks, MDIO unused (the PHY strap-configures itself and
// auto-negotiates).
`ifdef SYS_CLK25
wire clk25;
BUFG bufg_25 (.I(clk25_unbuf), .O(clk25));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) eth_ref_oddr (
    .Q(eth_ref_clk), .C(clk25), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
`else
reg eth_ref_q = 1'b0;
always @(posedge clk_sys) eth_ref_q <= ~eth_ref_q;
ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) eth_ref_oddr (
    .Q(eth_ref_clk), .C(clk_sys), .CE(1'b1), .D1(eth_ref_q), .D2(eth_ref_q), .R(1'b0), .S(1'b0));
`endif
reg [19:0] eth_rst_cnt = 20'd0;
always @(posedge clk_sys or negedge locked)
    if (!locked) eth_rst_cnt <= 20'd0;
    else if (!eth_rst_cnt[19]) eth_rst_cnt <= eth_rst_cnt + 20'd1;
assign eth_rstn = eth_rst_cnt[19];
assign eth_mdc  = 1'b0;
assign eth_mdio = 1'bz;

// USB host reset: held until the MMCM locks, released synchronously to clk_usb
reg [2:0] usb_rst_s;
always @(posedge clk_usb or negedge locked)
    if (!locked) usb_rst_s <= 3'b000;
    else         usb_rst_s <= { usb_rst_s[1:0], 1'b1 };
wire usb_rst_n = usb_rst_s[2];
wire [1:0] usb_dev_type, usb2_dev_type;

// ---------------------------------------------------------------- DDR3 (DDR3_LITE: LiteDRAM, or the MIG)
wire         ui_clk, ui_rst, calib_done;
wire [27:0]  app_addr;
wire [2:0]   app_cmd;
wire         app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_valid;
wire [127:0] app_wdf_data, app_rd_data;
wire [15:0]  app_wdf_mask;

`ifdef DDR3_LITE
// DDR3 through LiteDRAM (third_party/litedram, BSD-2: A7DDRPHY, DDR3-800, 100 MHz controller / ui_clk, its own PLL from
// the board clock) - in spec (the DRAM's DLL on), ~2,300 LUTs against the MIG's ~4,400. Built without LiteX's CPU:
// ddr3_lite_init does its sdram_init() in hardware (power-up / mode registers through the control port, then read
// leveling, printed on the UART) and lets the PC go (calib_done); ddr3_lite_app gives ddr3_bridge the MIG's
// app interface on the native port.
wire         lite_pll_locked, lite_done, lite_ok, cal_uart_tx, cal_uart_busy, lite_init_done, lite_init_error;
wire         l_cmd_valid, l_cmd_ready, l_cmd_we, l_wdata_valid, l_wdata_ready, l_rdata_valid, l_rdata_ready;
wire [23:0]  l_cmd_addr; wire [127:0] l_wdata_data; wire [15:0] l_wdata_we;
wire         n_cmd_valid, n_cmd_ready, n_cmd_we, n_wdata_valid, n_wdata_ready, n_rdata_valid, n_rdata_ready;
wire [23:0]  n_cmd_addr; wire [127:0] n_wdata_data, n_rdata_data; wire [15:0] n_wdata_we;
wire [29:0]  lwb_adr; wire [31:0] lwb_dat_w, lwb_dat_r; wire lwb_cyc, lwb_stb, lwb_we, lwb_ack; wire [3:0] lwb_sel;
ddr3_lite_app ddr_app (.clk(ui_clk), .rst(ui_rst),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
    .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data),
    .app_rd_data_valid(app_rd_data_valid),
    .cmd_valid(l_cmd_valid), .cmd_ready(l_cmd_ready), .cmd_we(l_cmd_we), .cmd_addr(l_cmd_addr),
    .wdata_valid(l_wdata_valid), .wdata_ready(l_wdata_ready), .wdata_data(l_wdata_data), .wdata_we(l_wdata_we),
    .rdata_valid(l_rdata_valid), .rdata_ready(l_rdata_ready), .rdata_data(n_rdata_data));
ddr3_lite_init ddr_init (.clk(ui_clk), .rst(ui_rst),
    .wb_adr(lwb_adr), .wb_dat_w(lwb_dat_w), .wb_cyc(lwb_cyc), .wb_stb(lwb_stb), .wb_we(lwb_we), .wb_sel(lwb_sel), .wb_ack(lwb_ack),
    .a_cmd_valid(l_cmd_valid), .a_cmd_ready(l_cmd_ready), .a_cmd_we(l_cmd_we), .a_cmd_addr(l_cmd_addr),
    .a_wdata_valid(l_wdata_valid), .a_wdata_ready(l_wdata_ready), .a_wdata_data(l_wdata_data), .a_wdata_we(l_wdata_we),
    .a_rdata_valid(l_rdata_valid), .a_rdata_ready(l_rdata_ready),
    .n_cmd_valid(n_cmd_valid), .n_cmd_ready(n_cmd_ready), .n_cmd_we(n_cmd_we), .n_cmd_addr(n_cmd_addr),
    .n_wdata_valid(n_wdata_valid), .n_wdata_ready(n_wdata_ready), .n_wdata_data(n_wdata_data), .n_wdata_we(n_wdata_we),
    .n_rdata_valid(n_rdata_valid), .n_rdata_ready(n_rdata_ready), .n_rdata_data(n_rdata_data),
    .done(lite_done), .ok(lite_ok), .uart_tx(cal_uart_tx), .uart_busy(cal_uart_busy));
litedram_core ddr_lite (.clk(clk100_v), .rst(1'b0), .pll_locked(lite_pll_locked), .user_clk(ui_clk), .user_rst(ui_rst),
    .init_done(lite_init_done), .init_error(lite_init_error),
    .ddram_a(ddr3_addr), .ddram_ba(ddr3_ba), .ddram_ras_n(ddr3_ras_n), .ddram_cas_n(ddr3_cas_n), .ddram_we_n(ddr3_we_n),
    .ddram_cs_n(ddr3_cs_n[0]), .ddram_dm(ddr3_dm), .ddram_dq(ddr3_dq), .ddram_dqs_p(ddr3_dqs_p), .ddram_dqs_n(ddr3_dqs_n),
    .ddram_clk_p(ddr3_ck_p[0]), .ddram_clk_n(ddr3_ck_n[0]), .ddram_cke(ddr3_cke[0]), .ddram_odt(ddr3_odt[0]),
    .ddram_reset_n(ddr3_reset_n),
    .user_port_native_0_cmd_valid(n_cmd_valid), .user_port_native_0_cmd_ready(n_cmd_ready), .user_port_native_0_cmd_we(n_cmd_we),
    .user_port_native_0_cmd_addr(n_cmd_addr), .user_port_native_0_wdata_valid(n_wdata_valid),
    .user_port_native_0_wdata_ready(n_wdata_ready), .user_port_native_0_wdata_data(n_wdata_data),
    .user_port_native_0_wdata_we(n_wdata_we), .user_port_native_0_rdata_valid(n_rdata_valid),
    .user_port_native_0_rdata_ready(n_rdata_ready), .user_port_native_0_rdata_data(n_rdata_data),
    .wb_ctrl_adr(lwb_adr), .wb_ctrl_dat_w(lwb_dat_w), .wb_ctrl_dat_r(lwb_dat_r), .wb_ctrl_sel(lwb_sel), .wb_ctrl_cyc(lwb_cyc),
    .wb_ctrl_stb(lwb_stb), .wb_ctrl_ack(lwb_ack), .wb_ctrl_we(lwb_we), .wb_ctrl_cti(3'd0), .wb_ctrl_bte(2'd0), .wb_ctrl_err());
assign calib_done = lite_done;
`ifdef DDR1CLK
assign clk_cpu  = ui_clk;
assign locked_c = lite_pll_locked;
`endif
wire soc_uart_tx;
assign uart_tx = cal_uart_busy ? cal_uart_tx : soc_uart_tx;   // (the UART is ddr3_lite_init's until it has printed)
wire _ddr_unused = &{ 1'b0, app_wdf_end, clk200, lite_ok, lite_pll_locked, lite_init_done, lite_init_error, lwb_dat_r, 1'b0 };
`else
mig_ddr3 mig (
    .ddr3_dq            (ddr3_dq),
    .ddr3_dqs_n         (ddr3_dqs_n),
    .ddr3_dqs_p         (ddr3_dqs_p),
    .ddr3_addr          (ddr3_addr),
    .ddr3_ba            (ddr3_ba),
    .ddr3_ras_n         (ddr3_ras_n),
    .ddr3_cas_n         (ddr3_cas_n),
    .ddr3_we_n          (ddr3_we_n),
    .ddr3_reset_n       (ddr3_reset_n),
    .ddr3_ck_p          (ddr3_ck_p),
    .ddr3_ck_n          (ddr3_ck_n),
    .ddr3_cke           (ddr3_cke),
    .ddr3_cs_n          (ddr3_cs_n),
    .ddr3_dm            (ddr3_dm),
    .ddr3_odt           (ddr3_odt),
    .sys_clk_i          (clk200),
    .clk_ref_i          (clk200),
    .sys_rst            (locked),               // active low; the PC reset button does not recalibrate
    .app_addr           (app_addr),
    .app_cmd            (app_cmd),
    .app_en             (app_en),
    .app_wdf_data       (app_wdf_data),
    .app_wdf_end        (app_wdf_end),
    .app_wdf_mask       (app_wdf_mask),
    .app_wdf_wren       (app_wdf_wren),
    .app_rd_data        (app_rd_data),
    .app_rd_data_end    (),
    .app_rd_data_valid  (app_rd_data_valid),
    .app_rdy            (app_rdy),
    .app_wdf_rdy        (app_wdf_rdy),
    .app_sr_req         (1'b0),
    .app_ref_req        (1'b0),
    .app_zq_req         (1'b0),
    .app_sr_active      (),
    .app_ref_ack        (),
    .app_zq_ack         (),
    .ui_clk             (ui_clk),
    .ui_clk_sync_rst    (ui_rst),
    .init_calib_complete(calib_done),
    .device_temp        ()
);
`endif

// ---------------------------------------------------------------- resets: async assert, sync release per domain
// The PC's own reset (8042 / port 0x92, e.g. Windows' restart) holds everything in reset
// for ~84 ms (2^22 cycles), like a press of the button: the video signal goes away long
// enough for the monitor to lock again (a 5 us reset left an LCD's sampling clock off after
// a restart - a sideways jitter until the next mode change; BTN0 cleared it). This counter
// is outside the reset it drives.
wire       sys_reset_req;
reg [21:0] soft_rst_cnt = 22'd0;
always @(posedge clk_sys)
    if (sys_reset_req)            soft_rst_cnt <= 22'h3FFFFF;
    else if (soft_rst_cnt != 0)   soft_rst_cnt <= soft_rst_cnt - 22'd1;
reg soft_rst_n = 1'b1;
always @(posedge clk_sys) soft_rst_n <= (soft_rst_cnt == 22'd0) && !sys_reset_req;

wire rst_req_n = locked && locked_v && locked_c && ck_rst_n && !btn[0] && calib_done && soft_rst_n;

// Diagnostics: why the board last reset, kept over resets (only the FPGA's configuration clears these): the reset
// request's sources as it went active - bit 0 the PLL lost lock, 1 the RESET button, 2 BTN0, 3 the DDR3
// calibration dropped, 4 the PC's own reset (8042 / port 92h / triple fault) - and how many resets there were.
// Read through the blitter's register 7 (BLTSTAT.COM): { count[15:0], 3'd0, cause[4:0] of the last reset, 8'd0 }.
reg [4:0]  rst_cause_last = 5'd0;
reg [15:0] rst_count = 16'd0;
reg        rst_req_q = 1'b1;
always @(posedge clk_sys) begin
    rst_req_q <= rst_req_n;
    if (rst_req_q && !rst_req_n) begin
        rst_cause_last <= { !soft_rst_n, !calib_done, btn[0], !ck_rst_n, !(locked && locked_v && locked_c) };
        rst_count <= rst_count + 16'd1;
    end
end
wire [31:0] rst_cause = { rst_count, 3'd0, rst_cause_last, 8'd0 };

(* ASYNC_REG = "TRUE" *) reg [3:0] rst_sys_sync;
always @(posedge clk_sys or negedge rst_req_n)
    if (!rst_req_n) rst_sys_sync <= 4'd0;
    else            rst_sys_sync <= { rst_sys_sync[2:0], 1'b1 };
wire rst_n = rst_sys_sync[3];

(* ASYNC_REG = "TRUE" *) reg [3:0] rst_vga_sync;
always @(posedge clk_vga or negedge rst_req_n)
    if (!rst_req_n) rst_vga_sync <= 4'd0;
    else            rst_vga_sync <= { rst_vga_sync[2:0], 1'b1 };
wire rst_vga_n = rst_vga_sync[3];

(* ASYNC_REG = "TRUE" *) reg [3:0] rst_svga_sync;
always @(posedge clk_svga or negedge rst_req_n)
    if (!rst_req_n) rst_svga_sync <= 4'd0;
    else            rst_svga_sync <= { rst_svga_sync[2:0], 1'b1 };
wire rst_svga_n = rst_svga_sync[3];

// ---------------------------------------------------------------- SoC
wire       done;
wire [7:0] exit_code;
wire       activity;
wire       hs, vs, blank_n;
wire [7:0] r, g, b;

// SW0 up: DDR3 write combining off (for comparing; clk_sys)
reg       sw0_s0, sw0_s1;
// SW2 up: every CPU I/O access is logged on the UART (debugging)
reg       sw2_s0, sw2_s1;
// BTN1: debug snapshot (CPU registers + stack on the UART)
reg       btn1_s0, btn1_s1;
wire      disk_rd, disk_wr, text_mode;          // status LEDs (pc_soc)
always @(posedge clk_sys) begin
    btn1_s0 <= btn[1];
    btn1_s1 <= btn1_s0;
    sw0_s0 <= sw[0];
    sw0_s1 <= sw0_s0;
    sw2_s0 <= sw[2];
    sw2_s1 <= sw2_s0;
end

// ---------------------------------------------------------------- BIOS flash
wire spi_sck;
assign qspi_dq2 = 1'b1;
assign qspi_dq3 = 1'b1;
STARTUPE2 #(.PROG_USR("FALSE"), .SIM_CCLK_FREQ(0.0)) startup (
    .CFGCLK(), .CFGMCLK(), .EOS(), .PREQ(),
    .CLK(1'b0), .GSR(1'b0), .GTS(1'b0), .KEYCLEARB(1'b1), .PACK(1'b0),
    .USRCCLKO(spi_sck), .USRCCLKTS(1'b0),       // drive CCLK = the flash clock
    .USRDONEO(1'b1), .USRDONETS(1'b1)
);

pc_soc #(
    .ROM_INIT     ("rom.hex"),                  // copied next to the run by build_pc.tcl (unused with BOOT_FLASH)
    .BOOT_FLASH   (1),
    .CFG_INIT     ("cfg.hex"),
    .CLKS_PER_BIT (SYS_HZ / 115200),
    .CLK_HZ       (SYS_HZ),
    .HB_CYCLES    (SYS_HZ)
) soc (
    .clk         (clk_sys),
    .rst_n       (rst_n),
    .clk_cpu     (clk_cpu),
    .clk_fpu     (clk_fpu),
    .clk_vga     (clk_vga),
    .rst_vga_n   (rst_vga_n),
`ifdef DDR3_OWN_UART
    .uart_tx     (soc_uart_tx),
`else
    .uart_tx     (uart_tx),
`endif
    .uart_rx     (uart_rx),
    .done        (done),
    .exit_code   (exit_code),
    .cpu_activity(activity),
    .sys_reset_req(sys_reset_req),
    .rst_cause(rst_cause),
    .wc_disable  (sw0_s1),
    .io_trace    (sw2_s1),
    .snap_trigger(btn1_s1),
    .spi_cs_n    (qspi_cs_n),
    .spi_sck     (spi_sck),
    .spi_mosi    (qspi_dq0),
    .spi_miso    (qspi_dq1),
    .vga_hs      (hs),
    .vga_vs      (vs),
    .vga_blank_n (blank_n),
    .vga_r       (r),
    .vga_g       (g),
    .vga_b       (b),
    .vga_clock_select(vga_clock_select),
    .clk_svga         (clk_svga),
    .rst_svga_n       (rst_svga_n),
    .svga_clock_select(svga_clock_select),
    .usb_clk          (clk_usb),
    .usb_rst_n        (usb_rst_n),
    .usb_dp           (usb_dp),
    .usb_dm           (usb_dm),
    .usb_dev_type     (usb_dev_type),
    .usb2_dp          (usb2_dp),
    .usb2_dm          (usb2_dm),
    .usb2_dev_type    (usb2_dev_type),
    .eth_tx_clk       (eth_tx_clk),
    .eth_tx_en        (eth_tx_en),
    .eth_txd          (eth_txd),
    .eth_rx_clk       (eth_rx_clk),
    .eth_rx_dv        (eth_rx_dv),
    .eth_rx_er        (eth_rxerr),
    .eth_rxd          (eth_rxd),
`ifdef AUDIO_I2S
    .audio_l          (),
    .audio_r          (),
`else
    .audio_l          (audio_l),
    .audio_r          (audio_r),
`endif
    .audio_pcm_l      (audio_pcm_l),
    .audio_pcm_r      (audio_pcm_r),
    .sb_test_tone     (sw3_s1),                 // SW3: 1 kHz test tone on the audio pins
    .sb_led_active    (sb_led_a),
    .disk_rd          (disk_rd),
    .disk_wr          (disk_wr),
    .text_mode        (text_mode),
    .sb_led_signal    (sb_led_s),
    .sd_clk           (sd_clk),
    .sd_cmd           (sd_cmd),
    .sd_dat           (sd_dat),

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
    .app_rd_data_valid(app_rd_data_valid)
);

// VGA pins (see arty_vga.xdc: vga_r = JB1-4, vga_g = JB7-10, vga_b = JC1-4).
//
// SW1 on: pin-test pattern, 16 vertical bands of 40 px, driving the physical pins directly:
//   bands 0-3  JB1..JB4   (one pin each)      bands 12 JB1-4 together
//   bands 4-7  JB7..JB10  (one pin each)      band  13 JB7-10 together
//   bands 8-11 JC1..JC4   (one pin each)      band  14 JC1-4 together
//                                             band  15 all twelve pins (white)
wire [3:0] r4 = blank_n ? r[7:4] : 4'd0;
wire [3:0] g4 = blank_n ? g[7:4] : 4'd0;
wire [3:0] b4 = blank_n ? b[7:4] : 4'd0;

// x position within the active line, in 40-pixel bands
reg [5:0] band_px;
reg [3:0] band;
reg       sw1_s0, sw1_s1;
always @(posedge clk_vga) begin
    sw1_s0 <= sw[1];
    sw1_s1 <= sw1_s0;
    if (!blank_n) begin
        band_px <= 6'd0;
        band    <= 4'd0;
    end else if (band_px == 6'd39) begin
        band_px <= 6'd0;
        band    <= band + 4'd1;
    end else begin
        band_px <= band_px + 6'd1;
    end
end

reg [11:0] test_pins;                           // { JC1-4, JB7-10, JB1-4 }, bit 0 = JB1
always @* begin
    case (band)
        4'd12:   test_pins = 12'h00F;
        4'd13:   test_pins = 12'h0F0;
        4'd14:   test_pins = 12'hF00;
        4'd15:   test_pins = 12'hFFF;
        default: test_pins = 12'd1 << band;
    endcase
    if (!blank_n) test_pins = 12'd0;
end

// The SoC's video outputs are registered in their own pixel-clock domain (standard VGA
// on clk_vga, SVGA modes on clk_svga), so the pins take them directly.
reg  [11:0] test_q;
always @(posedge clk_vga) test_q <= test_pins;
assign vga_r  = sw1_s1 ? test_q[3:0]  : r4;
assign vga_g  = sw1_s1 ? test_q[7:4]  : g4;
assign vga_b  = sw1_s1 ? test_q[11:8] : b4;
assign vga_hs = hs;
assign vga_vs = vs;

// ---------------------------------------------------------------- LEDs
reg [25:0] hb;
always @(posedge clk_sys) hb <= (hb == SYS_HZ/2 - 1) ? 26'd0 : hb + 26'd1;
reg hb_led;
always @(posedge clk_sys) if (hb == 26'd0) hb_led <= ~hb_led;

reg [22:0] act_stretch;
reg        act_d;
always @(posedge clk_sys) begin
    act_d <= activity;
    if (act_d != activity) act_stretch <= {23{1'b1}};
    else if (act_stretch != 0) act_stretch <= act_stretch - 1'b1;
end

reg [1:0] usb_type_s0, usb_type_s1, usb2_type_s0, usb2_type_s1;
always @(posedge clk_sys) begin
    usb_type_s0  <= usb_dev_type;  usb_type_s1  <= usb_type_s0;
    usb2_type_s0 <= usb2_dev_type; usb2_type_s1 <= usb2_type_s0;
end
assign led[0] = done ? (exit_code == 8'd0) : (usb_type_s1 != 2'd0);     // a device recognised on port 1
assign led[1] = done ? (exit_code != 8'd0) : (usb2_type_s1 != 2'd0);    // a device recognised on port 2
assign led[2] = (act_stretch != 0);
(* ASYNC_REG = "TRUE" *) reg [1:0] calib_s;
always @(posedge clk_sys) calib_s <= { calib_s[0], calib_done };
assign led[3] = calib_s[1] ? hb_led : 1'b1;

// RGB LD0 for the Sound Blaster (dimmed: 1/16 duty)
reg  [3:0] rgb_pwm = 4'd0;
always @(posedge clk_sys) rgb_pwm <= rgb_pwm + 4'd1;
assign led0_g = sb_led_a && rgb_pwm == 4'd0;
assign led0_b = sb_led_s && rgb_pwm == 4'd0;

// RGB LD1-LD3: text mode, disk read, disk write (disk accesses stretched to ~40 ms)
reg  [19:0] dl_div = 20'd0;
reg         dl_tk = 1'b0;
reg  [1:0]  rd_led = 2'd0, wr_led = 2'd0;
always @(posedge clk_sys) begin
    { dl_tk, dl_div } <= dl_div + 21'd1;
    if (disk_rd) rd_led <= 2'd3; else if (dl_tk && rd_led != 2'd0) rd_led <= rd_led - 2'd1;
    if (disk_wr) wr_led <= 2'd3; else if (dl_tk && wr_led != 2'd0) wr_led <= wr_led - 2'd1;
end
assign led1_b = text_mode && rgb_pwm == 4'd0;
assign led2_g = rd_led != 2'd0 && rgb_pwm == 4'd0;
assign led3_r = wr_led != 2'd0 && rgb_pwm == 4'd0;

endmodule
