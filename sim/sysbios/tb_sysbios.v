// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// tb_sysbios: sim/vgabios/tb_vgabios.v for the system BIOS harness (sim/sysbios). That one is
// sim/pc_soc/tb_pc_soc.v + a frame capture on a byte write to port 0x8889 (the console dword, byte 1)
// captures the next complete frame into build/cap_<value & 7F, hex>.ppm, and the console
// bytes also go to build/console.txt (no testbench messages mixed in). Kept in step with
// tb_pc_soc.v by hand; everything else is unchanged.
// pc_soc end-to-end test.
//  - Main memory is mig_app_model (MIG app interface with random stalls) on its own
//    81.25 MHz ui_clk; the system reset is held until it reports calibration done.
//  - Decodes the UART serial line (console output exactly as the board drives it).
//  - Pass requires exit code 0 and the last console line "PASS".
//  - With CAPTURE=1, after the test finishes it records one complete video frame
//    from the VGA output pins and writes it as a PPM image (FRAME_FILE).
//
// The pixel clock is deliberately not a ratio of the system clock, so the
// clock-domain crossings in vga_bridge see arbitrary phase relationships.
`timescale 1ns/1ps
module tb_sysbios;

parameter ROM_HEX      = "build/rom.hex";       // 96 KB ROM image (32-bit words), see boot_loader
parameter CFG_HEX      = "build/cfg.hex";       // boot_config table (tools/mkbootcfg.py)
parameter MIG_LINE_BITS = 24;                   // 256 MB model (PC RAM + framebuffer); Icarus runs use less
parameter BOOT_FLASH = 0;                       // 1: boot loader reads the ROM from the SPI flash model
reg wc_disable = 1'b0;                          // +nowc: DDR3 write combining off
initial if ($test$plusargs("nowc")) wc_disable = 1'b1;
parameter CLKS_PER_BIT = 8;                     // fast UART for simulation
parameter MAX_CYCLES   = 20_000_000;            // override at run time: +max_cycles=N
// +capture_at=N (with CAPTURE=1): capture a frame once N cycles have run, even if the
// program never signals done (e.g. the real BIOS), then finish.
parameter CAPTURE      = 0;
parameter FRAME_FILE   = "build/frame.ppm";
parameter OUT_DIR      = "build";                // console.txt, captures, traces (the Makefile passes $(B))

reg clk = 1'b0;
// +linger=N: keep running N cycles after the program exits (UART output still in flight)
integer linger_left = 0;
initial if (!$value$plusargs("linger=%d", linger_left)) linger_left = 0;
// +snap_at=N: press the debug-snapshot button (BTN1) at cycle N
reg snap_trig = 1'b0;
initial begin : snap_at
    integer n;
    if ($value$plusargs("snap_at=%d", n)) begin repeat (n) @(posedge clk); snap_trig = 1'b1; end
end
always #10 clk = ~clk;                          // 50 MHz
// Pixel clock: ~25.175 MHz, or 28.571 MHz (as on the board) when the VGA selects its
// 28.322 MHz clock. Unrelated in phase to clk.
reg clk_vga = 1'b0;
wire [1:0] vga_clock_select;
always begin
    if (vga_clock_select[0] === 1'b1) #17.5   clk_vga = ~clk_vga;
    else                              #19.861 clk_vga = ~clk_vga;
end

// SVGA pixel clock (the board's BUFGMUX pair): 25.175, 40 or 66.667 MHz.
reg clk_svga = 1'b0;
wire [1:0] svga_clock_select;
always begin
    if (svga_clock_select === 2'd1)      #12.5   clk_svga = ~clk_svga;
    else if (svga_clock_select === 2'd2) #7.5    clk_svga = ~clk_svga;
    else                                 #19.861 clk_svga = ~clk_svga;
end

`ifdef DDR1CLK
wire ui_clk = clk;                              // one clock for the CPU and the DDR3 controller (as the board)
`else
reg ui_clk = 1'b0;
always #6.154 ui_clk = ~ui_clk;                 // 81.25 MHz (MIG ui_clk, 650 MT/s / 8)
`endif
reg ui_rst = 1'b1;
initial begin
    repeat (10) @(posedge ui_clk);
    ui_rst <= 1'b0;
end

wire calib;
reg  rst_n = 1'b0, rst_vga_n = 1'b0;
integer brst = 0;                                // +board_reset: a sys_reset_req resets the SoC, as on the board
always @(posedge clk) begin                      // (two-flop sync omitted: tb only)
    if (brst != 0) brst <= brst - 1;
    if (sys_reset_req && rst_n && $test$plusargs("board_reset")) brst <= 200;
    rst_n <= calib && brst == 0;
end
always @(posedge clk_vga) rst_vga_n <= rst_n;
reg rst_svga_n = 1'b0;
always @(posedge clk_svga) rst_svga_n <= rst_n;

wire [27:0]  app_addr;
wire [2:0]   app_cmd;
wire         app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_valid;
wire [127:0] app_wdf_data, app_rd_data;
wire [15:0]  app_wdf_mask;

mig_app_model #(.LINE_BITS(MIG_LINE_BITS)) mig (
    .ui_clk             (ui_clk),
    .ui_rst             (ui_rst),
    .init_calib_complete(calib),
    .app_addr           (app_addr),
    .app_cmd            (app_cmd),
    .app_en             (app_en),
    .app_rdy            (app_rdy),
    .app_wdf_data       (app_wdf_data),
    .app_wdf_mask       (app_wdf_mask),
    .app_wdf_wren       (app_wdf_wren),
    .app_wdf_end        (app_wdf_end),
    .app_wdf_rdy        (app_wdf_rdy),
    .app_rd_data        (app_rd_data),
    .app_rd_data_end    (),
    .app_rd_data_valid  (app_rd_data_valid)
);

// USB: 12 MHz host clock, no device attached (host pull-downs only)
reg  usb_clk = 1'b0;
always #41.667 usb_clk = ~usb_clk;
reg eth_clk = 1'b0;
always #20 eth_clk = ~eth_clk;                  // 25 MHz MII clock (100 Mb/s)
wire       eth_tx_en;
wire [3:0] eth_txd;
tri0 usb_dp, usb_dm, usb2_dp, usb2_dm;

// SD card (pull-ups on CMD / DAT like the card module's 10k resistors)
wire       sd_clk;
tri1       sd_cmd;
tri1 [3:0] sd_dat;
`ifndef SD_BYTES
`define SD_BYTES 33554432
`endif
// (DEFINES="... SD_BYTES=536870912": the OSR 2.5 image's IO.SYS is at ~254 MB)
sd_card_model #(.MEM_BYTES(`SD_BYTES)) sd_card (.sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat));

wire       tx, done;
wire       sys_reset_req;                    // the board would reset everything now
wire [7:0] exit_code;
wire       hs, vs, blank_n;
wire [7:0] r, g, b;

// SPI flash with the same ROM image at 12 MB (used when BOOT_FLASH = 1: -GBOOT_FLASH=1)
wire spi_cs_n, spi_sck, spi_mosi, spi_miso;
spi_flash_model #(.INIT(ROM_HEX)) flash (.cs_n(spi_cs_n), .sck(spi_sck), .mosi(spi_mosi), .miso(spi_miso));

pc_soc #(
    .ROM_INIT     (ROM_HEX),
    .CFG_INIT     (CFG_HEX),
    .CLKS_PER_BIT (CLKS_PER_BIT),
    .BOOT_FLASH   (BOOT_FLASH)
) dut (
    .clk         (clk),
    .clk_cpu     (clk),                         // (core 3: one clock, as SYS75 and up on the board)
    .clk_fpu     (clk),
    .rst_n       (rst_n),
    .clk_vga     (clk_vga),
    .rst_vga_n   (rst_vga_n),
    .uart_tx     (tx),
    .uart_rx     (key_tx),
    .done        (done),
    .exit_code   (exit_code),
    .cpu_activity(),
    .sys_reset_req(sys_reset_req),
    .wc_disable  (wc_disable),
    .io_trace    (1'b0),
    .snap_trigger(snap_trig),
    .spi_cs_n    (spi_cs_n),
    .spi_sck     (spi_sck),
    .spi_mosi    (spi_mosi),
    .spi_miso    (spi_miso),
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

    .usb_clk          (usb_clk),
    .usb_rst_n        (rst_n),
    .usb_dp           (usb_dp),
    .usb_dm           (usb_dm),
    .usb_dev_type     (),
    .usb2_dp          (usb2_dp),
    .usb2_dm          (usb2_dm),
    .usb2_dev_type    (),
    .eth_tx_clk       (eth_clk),                // MII looped back (transmit -> receive)
    .eth_tx_en        (eth_tx_en),
    .eth_txd          (eth_txd),
    .eth_rx_clk       (eth_clk),
    .eth_rx_dv        (eth_tx_en),
    .eth_rx_er        (1'b0),
    .eth_rxd          (eth_txd),
    .audio_l          (),
    .audio_r          (),
    .sb_test_tone     (1'b0),
    .sb_led_active    (),
    .sb_led_signal    (),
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

// ---------------------------------------------------------------- UART decoder
integer con_fd = 0;
initial con_fd = $fopen({OUT_DIR, "/console.txt"}, "w");
reg [39:0] tail = 40'd0;
integer    nchars = 0;
reg [7:0]  ch;
integer    bi;

initial begin
    forever begin
        @(negedge tx);
        repeat (CLKS_PER_BIT / 2) @(posedge clk);
        if (tx !== 1'b0) begin
            $display("[tb] UART glitch (start bit not low)");
        end else begin
            for (bi = 0; bi < 8; bi = bi + 1) begin
                repeat (CLKS_PER_BIT) @(posedge clk);
                ch[bi] = tx;
            end
            repeat (CLKS_PER_BIT) @(posedge clk);
            if (tx !== 1'b1) $display("[tb] UART framing error");
            $write("%c", ch);
            if (con_fd != 0) begin $fwrite(con_fd, "%c", ch); $fflush(con_fd); end
            $fflush;
            tail   = { tail[31:0], ch };
            nchars = nchars + 1;
        end
    end
end

// +asvgatrace: log I/O accesses to the ASVGA ports
reg asvgatrace = 0;
initial asvgatrace = $test$plusargs("asvgatrace");
always @(posedge clk) if (asvgatrace && (dut.io_address == 16'h01CC || dut.io_address == 16'h01D0)) begin
    if (dut.io_write && !dut.io_waitrequest) $display("[io] cycle %0d: OUT %04x be %b data %08x", cycles, dut.io_address, dut.io_byteenable, dut.io_writedata);
    if (dut.io_read  && !dut.io_waitrequest) $display("[io] cycle %0d: IN  %04x be %b", cycles, dut.io_address, dut.io_byteenable);
end
always @(posedge clk) if (asvgatrace && dut.dio_readdatavalid) $display("[io]   -> %08x", dut.dio_readdata);

// ---------------------------------------------------------------- typed keys
// +keys=FILE (needs DEFINES=UART_KBD): lines "<cycles to wait> <byte, hex>": set 2 scan code bytes for the keyboard;
// 00 = wait for the next "Press DEL to enter Setup", FE = capture a frame (build/cap_<n>.ppm), FD = end the run.
reg key_tx = 1'b1;
reg [8*512:1] keys_name;
integer kf, kw, kb, kr, ki, setups = 0, setups_used = 0, kcap = 0;
reg tail_hit_d = 1'b0;
always @(posedge clk) begin
    tail_hit_d <= tail == "Setup";
    if (tail == "Setup" && !tail_hit_d) setups = setups + 1;
end
task show_state;
    begin
        $display("\n[tb] RTC %02x%02x-%02x-%02x %02x:%02x:%02x  40:17 = %02x  EBDA settings %032x", dut.periph.rtc_inst.ram[7'h32], dut.periph.rtc_inst.ram[7'h09],
            dut.periph.rtc_inst.ram[7'h08], dut.periph.rtc_inst.ram[7'h07], dut.periph.rtc_inst.ram[7'h04], dut.periph.rtc_inst.ram[7'h02],
            dut.periph.rtc_inst.ram[7'h00], mig.mem[28'h41] >> 56 & 8'hFF, mig.mem[28'h9FC9]);
    end
endtask
initial if ($value$plusargs("keys=%s", keys_name)) begin
    kf = $fopen(keys_name, "r");
    kr = 2;
    while (kr == 2) begin
        kr = $fscanf(kf, "%d %h", kw, kb);
        if (kr == 2) begin
            repeat (kw) @(posedge clk);
            if (kb == 0) begin
                while (setups == setups_used) @(posedge clk);
                setups_used = setups;
            end else if (kb == 8'hFE) begin trig_id = kcap; kcap = kcap + 1; armed = 1'b1; show_state; end
            else if (kb == 8'hFD) begin show_state; $finish; end
            else begin
                key_tx = 1'b0; repeat (CLKS_PER_BIT) @(posedge clk);
                for (ki = 0; ki < 8; ki = ki + 1) begin key_tx = kb[ki]; repeat (CLKS_PER_BIT) @(posedge clk); end
                key_tx = 1'b1; repeat (CLKS_PER_BIT * 2) @(posedge clk);
            end
        end
    end
end

// ---------------------------------------------------------------- frame capture
// A frame boundary is a blanking run much longer than a horizontal blank.
localparam MAXW = 1024, MAXH = 768;
reg [23:0] fb [0:MAXW*MAXH-1];
integer x = 0, y = -1, blank_run = 0, width = 0, height = 0;
integer frames_seen = 0;
reg     armed = 1'b0, capturing = 1'b0, captured = 1'b0;
reg     blank_d = 1'b0;
integer hs_toggles = 0, vs_toggles = 0;
reg     hs_d = 1'b0, vs_d = 1'b0;

// +capture_every=N: a frame every N cycles, into build/frame_<cycle>.ppm (the run goes on)
integer capture_every = 0;
integer trig_id = -1;                           // port 0x8889 trigger (tb_vgabios)
initial if (!$value$plusargs("capture_every=%d", capture_every)) capture_every = 0;
reg [8*48:1] frame_name;
integer cap_cycle = 0;
task write_ppm;
    integer fd, i, j;
    reg [23:0] p;
    begin
        if (trig_id >= 0) begin
            $sformat(frame_name, "%s/cap_%02X.ppm", OUT_DIR, trig_id);
            fd = $fopen(frame_name, "w");
        end else if (capture_every > 0) begin
            $sformat(frame_name, "%s/frame_%0d.ppm", OUT_DIR, cap_cycle);
            fd = $fopen(frame_name, "w");
        end else
            fd = $fopen(FRAME_FILE, "w");
        $fwrite(fd, "P3\n%0d %0d\n255\n", width, height);
        for (j = 0; j < height; j = j + 1)
            for (i = 0; i < width; i = i + 1) begin
                p = fb[j*MAXW + i];
                $fwrite(fd, "%0d %0d %0d\n", p[23:16], p[15:8], p[7:0]);
            end
        $fclose(fd);
        $display("[tb] wrote %s (%0dx%0d), pixel clock select %0d, svga %0d (select %0d)", FRAME_FILE, width, height, vga_clock_select, dut.sv_active, svga_clock_select);
    end
endtask

// The video comes from the standard VGA (clk_vga) or, in a ASVGA mode, the SVGA scanout
// (clk_svga): sample with the clock of whichever one is shown.
wire cap_clk = dut.sv_active ? clk_svga : clk_vga;

always @(posedge cap_clk) if (rst_vga_n) begin
    hs_d <= hs; vs_d <= vs;
    if (hs !== hs_d) hs_toggles = hs_toggles + 1;
    if (vs !== vs_d) vs_toggles = vs_toggles + 1;

    blank_d <= blank_n;
    if (!blank_n) blank_run = blank_run + 1;

    if (blank_n && !blank_d) begin                      // start of an active line
        if (blank_run > 3000) begin                     // ... and of a new frame
            frames_seen = frames_seen + 1;
            if (capturing) begin
                capturing = 1'b0;
                captured  = 1'b1;
                write_ppm;
                if (capture_every > 0 || trig_id >= 0) begin captured = 1'b0; armed <= 1'b0; end   // ready for the next one
                trig_id = -1;
            end else if (armed && !captured) begin
                capturing = 1'b1;
                width = 0; height = 0;
            end
            y = 0;
        end else begin
            y = y + 1;
        end
        x = 0;
        blank_run = 0;
    end

    if (blank_n) begin
        if (capturing && x < MAXW && y < MAXH) begin
            fb[y*MAXW + x] = { r, g, b };
            if (x + 1 > width)  width  = x + 1;
            if (y + 1 > height) height = y + 1;
        end
        x = x + 1;
    end
end

// tb_vgabios: capture trigger
always @(posedge clk) if (dut.io_write && !dut.io_waitrequest && dut.io_address == 16'h8888 && dut.io_byteenable == 4'b0010) begin
    trig_id = dut.io_writedata[14:8];
    armed <= 1'b1;
    $display("\n[tb] cycle %0d: capture %02x requested", cycles, trig_id);
end

// ---------------------------------------------------------------- retire trace (lockstep checker)
// +rtrace: after every finished instruction (core 2's rt_valid; each rep
// iteration counts), write the architectural state one cycle later - EIP (wr_eip: the
// next instruction's) CS EFLAGS EAX ECX
// EDX EBX ESP EBP ESI EDI DS ES SS FS GS - to build/rtrace.txt, one line per instruction,
// up to +rtrace_max (default 2000000). tools/lockstep/compare.py checks it against QEMU.
integer rt_fd = 0, rt_n = 0, rt_max = 2000000;
reg     rt_d = 1'b0;
reg [31:0] rt_eip = 32'd0;
// +rtpeek_n=N +rtpeek_a=ADDR (hex): print the memory dword at physical ADDR when record N is written
integer rt_peek_n = -1;
reg [31:0] rt_peek_a = 32'd0;
initial begin
    if (!$value$plusargs("rtpeek_n=%d", rt_peek_n)) rt_peek_n = -1;
    if (!$value$plusargs("rtpeek_a=%h", rt_peek_a)) rt_peek_a = 32'd0;
end
initial if ($test$plusargs("rtrace")) begin
    rt_fd = $fopen({OUT_DIR, "/rtrace.txt"}, "w");
    if (!$value$plusargs("rtrace_max=%d", rt_max)) rt_max = 2000000;
end
// +rtrace_kbc=N: the trace starts at the N-th write of ADh (keyboard off) to port 64h (1 = BIOS POST's)
integer rt_kbc = 0, kbc_ad_n = 0;
initial if (!$value$plusargs("rtrace_kbc=%d", rt_kbc)) rt_kbc = 0;
always @(posedge clk) if (dut.io_write && !dut.io_waitrequest && dut.io_address == 16'h0064 && dut.io_byteenable[0] &&
                          dut.io_writedata[7:0] == 8'hAD) begin
    kbc_ad_n = kbc_ad_n + 1;
    if (rt_kbc != 0) $display("[tb] port 64h <- ADh #%0d", kbc_ad_n);
end
wire rt_armed = rt_kbc == 0 || kbc_ad_n >= rt_kbc;
// +rtring=N: keep the last N retired instructions (repeats of the same EIP skipped) and write them to
// build/rtrace.txt at the end; the run ends by itself once one instruction retired 200000 times in a
// row (a `jmp $` / `jne $` stop, e.g. after "Windows protection error").
integer rr_n = 0, rr_len = 0, rr_head = 0, rr_same = 0, rr_i, rr_fd;
reg [31:0] rr_last = 32'hFFFFFFFF;
localparam RR_MAX = 1048576;
reg [31:0] rr_d [0:RR_MAX*16-1];
initial if (!$value$plusargs("rtring=%d", rr_n)) rr_n = 0;
always @(posedge clk) if (rr_n != 0 && dut.cpu.rt_valid) begin
    if (dut.cpu.eip == rr_last) begin
        rr_same = rr_same + 1;
        if (rr_same == 200000) begin $display("[tb] rtring: stopped at %h:%h", dut.cpu.sel[1], dut.cpu.eip); $finish; end
    end else begin
        rr_same = 0; rr_last = dut.cpu.eip;
        rr_d[rr_head*16+0] = dut.cpu.eip; rr_d[rr_head*16+1] = { 16'd0, dut.cpu.sel[1] }; rr_d[rr_head*16+2] = dut.cpu.rt_eflags;
        for (rr_i = 0; rr_i < 8; rr_i = rr_i + 1) rr_d[rr_head*16+3+rr_i] = dut.cpu.r[rr_i];
        rr_d[rr_head*16+11] = { 16'd0, dut.cpu.sel[3] }; rr_d[rr_head*16+12] = { 16'd0, dut.cpu.sel[0] };
        rr_d[rr_head*16+13] = { 16'd0, dut.cpu.sel[2] }; rr_d[rr_head*16+14] = { 16'd0, dut.cpu.sel[4] }; rr_d[rr_head*16+15] = { 16'd0, dut.cpu.sel[5] };
        rr_head = (rr_head + 1) % (rr_n < RR_MAX ? rr_n : RR_MAX);
        if (rr_len < (rr_n < RR_MAX ? rr_n : RR_MAX)) rr_len = rr_len + 1;
    end
end
final if (rr_n != 0) begin : rr_dump
    integer k, j, m;
    m = rr_n < RR_MAX ? rr_n : RR_MAX;
    rr_fd = $fopen({OUT_DIR, "/rtrace.txt"}, "w");
    for (k = 0; k < rr_len; k = k + 1) begin
        j = (rr_head - rr_len + k + m) % m;
        $fwrite(rr_fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h\n",
            rr_d[j*16+0], rr_d[j*16+1][15:0], rr_d[j*16+2], rr_d[j*16+3], rr_d[j*16+4], rr_d[j*16+5], rr_d[j*16+6], rr_d[j*16+7],
            rr_d[j*16+8], rr_d[j*16+9], rr_d[j*16+10], rr_d[j*16+11][15:0], rr_d[j*16+12][15:0], rr_d[j*16+13][15:0], rr_d[j*16+14][15:0], rr_d[j*16+15][15:0]);
    end
    $fclose(rr_fd);
end
always @(posedge clk) if (rt_fd != 0 && rt_armed && dut.cpu.rt_valid && rt_n < rt_max) begin
    $fwrite(rt_fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h\n",
        dut.cpu.eip, dut.cpu.sel[1], dut.cpu.rt_eflags,
        dut.cpu.r[0], dut.cpu.r[1], dut.cpu.r[2], dut.cpu.r[3], dut.cpu.r[4], dut.cpu.r[5], dut.cpu.r[6], dut.cpu.r[7],
        dut.cpu.sel[3], dut.cpu.sel[0], dut.cpu.sel[2], dut.cpu.sel[4], dut.cpu.sel[5]);
    if (rt_n == rt_peek_n)
        $display("[rtpeek] record %0d: [%h] = %h", rt_n, rt_peek_a, mig.mem[rt_peek_a >> 4] >> (32 * rt_peek_a[3:2]));
    rt_n = rt_n + 1;
end

// ---------------------------------------------------------------- memory statistics
integer st_rd_rom = 0, st_rd_lone = 0;
integer st_wr_tx = 0, st_rd_tx = 0, st_wr_beats = 0, st_rd_beats = 0, st_wait = 0, st_rwait = 0, st_busy = 0;
always @(posedge clk) if (dut.cpu_rst_n) begin
    if (dut.ddr.state == 3'd0 && dut.m_write) st_wr_tx = st_wr_tx + 1;
    if (dut.ddr.state == 3'd0 && dut.m_read) begin
        st_rd_tx = st_rd_tx + 1;
        if (dut.m_address[26:16] == 11'h00F) st_rd_rom = st_rd_rom + 1;
        if (dut.m_burstcount <= 3'd1) st_rd_lone = st_rd_lone + 1;
    end
    if (dut.m_write && !dut.mem_waitrequest_i) st_wr_beats = st_wr_beats + 1;
    if (dut.sd_readdatavalid) st_rd_beats = st_rd_beats + 1;
    if ((dut.m_read || dut.m_write) && dut.mem_waitrequest_i) st_wait = st_wait + 1;
    if (dut.ddr.state == 3'd6) st_rwait = st_rwait + 1;
    if (dut.ddr.state != 3'd0) st_busy = st_busy + 1;
end

// ---------------------------------------------------------------- finish
integer cycles = 0;
integer max_cycles = MAX_CYCLES;
integer capture_at = 0;
initial begin
    if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = MAX_CYCLES;
    if (!$value$plusargs("capture_at=%d", capture_at)) capture_at = 0;
end
integer idle   = 0;
reg     result_pass = 1'b0;
reg     reported = 1'b0;
always @(posedge clk) begin
    if (rst_n) cycles <= cycles + 1;
    idle <= (tx === 1'b1) ? idle + 1 : 0;

    if (done && idle > CLKS_PER_BIT * 20 && !reported) begin
        reported    <= 1'b1;
        result_pass <= (exit_code == 8'd0 && (tail == { "PASS", 8'h0A } || tail == { "ASS", 8'h0D, 8'h0A }));
        $display("\n[tb] done: exit code %0d, %0d chars, %0d cycles", exit_code, nchars, cycles);
        $display("[tb] memory: %0d write tx (%0d beats), %0d read tx (%0d beats); master stalled %0d cycles, bridge busy %0d, waiting for DDR read data %0d",
                 st_wr_tx, st_wr_beats, st_rd_tx, st_rd_beats, st_wait, st_busy, st_rwait);
        $display("[tb] memory: %0d reads from 0xF0000-0xFFFFF, %0d single-dword reads", st_rd_rom, st_rd_lone);
        if (CAPTURE) begin
            $display("[tb] capturing a frame (hsync toggles so far %0d, vsync %0d)", hs_toggles, vs_toggles);
            armed <= 1'b1;
        end
    end
    if (CAPTURE && capture_every > 0 && cycles > 0 && cycles % capture_every == 0) begin
        $display("\n[tb] cycle %0d: capturing frame_%0d", cycles, cycles);
        cap_cycle = cycles; armed <= 1'b1;
    end
    // capture_at: grab a frame at a fixed time (for programs that never exit)
    if (CAPTURE && capture_at > 0 && cycles == capture_at && !reported) begin
        $display("\n[tb] cycle %0d: capturing a frame (last POST code %02x)", cycles, last_post);
        armed <= 1'b1;
    end
    if (CAPTURE && capture_at > 0 && captured && !reported) begin
        $display("[tb] frame captured; stopping");
        $finish;
    end
    if (reported && (!CAPTURE || captured) && linger_left > 0) linger_left <= linger_left - 1;
    else if (reported && (!CAPTURE || captured)) begin
        if (result_pass) $display("[tb] RESULT: PASS");
        else             $display("[tb] RESULT: FAIL");
        $finish;
    end
    if (cycles >= max_cycles) begin
        $display("\n[tb] TIMEOUT after %0d cycles, %0d chars, frames seen %0d, hs %0d vs %0d",
                 cycles, nchars, frames_seen, hs_toggles, vs_toggles);
        $display("[tb] RESULT: FAIL");
        $finish;
    end
end

// ---------------------------------------------------------------- BIOS diagnostics
`define TB_CS_CACHE dut.cpu.sd[1]

// POST codes: writes to port 0x80.
reg [7:0] last_post = 8'h00;
always @(posedge clk)
    if (dut.periph.p_write && dut.periph.p_address == 16'h0080) begin
        last_post <= dut.periph.p_writedata;
        $display("[post] %02x at cycle %0d (decode eip %h)", dut.periph.p_writedata, cycles, dut.cpu.eip);
    end

// +trace=N: every N cycles print where the CPU is (CS base + EIP of the instruction being
// decoded) - the board's UART locator only sees uncached reads once the caches are on.
integer trace_n = 0;
reg     cpu_rst_d = 1'b0;
initial if (!$value$plusargs("trace=%d", trace_n)) trace_n = 0;
wire [31:0] cs_base = { `TB_CS_CACHE[63:56], `TB_CS_CACHE[39:16] };
always @(posedge clk) begin
    cpu_rst_d <= dut.cpu_rst_n;
    if (cpu_rst_d && !dut.cpu_rst_n) $display("[tb] CPU reset at cycle %0d", cycles);
    if (trace_n > 0 && cycles % trace_n == 0 && cycles > 0)
        $display("[trace] cycle %0d: cs base %h eip %h (linear %h) post %02x", cycles, cs_base, dut.cpu.eip,
                 cs_base + dut.cpu.eip, last_post);
end

// The SoC asks the board for a full reset (8042 / port 0x92 reset, or a triple fault).
// +expect_reset: that is the test's PASS; otherwise it is reported and the run goes on.
always @(posedge clk) if (sys_reset_req) begin
    $display("[tb] cycle %0d: system reset requested (8042 / port 0x92: %b, triple fault: %b)",
             cycles, dut.cpu_reset_req, dut.cpu_shutdown);
    if ($test$plusargs("expect_reset")) begin
        $display("[tb] RESULT: PASS");
        $finish;
    end
end

// Hex dump of 64 bytes of DDR3 (the MIG model; line = byte address / 16).
task dump_mem(input [31:0] a);
    integer q, w;
    reg [127:0] line;
    begin
        for (q = 0; q < 4; q = q + 1) begin
            line = mig.mem[(a >> 4) + q];
            $write("[mem] %h:", a + 16*q);
            for (w = 0; w < 16; w = w + 1) $write(" %02x", line[8*w +: 8]);
            $write("\n");
        end
    end
endtask

// +watch=ADDR (hex): log every CPU memory write to the 64 bytes at ADDR (dword granularity)
reg [31:0] watch_a = 32'hFFFFFFFF;
initial if (!$value$plusargs("watch=%h", watch_a)) watch_a = 32'hFFFFFFFF;
// Burst-aware: beat k of a burst writes avm_address + 4*k.
reg [31:0] wbeat_addr = 32'd0;
reg [2:0]  wbeats_left = 3'd0;
wire [31:0] wcur_addr = (wbeats_left != 3'd0) ? wbeat_addr : dut.avm_address;
always @(posedge clk) begin
    if (dut.avm_write && !dut.avm_waitrequest) begin
        if ((wcur_addr & ~32'h3F) == (watch_a & ~32'h3F))
            $display("[watch] cycle %0d: write %h be %b data %h (burst %0d, eip %h cs base %h)", cycles, wcur_addr,
                     dut.avm_byteenable, dut.avm_writedata, (wbeats_left != 0) ? wbeats_left : dut.avm_burstcount,
                     dut.cpu.eip, cs_base);
        if (wbeats_left != 3'd0) begin
            wbeats_left <= wbeats_left - 3'd1;
            wbeat_addr  <= wbeat_addr + 32'd4;
        end else if (dut.avm_burstcount > 3'd1) begin
            wbeats_left <= dut.avm_burstcount - 3'd1;
            wbeat_addr  <= dut.avm_address + 32'd4;
        end
    end
end

// +itrace=<first linear address>: from the first time the CPU executes there, write every
// new instruction address (CS base + EIP) to build/itrace.txt, up to 3000000 entries.
reg [31:0] itrace_start = 32'hFFFFFFFF;
reg        itrace_on = 1'b0;
integer    itrace_fd = 0, itrace_n = 0;
reg [31:0] itrace_last = 32'd0;
initial if ($value$plusargs("itrace=%h", itrace_start)) itrace_fd = $fopen({OUT_DIR, "/itrace.txt"}, "w");
always @(posedge clk) if (itrace_fd != 0 && dut.cpu_rst_n) begin
    if (!itrace_on && cur_lin == itrace_start) itrace_on <= 1'b1;
    if ((itrace_on || cur_lin == itrace_start) && cur_lin != itrace_last && itrace_n < 3000000) begin
        $fwrite(itrace_fd, "%h\n", cur_lin);
        itrace_last <= cur_lin;
        itrace_n = itrace_n + 1;
        if (itrace_n == 3000000) $fclose(itrace_fd);
    end
end
final if (itrace_fd != 0 && itrace_n < 3000000) $fclose(itrace_fd);   // (flush a shorter trace)

wire [31:0] cur_lin = cs_base + dut.cpu.eip;

// PS/2 traffic between the 8042 and the virtual devices
always @(posedge clk) begin
    if (dut.keyboard.rx_strobe) $display("[kbd] host -> kbd %02x at cycle %0d", dut.keyboard.rx_byte, cycles);
    if (dut.keyboard.f_pop)     $display("[kbd] kbd -> host %02x", dut.keyboard.f_head);
    if (dut.mouse.rx_strobe)    $display("[ms]  host -> mouse %02x at cycle %0d", dut.mouse.rx_byte, cycles);
    if (dut.mouse.f_pop)        $display("[ms]  mouse -> host %02x", dut.mouse.f_head);
end

// Line / frame rates (reported with each captured frame)
realtime hs_last = 0, hs_period = 0, vs_last = 0, vs_period = 0;
reg hs_m = 1'b0, vs_m = 1'b0;
always @(posedge cap_clk) begin
    hs_m <= hs; vs_m <= vs;
    if (hs && !hs_m) begin hs_period = $realtime - hs_last; hs_last = $realtime; end
    if (vs && !vs_m) begin vs_period = $realtime - vs_last; vs_last = $realtime; end
end
always @(posedge captured)
    if (hs_period > 0 && vs_period > 0)
        $display("[tb] video timing: hsync %.2f kHz, vsync %.2f Hz", 1.0e6 / hs_period, 1.0e9 / vs_period);

endmodule
