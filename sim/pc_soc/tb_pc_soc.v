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
module tb_pc_soc;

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
`ifdef MEMLAT_CLK100
always #5 clk = ~clk;                           // (memlat) the board's 100 MHz (SYS100)
`elsif MEMLAT_CLK
always #6.25 clk = ~clk;                        // (memlat) the board's 80 MHz (SYS80): DDR3 / pixel clocks in their real ratio
`else
always #10 clk = ~clk;                          // 50 MHz
`endif
// The CPU's clock (pc_soc clk_cpu). Core 3 runs in its own domain (c3_cross): its clock here keeps the board's ratio
// to the system clock, 75 / 58.824 MHz (period 15.686 ns against clk's 20 ns), with a phase that drifts against clk.
// TB_CPU_SAME: the system clock for all three (the crossings still in place). Core 2 ignores clk_cpu / clk_fpu.
// SYS75: one clock for the CPU, the memory system and the devices (clk_cpu = clk); the FPU keeps its ratio to it
// (66.667 / 75 MHz: period 22.5 ns).
`ifdef CORE3
`ifndef TB_CPU_SAME
`include "c3_sysclk.vh"                        // SYS1CLK: SYS75 / SYS80 / SYS85 / SYS90 / SYS95 / SYS100
`ifndef SYS1CLK
`define TB_CPU_OWN
`endif
`endif
`endif
`ifdef SYS1CLK
wire clk_cpu = clk;
`ifdef CORE3
reg clk_fpu = 1'b0;
`ifdef MEMLAT_CLK
initial begin #5.3; forever #7.5 clk_fpu = ~clk_fpu; end       // (memlat) 66.667 MHz
`else
initial begin #5.3; forever #11.25 clk_fpu = ~clk_fpu; end
`endif
`else
wire clk_fpu = clk;                             // (core 2 does not use it: no extra events)
`endif
`elsif TB_CPU_OWN
reg clk_cpu = 1'b0;
initial begin #3.1; forever #7.843 clk_cpu = ~clk_cpu; end
// the x87 FPU's clock (pc_soc clk_fpu; c3_fpu): the board's 66.667 MHz in the same ratio (period 17.647 ns)
reg clk_fpu = 1'b0;
initial begin #5.3; forever #8.824 clk_fpu = ~clk_fpu; end
`else
wire clk_cpu = clk;
wire clk_fpu = clk;
`endif
// Pixel clock: ~25.175 MHz, or 28.571 MHz (as on the board) when the VGA selects its
// 28.322 MHz clock. Unrelated in phase to clk.
// TB_SLOWDEV (the differential runs, sim speed): the pixel, USB and Ethernet clocks 8x slower - fewer evaluations;
// only the devices' own timing changes (the record has whatever they did)
`ifdef TB_SLOWDEV
localparam real TB_DS = 8.0;
`else
localparam real TB_DS = 1.0;
`endif
reg clk_vga = 1'b0;
wire [1:0] vga_clock_select;
always begin
    if (vga_clock_select[0] === 1'b1) #(17.5 * TB_DS)   clk_vga = ~clk_vga;
    else                              #(19.861 * TB_DS) clk_vga = ~clk_vga;
end

// SVGA pixel clock (the board's BUFGMUX pair): 25.175, 40 or 66.667 MHz.
reg clk_svga = 1'b0;
wire [1:0] svga_clock_select;
always begin
    if (svga_clock_select === 2'd1)      #(12.5 * TB_DS)   clk_svga = ~clk_svga;
    else if (svga_clock_select === 2'd2) #(7.5 * TB_DS)    clk_svga = ~clk_svga;
    else                                 #(19.861 * TB_DS) clk_svga = ~clk_svga;
end

`ifdef LITE_SIM
// (memlat) LiteDRAM's controller (sim/memlat/litedram_sim_model.v): ui_clk is its 100 MHz user clock
`ifdef DDR1CLK
wire clk100 = clk;                              // one clock for the CPU and the DDR3 controller (as the board)
`else
reg clk100 = 1'b0;
always #5 clk100 = ~clk100;
`endif
wire ui_clk, ui_rst;
`else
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
`endif

wire calib;
reg  rst_n = 1'b0, rst_vga_n = 1'b0;
reg  warm_hold = 1'b0;                          // (+warm_at: below)
always @(posedge clk) rst_n <= calib && !warm_hold;    // (two-flop sync omitted: tb only)
always @(posedge clk_vga) rst_vga_n <= rst_n;
reg rst_svga_n = 1'b0;
always @(posedge clk_svga) rst_svga_n <= rst_n;

wire [27:0]  app_addr;
wire [2:0]   app_cmd;
wire         app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_valid;
wire [127:0] app_wdf_data, app_rd_data;
wire [15:0]  app_wdf_mask;

`ifdef LITE_SIM
litedram_sim_model #(.LINE_BITS(MIG_LINE_BITS)) mig (
    .clk100             (clk100),
    .ui_clk             (ui_clk),
    .ui_rst             (ui_rst),
`else
mig_app_model #(.LINE_BITS(MIG_LINE_BITS)) mig (
    .ui_clk             (ui_clk),
    .ui_rst             (ui_rst),
`endif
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
always #(41.667 * TB_DS) usb_clk = ~usb_clk;
reg eth_clk = 1'b0;
always #(20 * TB_DS) eth_clk = ~eth_clk;         // 25 MHz MII clock (100 Mb/s)
wire       eth_tx_en;
wire [3:0] eth_txd;
tri0 usb_dp, usb_dm, usb2_dp, usb2_dm;

// +dbgcfg=<16 hex digits>: at cycle 1000 send the UART escape C3h + the 8 bytes (least significant first) that set
// core 3's DEBUG_SNAP run-time freeze rule (pc_soc UART_KBD; tools/board_run.py --freeze)
reg tb_urx = 1'b1;
initial begin : dbgcfg_send
    reg [63:0] v; reg [7:0] b; integer q, t;
    if ($value$plusargs("dbgcfg=%h", v)) begin
        repeat (1000) @(posedge clk);
        for (q = 0; q < 9; q = q + 1) begin
            b = q == 0 ? 8'hC3 : v[8*(q-1) +: 8];
            tb_urx = 1'b0; repeat (CLKS_PER_BIT) @(posedge clk);
            for (t = 0; t < 8; t = t + 1) begin tb_urx = b[t]; repeat (CLKS_PER_BIT) @(posedge clk); end
            tb_urx = 1'b1; repeat (2 * CLKS_PER_BIT) @(posedge clk);
        end
        $display("[tb] sent the debug freeze rule %h", v);
    end
end
// +keys=CYCLE:HEXBYTES[,CYCLE:HEXBYTES...] (needs UART_KBD): at system-clock cycle CYCLE (the `cycles` count) type the
// bytes (set-2 scan codes, e.g. 5AF05A = ENTER make + break) through the UART into pc_soc's keyboard, one every
// +key_gap=N cycles (default 200000: ~4 ms, slower than PS/2's ~1 ms per byte - pc_soc holds one byte)
longint cycles = 0;                       // (64 bits: Quake runs past 2^31 cycles)
task tb_uart_byte(input [7:0] b);
    integer t;
    tb_urx = 1'b0; repeat (CLKS_PER_BIT) @(posedge clk);
    for (t = 0; t < 8; t = t + 1) begin tb_urx = b[t]; repeat (CLKS_PER_BIT) @(posedge clk); end
    tb_urx = 1'b1; repeat (2 * CLKS_PER_BIT) @(posedge clk);
endtask
function integer hexv(input [7:0] c);
    hexv = (c >= "0" && c <= "9") ? c - "0" : (c >= "a" && c <= "f") ? c - "a" + 10 : (c >= "A" && c <= "F") ? c - "A" + 10 : -1;
endfunction
initial begin : keys_send
    reg [8*1024-1:0] ks; integer gap, i, n, h, nib; longint at; reg [7:0] c, b; reg in_hex;
    if (!$value$plusargs("key_gap=%d", gap)) gap = 200000;
    if ($value$plusargs("keys=%s", ks)) begin
        n = 1024; while (n > 0 && ks[8*(n-1) +: 8] == 8'd0) n = n - 1;    // (the string is right-aligned: n chars)
        at = 0; in_hex = 1'b0; nib = 0; b = 8'd0;
        for (i = n - 1; i >= -1; i = i - 1) begin
            c = i >= 0 ? ks[8*i +: 8] : ",";
            if (c == ":") begin in_hex = 1'b1; nib = 0; wait (cycles >= at); $display("[tb] keys at cycle %0d (asked %0d)", cycles, at); end
            else if (c == ",") begin in_hex = 1'b0; at = 0; end
            else if (!in_hex) at = at * 10 + (c - "0");
            else begin
                h = hexv(c);
                if (h >= 0) begin
                    b = { b[3:0], h[3:0] }; nib = nib + 1;
                    if (nib == 2) begin
                        tb_uart_byte(b); $display("[tb] key byte %02x sent at cycle %0d", b, cycles); nib = 0;
                        repeat (gap) @(posedge clk);
                    end
                end
            end
        end
    end
end
// +keys_file=PATH: the same, decided while the run goes on - every 5,000,000 cycles the tb reads PATH (lines
// "CYCLE HEXBYTES"; a missing file is no keys) and types each new line's bytes at CYCLE (at once if CYCLE is past;
// a line is taken once, in file order)
initial begin : keys_file_send
    reg [8*512-1:0] kf, hx; integer fd, done_n, k, r, gap, i, h, nib; longint at; reg [7:0] b, c;
    if (!$value$plusargs("key_gap=%d", gap)) gap = 200000;
    if ($value$plusargs("keys_file=%s", kf)) begin
        done_n = 0;
        forever begin
            repeat (5000000) @(posedge clk);
            fd = $fopen(kf, "r");
            if (fd != 0) begin
                k = 0;
                while (!$feof(fd)) begin
                    hx = 0; r = $fscanf(fd, "%d %s\n", at, hx);
                    if (r == 2) begin
                        k = k + 1;
                        if (k > done_n) begin
                            done_n = k;
                            wait (cycles >= at);
                            $display("[tb] keys_file line %0d at cycle %0d (asked %0d)", k, cycles, at);
                            nib = 0; b = 8'd0;
                            for (i = 511; i >= 0; i = i - 1) begin
                                c = hx[8*i +: 8]; h = hexv(c);
                                if (c != 0 && h >= 0) begin
                                    b = { b[3:0], h[3:0] }; nib = nib + 1;
                                    if (nib == 2) begin tb_uart_byte(b); $display("[tb] key byte %02x sent at cycle %0d", b, cycles); nib = 0; repeat (gap) @(posedge clk); end
                                end
                            end
                        end
                    end
                    else if (r <= 0) begin : skip reg [8*256-1:0] junk; r = $fgets(junk, fd); end
                end
                $fclose(fd);
            end
        end
    end
end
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

`ifdef SYS1CLK
`ifdef SYS100
localparam TB_CLK_HZ = 100_000_000;             // SYS100: 100 MHz
`elsif SYS95
localparam TB_CLK_HZ = 95_000_000;              // SYS95: 95 MHz
`elsif SYS90
localparam TB_CLK_HZ = 90_000_000;              // SYS90: 90 MHz
`elsif SYS85
localparam TB_CLK_HZ = 85_000_000;              // SYS85: 85 MHz
`elsif SYS80
localparam TB_CLK_HZ = 80_000_000;              // SYS80: the same at 80 MHz
`else
localparam TB_CLK_HZ = 75_000_000;
`endif                                           // SYS75: one clk = one CPU cycle for the devices' time base too
`else
localparam TB_CLK_HZ = 50_000_000;
`endif
pc_soc #(
    .CLK_HZ       (TB_CLK_HZ),
    .ROM_INIT     (ROM_HEX),
    .CFG_INIT     (CFG_HEX),
    .CLKS_PER_BIT (CLKS_PER_BIT),
    .BOOT_FLASH   (BOOT_FLASH)
) dut (
    .clk         (clk),
    .rst_n       (rst_n),
    .clk_cpu     (clk_cpu),
    .clk_fpu     (clk_fpu),
    .clk_vga     (clk_vga),
    .rst_vga_n   (rst_vga_n),
    .uart_tx     (tx),
    .uart_rx     (tb_urx),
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
            $fflush;
            tail   = { tail[31:0], ch };
            nchars = nchars + 1;
        end
    end
end

// +asvgatrace: log I/O accesses to the ASVGA ports
reg asvgatrace = 0;
initial asvgatrace = $test$plusargs("asvgatrace");
reg iotrace = 0;                                    // +iotrace: every port access
initial iotrace = $test$plusargs("iotrace");
always @(posedge clk) if ((asvgatrace && (dut.io_address == 16'h01CC || dut.io_address == 16'h01D0)) || iotrace) begin
    if (dut.io_write && !dut.io_waitrequest) $display("[io] cycle %0d: OUT %04x be %b data %08x", cycles, dut.io_address, dut.io_byteenable, dut.io_writedata);
    if (dut.io_read  && !dut.io_waitrequest) $display("[io] cycle %0d: IN  %04x be %b", cycles, dut.io_address, dut.io_byteenable);
end
always @(posedge clk) if (asvgatrace && dut.dio_readdatavalid) $display("[io]   -> %08x", dut.dio_readdata);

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
initial if (!$value$plusargs("capture_every=%d", capture_every)) capture_every = 0;
reg [8*48:1] frame_name;
longint cap_cycle = 0;
task write_ppm;
    integer fd, i, j;
    reg [23:0] p;
    begin
        if (capture_every > 0) begin
            $sformat(frame_name, "build/frame_%0d.ppm", cap_cycle);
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
                if (capture_every > 0) begin captured = 1'b0; armed <= 1'b0; end   // ready for the next one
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
    rt_fd = $fopen("build/rtrace.txt", "w");
    if (!$value$plusargs("rtrace_max=%d", rt_max)) rt_max = 2000000;
end
// (C12) a buffered store commits before its write is confirmed; if the write then faults, the store runs again and
// its record must not stand. So each record is held until the next one (or the end) and dropped on core 2's sb_flt.
reg [31:0] rq_eip, rq_efl, rq_r0, rq_r1, rq_r2, rq_r3, rq_r4, rq_r5, rq_r6, rq_r7;
reg [15:0] rq_cs, rq_ds, rq_es, rq_ss, rq_fs, rq_gs;
reg        rq_v = 1'b0;
task rt_flush;
    if (rq_v) $fwrite(rt_fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h\n",
        rq_eip, rq_cs, rq_efl, rq_r0, rq_r1, rq_r2, rq_r3, rq_r4, rq_r5, rq_r6, rq_r7, rq_ds, rq_es, rq_ss, rq_fs, rq_gs);
endtask
// +rtrace_pg: records start once CR0.PG is first set (Windows' VMM); +rtrace_from=N: from cycle N
reg     rt_go = 1'b1;
integer rt_from = 0;
initial begin
    if ($test$plusargs("rtrace_pg")) rt_go = 1'b0;
    if ($value$plusargs("rtrace_from=%d", rt_from)) rt_go = 1'b0;
end
always @(posedge clk_cpu) if (!rt_go && ((rt_from == 0 && dut.cpu.cr0[31]) || (rt_from != 0 && cycles >= rt_from))) begin
    rt_go <= 1'b1;
    $display("[tb] rtrace starts at cycle %0d", cycles);
end
always @(posedge clk_cpu) if (rt_fd != 0 && rt_go) begin      // (the CPU's clock: one record per retirement)
    if (dut.cpu.rt_valid && rt_n < rt_max) begin
        rt_flush;
        rq_eip = dut.cpu.eip; rq_cs = dut.cpu.sel[1]; rq_efl = dut.cpu.rt_eflags;
        rq_r0 = dut.cpu.r[0]; rq_r1 = dut.cpu.r[1]; rq_r2 = dut.cpu.r[2]; rq_r3 = dut.cpu.r[3];
        rq_r4 = dut.cpu.r[4]; rq_r5 = dut.cpu.r[5]; rq_r6 = dut.cpu.r[6]; rq_r7 = dut.cpu.r[7];
        rq_ds = dut.cpu.sel[3]; rq_es = dut.cpu.sel[0]; rq_ss = dut.cpu.sel[2]; rq_fs = dut.cpu.sel[4]; rq_gs = dut.cpu.sel[5];
        rq_v = 1'b1;
        if (rt_n == rt_peek_n)
            $display("[rtpeek] record %0d: [%h] = %h", rt_n, rt_peek_a, mig.mem[ddr_line(rt_peek_a >> 4)] >> (32 * rt_peek_a[3:2]));
        rt_n = rt_n + 1;
    end
    if (dut.cpu.sb_flt && rq_v) begin rq_v = 1'b0; rt_n = rt_n - 1; end
end
final if (rt_fd != 0) rt_flush;

`ifdef CORE3
// +stall=N (the lockstep gate): no micro-op commits for N CPU cycles (and the core is not in HLT) while the program
// runs -> "[tb] STALL", a dump of the core's wait state, RESULT: FAIL. 0 / absent: off.
integer    stall_max = 0, stall_n = 0;
initial if (!$value$plusargs("stall=%d", stall_max)) stall_max = 0;
always @(posedge clk_cpu) if (dut.cpu_rst_n && stall_max > 0 && !reported) begin
    if (dut.cpu.rt_valid || dut.cpu.commit.cmt || dut.cpu.halted) stall_n = 0;   // (cmt: a micro-op leaves W - a long REP string retires once)
    else stall_n = stall_n + 1;
    if (stall_n == stall_max) begin
        $display("\n[tb] STALL: no instruction retired for %0d cycles (cycle %0d, %0d records; last retired EIP %h CS %h)",
                 stall_max, cycles, rt_n, dut.cpu.eip, dut.cpu.sel[1]);
        $display("[tb]   W: v %b cls %0d own_w %b fp_hold %b wk_need %b wk_dn %b w_st %b sq_n %0d w_flt %b ev_pend %b",
                 dut.cpu.commit.w_v, dut.cpu.commit.cls, dut.cpu.commit.own_w, dut.cpu.commit.fp_hold, dut.cpu.commit.wk_need,
                 dut.cpu.commit.wk_dn, dut.cpu.commit.w_st, dut.cpu.commit.sq_n, dut.cpu.commit.w_flt, dut.cpu.commit.ev_pend);
        $display("[tb]   store queue: n %0d pending %b dead %b; M: v %b pend %b cf %b; A2 v %b; mem: acc %b ini %b k_st %0d",
                 dut.cpu.dmem.sq_n, dut.cpu.dmem.q_pnd, dut.cpu.dmem.q_dead, dut.cpu.dmem.m_v, dut.cpu.dmem.m_pend,
                 dut.cpu.dmem.m_cf, dut.cpu.dmem.a2_v, dut.cpu.mem.acc, dut.cpu.mem.ini, dut.cpu.mem.k_st);
        $display("[tb]   c3_fpu: wp %0d cp %0d sent %0d lag %0d open %b snt %b drain %b hr %b rp %0d rf_wp %0d cf_ok %b",
                 dut.cpu.commit.fpu.wp, dut.cpu.commit.fpu.cp, dut.cpu.commit.fpu.sent, dut.cpu.commit.fpu.lag,
                 dut.cpu.commit.fpu.open, dut.cpu.commit.fpu.snt, dut.cpu.commit.fpu.drain, dut.cpu.commit.fpu.hr,
                 dut.cpu.commit.fpu.rp, dut.cpu.commit.fpu.rf_wp, dut.cpu.commit.fpu.cf_ok);
`ifdef FPU3N
        $display("[tb]   c3_fpx: st %0d k %0d r_n %0d h_v %b h %h cf_rp %0d started %0d busy %b idle %b; fpu3n: a_v %b sbusy %b outing %b nout %0d o_n %0d s_pc %0d",
                 dut.cpu.commit.fpu.fpx.st, dut.cpu.commit.fpu.fpx.k, dut.cpu.commit.fpu.fpx.r_n, dut.cpu.commit.fpu.fpx.h_v,
                 dut.cpu.commit.fpu.fpx.h[15:0], dut.cpu.commit.fpu.fpx.cf_rp, dut.cpu.commit.fpu.fpx.started,
                 dut.cpu.commit.fpu.fpx.busy, dut.cpu.commit.fpu.fpx.idle, dut.cpu.commit.fpu.fpx.fpu_inst.ctl.a_v,
                 dut.cpu.commit.fpu.fpx.fpu_inst.ctl.sbusy, dut.cpu.commit.fpu.fpx.fpu_inst.ctl.outing,
                 dut.cpu.commit.fpu.fpx.fpu_inst.ctl.nout, dut.cpu.commit.fpu.fpx.fpu_inst.ctl.o_n, dut.cpu.commit.fpu.fpx.fpu_inst.ctl.s_pc);
`endif
        $display("[tb] RESULT: FAIL");
        if (rt_fd != 0) rt_flush;
        $finish;
    end
end
`endif

// +memdump=<file>: when the run stops (+stop_pf), write the first 128 MB of the DDR3 model there (raw bytes) - the
// page tables, code and data of the moment (tools: a page walk with CR3 from the [exc] lines)
// the DDR model's line of byte address / 16 (LITE_SIM: ddr3_lite_app's bank mapping sits in front of the model)
function [23:0] ddr_line(input [23:0] q);
`ifdef LITE_SIM
`ifndef NO_BANKXOR
`define TB_BXOR
`endif
`endif
`ifdef TB_BXOR
    ddr_line = { q[23:10], q[9:7] ^ q[12:10] ^ q[18:16], q[6:0] };
`else
    ddr_line = q;
`endif
endfunction
task mem_dump;
    integer fd, q, w;
    reg [8*512-1:0] fn;
    reg [127:0] line;
    if ($value$plusargs("memdump=%s", fn)) begin
        fd = $fopen(fn, "wb");
        for (q = 0; q < (1 << 23); q = q + 1) begin
            line = mig.mem[ddr_line(q)];
            for (w = 0; w < 16; w = w + 1) $fwrite(fd, "%c", line[8*w +: 8]);
        end
        $fclose(fd);
        $display("[tb] memory written to %0s", fn);
    end
endtask
`ifdef CORE3
// +excmon: print every exception core 3 delivers in protected mode outside V86 (vector < 32, not INT n), with CR2;
// +stop_pf=N: finish N cycles after the first ring-0 #PF outside V86
// +stop_r3=N: finish N cycles after the first ring-3 exception of the kinds Windows turns into an application fault
// (divide error, BOUND, #UD, #SS, #GP, x87 / alignment errors - not #NM or #PF, which Windows handles), outside V86
integer exc_stop = -1, exc_left = -1, r3_stop = -1, r3_left = -1;
reg     excmon = 1'b0;
initial begin
    excmon = $test$plusargs("excmon");
    if (!$value$plusargs("stop_r3=%d", r3_stop)) r3_stop = -1;
    if (!$value$plusargs("stop_pf=%d", exc_stop)) exc_stop = -1;
end
always @(posedge clk_cpu) if (dut.cpu_rst_n) begin
    if (dut.cpu.commit.ev_go && dut.cpu.cr0[0] && !dut.cpu.eflags[17] && dut.cpu.commit.ev_vec < 8'd32 && !dut.cpu.commit.ev_soft) begin
        if (excmon)
            $display("[exc] cycle %0d: vec %02x err %04x ret %h cs %04x base %h cpl %0d cr2 %h cr3 %h esp %h rt_n %0d",
                     cycles, dut.cpu.commit.ev_vec, dut.cpu.commit.ev_err, dut.cpu.commit.ev_ret, dut.cpu.sel[1], cs_base,
                     dut.cpu.cpl, dut.cpu.cr2, dut.cpu.cr3, dut.cpu.r[4], rt_n);
        if (exc_stop >= 0 && exc_left < 0 && dut.cpu.commit.ev_vec == 8'd14 && dut.cpu.cpl == 2'd0) exc_left = exc_stop;
        if (r3_stop >= 0 && r3_left < 0 && dut.cpu.cpl == 2'd3 && (dut.cpu.commit.ev_vec == 8'd0 || dut.cpu.commit.ev_vec == 8'd5 ||
            dut.cpu.commit.ev_vec == 8'd6 || dut.cpu.commit.ev_vec == 8'd12 || dut.cpu.commit.ev_vec == 8'd13 ||
            dut.cpu.commit.ev_vec == 8'd16 || dut.cpu.commit.ev_vec == 8'd17)) begin
            r3_left = r3_stop;
            $display("[tb] ring-3 exception %02x at %04x:%h (cycle %0d, retire %0d): stopping in %0d cycles", dut.cpu.commit.ev_vec,
                     dut.cpu.sel[1], dut.cpu.commit.ev_ret, cycles, rt_n, r3_stop);
        end
    end
    if (r3_left > 0) r3_left = r3_left - 1;
    else if (r3_left == 0) begin $display("[tb] stop after the ring-3 exception (cycle %0d)", cycles); $finish; end
    if (exc_left > 0) exc_left = exc_left - 1;
    else if (exc_left == 0) begin
        $display("[tb] stop after the ring-0 #PF (cycle %0d)", cycles);
        mem_dump;
        $finish;
    end
end
`endif

// ---------------------------------------------------------------- differential record / replay (diff_dpi.cpp)
// DIFF_REC (core 2): +record=FILE writes every retire's state and the external events (interrupts, I/O, device-memory
// reads, DMA writes) to FILE (zstd). DIFF_REP (CORE3 + C3_REPLAY): +replay=FILE runs core 3 against it - I/O reads
// answered from the record, interrupts forced at the recorded instruction, every retire compared; +replay_follow reads
// a record still being written; +diff_report=PATH (default build/diff_report.txt). tools/diff/diffrun.sh drives both.
`ifdef DIFF_REC
`define DIFF_ON
`endif
`ifdef DIFF_REP
`define DIFF_ON
`endif
`ifdef DIFF_ON
wire [511:0] df_st = { dut.cpu.eip, 16'd0, dut.cpu.sel[1], dut.cpu.rt_eflags, dut.cpu.r[0], dut.cpu.r[1], dut.cpu.r[2],
                       dut.cpu.r[3], dut.cpu.r[4], dut.cpu.r[5], dut.cpu.r[6], dut.cpu.r[7], 16'd0, dut.cpu.sel[3],
                       16'd0, dut.cpu.sel[0], 16'd0, dut.cpu.sel[2], 16'd0, dut.cpu.sel[4], 16'd0, dut.cpu.sel[5] };
// the CPU's reads of device memory (the VGA window A0000-BFFFF, the blitter's register page E0FFFxxx): diagnostics
reg  [31:0] df_mm_a = 32'd0;
reg  [3:0]  df_mm_be = 4'd0;
reg  [2:0]  df_mm_left = 3'd0;
function df_dev(input [31:0] a); df_dev = a[31:17] == 15'h0005 || a[31:12] == 20'hE0FFF; endfunction
`endif
`ifdef DIFF_REC
import "DPI-C" function void dpi_rec_open(input string path);
import "DPI-C" function void dpi_rec_retire(input bit [511:0] st, input longint cyc);
import "DPI-C" function void dpi_rec_drop();
import "DPI-C" function void dpi_rec_int(input int vec);
import "DPI-C" function void dpi_rec_io(input int wr, input int port, input int be, input int data);
import "DPI-C" function void dpi_rec_mm(input int addr, input int be, input int data);
import "DPI-C" function void dpi_rec_dma(input int src, input int addr, input int be, input int data);
import "DPI-C" function void dpi_rec_exc(input int vec, input int ret, input int err, input int cs);
import "DPI-C" function void dpi_rec_close(input longint cyc);
reg         df_on = 1'b0;
reg  [15:0] df_io_a = 16'd0;
reg  [3:0]  df_io_be = 4'd0;
reg         df_evp = 1'b0;
initial begin : df_rec_init
    reg [8*512-1:0] fn;
    if ($value$plusargs("record=%s", fn)) begin dpi_rec_open(fn); df_on = 1'b1; end
end
final if (df_on) dpi_rec_close(cycles);
always @(posedge clk) if (df_on) begin
    if (dut.cpu.rt_valid) dpi_rec_retire(df_st, cycles);
    if (dut.cpu.sb_flt) dpi_rec_drop();
    if (dut.cpu.interrupt_done) dpi_rec_int({ 24'd0, dut.cpu.ev_vec });
    if (dut.io_read && !dut.io_waitrequest) begin df_io_a = dut.io_address; df_io_be = dut.io_byteenable; end
    if ($test$plusargs("diffdbg") && (dut.io_readdatavalid || (dut.io_read && !dut.io_waitrequest)))
        $display("[diffdbg] cycle %0d: io rd %b acc %b a %h be %b rdv %b data %h eax %h rt %b", cycles, dut.io_read,
                 !dut.io_waitrequest, dut.io_address, dut.io_byteenable, dut.io_readdatavalid, dut.io_readdata, dut.cpu.r[0], dut.cpu.rt_valid);
    if (dut.io_readdatavalid) dpi_rec_io(0, { 16'd0, df_io_a }, { 28'd0, df_io_be }, dut.io_readdata);
    if (dut.io_write && !dut.io_waitrequest) dpi_rec_io(1, { 16'd0, dut.io_address }, { 28'd0, dut.io_byteenable }, dut.io_writedata);
    // device-memory reads (core 2: one read in flight)
    if (dut.avm_read && !dut.avm_waitrequest && df_dev(dut.avm_address)) begin
        df_mm_a = dut.avm_address; df_mm_be = dut.avm_byteenable; df_mm_left = dut.avm_burstcount;
    end
    if (dut.avm_readdatavalid && df_mm_left != 3'd0) begin
        dpi_rec_mm(df_mm_a, { 28'd0, df_mm_be }, dut.avm_readdata);
        df_mm_a = df_mm_a + 32'd4; df_mm_left = df_mm_left - 3'd1;
    end
    // DMA writes into memory (ISA DMA byte / word masters)
    if (dut.dma_avm_write && !dut.dma_avm_waitrequest) dpi_rec_dma(0, dut.dma_avm_address, 1, { 24'd0, dut.dma_avm_writedata });
    if (dut.dw_avm_write && !dut.dw_avm_waitrequest) dpi_rec_dma(1, dut.dw_avm_address, 3, { 16'd0, dut.dw_avm_writedata });
    // events delivered (diagnostics)
    df_evp <= dut.cpu.ev_pend;
    if (dut.cpu.ev_pend && !df_evp) dpi_rec_exc({ 24'd0, dut.cpu.ev_vec }, dut.cpu.ev_ret, { 16'd0, dut.cpu.ev_err }, { 16'd0, dut.cpu.sel[1] });
end
`endif
`ifdef DIFF_REP
import "DPI-C" function void dpi_rp_open(input string path, input int follow, input string report);
import "DPI-C" function int dpi_rp_retire(input bit [511:0] st, input longint cyc);
import "DPI-C" function int dpi_rp_next_int(output longint n, output int vec);
import "DPI-C" function int dpi_rp_int(input int vec, input longint cnt);
import "DPI-C" function int dpi_rp_peek_ior(output int data);
import "DPI-C" function int dpi_rp_ior(input int port, input int be, input longint cnt);
import "DPI-C" function int dpi_rp_iow(input int port, input int be, input int data, input longint cnt);
import "DPI-C" function void dpi_rp_exc(input int vec, input int ret, input int err, input int cs, input longint cnt);
import "DPI-C" function void dpi_rp_mm(input int addr, input int be, input int data, input longint cnt);
import "DPI-C" function int dpi_rp_fail(input string s);
import "DPI-C" function void dpi_rp_note(input string s, input longint cnt);
import "DPI-C" function void dpi_rp_close();
import "DPI-C" function int dpi_rp_peek_regs(input int i, output longint n, output bit [255:0] regs);
reg         df_on = 1'b0, df_int_k = 1'b0, df_io_k = 1'b0, df_dbg = 1'b0, df_io_fl = 1'b0;
initial df_dbg = $test$plusargs("diffdbg");
longint     df_n = 0;                           // core 3's retires (the testbench's count)
integer     df_tail = -1;                       // cycles to run on after the stop (the report is written already)
task df_next_int;
    longint n; integer v;
    if (dpi_rp_next_int(n, v) != 0) begin
        dut.cpu.commit.rp_n = n; dut.cpu.commit.rp_vec = v[7:0]; df_int_k = 1'b1;
        if (df_dbg) $display("[diffdbg] next interrupt: vector %h after #%0d (now #%0d, core 3 count %0d)", v[7:0], n, df_n, dut.cpu.commit.rp_cnt);
    end else begin
        dut.cpu.commit.rp_n = 64'hFFFFFFFFFFFFFFFF; df_int_k = 1'b0;
    end
endtask
longint     df_win = 0;                         // (+rp_win=N: trace window)
initial if (!$value$plusargs("rp_win=%d", df_win)) df_win = 0;
longint     df_fixes = 0;
longint     df_espf = 0;                        // (c3_commit rp_esp) event pushes of the old ESP made core 2's                       // (c3_commit rp_fix) loads given core 2's PTE A / D bits
task df_next_exp;                               // core 2's EAX..EDI after the next three retires (c3_commit rp_exp0..2)
    longint n; bit [255:0] g;
    if (dpi_rp_peek_regs(0, n, g) != 0) begin dut.cpu.commit.rp_exp0 = g; dut.cpu.commit.rp_en0 = n; end else dut.cpu.commit.rp_en0 = 64'hFFFFFFFFFFFFFFFF;
    if (dpi_rp_peek_regs(1, n, g) != 0) begin dut.cpu.commit.rp_exp1 = g; dut.cpu.commit.rp_en1 = n; end else dut.cpu.commit.rp_en1 = 64'hFFFFFFFFFFFFFFFF;
    if (dpi_rp_peek_regs(2, n, g) != 0) begin dut.cpu.commit.rp_exp2 = g; dut.cpu.commit.rp_en2 = n; end else dut.cpu.commit.rp_en2 = 64'hFFFFFFFFFFFFFFFF;
endtask
task df_next_io;
    integer d;
    df_io_k = dpi_rp_peek_ior(d) != 0;
    dut.rp_io_d = d;
endtask
task df_stop(input integer st);
    if (st != 0 && df_tail < 0) df_tail = 2;
endtask
initial begin : df_rep_init
    reg [8*512-1:0] fn, rp;
    if (!$value$plusargs("diff_report=%s", rp)) rp = "build/diff_report.txt";
    if ($value$plusargs("replay=%s", fn)) begin
        dpi_rp_open(fn, $test$plusargs("replay_follow") ? 1 : 0, rp);
        #1;                             // (after the design's own time-0 initialisation)
        df_next_int; df_next_io; df_next_exp; df_on = 1'b1;
    end
end
final if (df_on) dpi_rp_close();
always @(posedge clk_cpu) if (df_on) begin
    if (df_tail > 0) df_tail = df_tail - 1;
    else if (df_tail == 0) $finish;
    if (dut.cpu.rt_valid && df_tail < 0) begin
        df_n = df_n + 1;
        df_stop(dpi_rp_retire(df_st, cycles));
        if (!df_int_k) df_next_int;
        if (!df_io_k && !df_io_fl) df_next_io;
        df_next_exp;
    end
    // +rp_win=N: trace core 3 around record retire N (W's micro-ops, the data-side requests and results)
    if (df_win != 0 && dut.cpu.commit.rp_cnt + 6 >= df_win && dut.cpu.commit.rp_cnt <= df_win + 1) begin
        if (dut.cpu.commit.w_v)
            $display("[rpw] %0d cnt %0d W v cmt %b own %b flt %b end %b cls %0d op %0d sz %0d rd %0d wr %b mem %0d mlen %0d mc %b ua %0d res %h x %h y %h nxt %h ilen %0d fsd %h cr3 %h",
                     cycles, dut.cpu.commit.rp_cnt, dut.cpu.commit.cmt, dut.cpu.commit.own_w, dut.cpu.commit.w_flt, dut.cpu.commit.w_end,
                     dut.cpu.commit.w_u[5:0], dut.cpu.commit.w_u[10:6], dut.cpu.commit.w_u[12:11], dut.cpu.commit.w_u[19:16], dut.cpu.commit.w_u[21],
                     dut.cpu.commit.w_u[52:51], dut.cpu.commit.w_u[56:53], dut.cpu.commit.w_u[277], dut.cpu.commit.w_u[276:267],
                     dut.cpu.commit.w_res, dut.cpu.commit.w_x, dut.cpu.commit.w_y, dut.cpu.commit.w_u[265:234], dut.cpu.commit.w_u[95:92], dut.cpu.descs[4*64 +: 64], dut.cpu.cr3);
        if (dut.cpu.mem.s_v)
            $display("[rpw] %0d   mem s_a %h wr %b one %b d %h ld_done %b slow %b ld_data %h", cycles, dut.cpu.mem.s_a, dut.cpu.mem.s_wr,
                     dut.cpu.mem.s_one, dut.cpu.mem.s_d, dut.cpu.mem.ld_done, dut.cpu.mem.ld_slow, dut.cpu.mem.ld_data);
        if (dut.cpu.mem.e_done)
            $display("[rpw] %0d   mem e_done res %h slow %b", cycles, dut.cpu.mem.e_res, dut.cpu.mem.e_slow);
    end
    if (dut.cpu.commit.rp_esp && dut.cpu.commit.cmt && df_tail < 0) begin
        df_espf = df_espf + 1;
        dpi_rp_note($sformatf("ESP high-half fix (event push from a 16-bit SS, as core 2): T5 %h", dut.cpu.commit.w_res), dut.cpu.commit.rp_cnt + 1);
        if (df_espf <= 200) $display("[diff] ESP high-half fix #%0d at retire #%0d: old ESP pushed as %h (core 2's SP zero-extended)",
                                     df_espf, dut.cpu.commit.rp_cnt + 1, dut.cpu.commit.w_res);
    end
    if (dut.cpu.commit.rp_fix && df_tail < 0) begin
        df_fixes = df_fixes + 1;
        dpi_rp_note($sformatf("PTE A/D fix: reg %0d %h -> %h (eip %h)", dut.cpu.commit.w_u[19:16], dut.cpu.commit.w_res,
                              dut.cpu.commit.rp_ev, dut.cpu.eip), dut.cpu.commit.rp_cnt + 1);
        if (df_fixes <= 200) $display("[diff] PTE A/D fix #%0d at retire #%0d: reg %0d core 3 %h, core 2 %h", df_fixes, dut.cpu.commit.rp_cnt + 1,
                                      dut.cpu.commit.w_u[19:16], dut.cpu.commit.w_res, dut.cpu.commit.rp_ev);
    end
    if (dut.cpu.commit.int_ack && df_tail < 0) begin
        if (dut.cpu.commit.rp_cnt != df_n)
            df_stop(dpi_rp_fail($sformatf("core 3's interrupt count %0d is not the testbench's %0d", dut.cpu.commit.rp_cnt, df_n)));
        df_stop(dpi_rp_int({ 24'd0, dut.cpu.commit.ev_vec }, df_n));
        df_next_int;
    end
    // a forced interrupt core 3 can not take where it is due (its instruction ends but the interrupt is not taken)
    if (dut.cpu.commit.cmt && dut.cpu.commit.w_end && dut.cpu.commit.int_q && !dut.cpu.commit.int_tk && df_tail < 0)
        dpi_rp_note($sformatf("forced interrupt NOT taken at the end of #%0d (cls %0d): IF %b shadow %b/%b ev_pend %b db_tk %b, eip %h",
                    df_n + 1, dut.cpu.commit.cls, dut.cpu.commit.w_fl[9], dut.cpu.commit.int_sh, dut.cpu.commit.sh_set,
                    dut.cpu.commit.ev_pend, dut.cpu.commit.db_tk, dut.cpu.eip), df_n);
    if (dut.c_io_read && !dut.c_io_waitrequest && df_tail < 0) begin
        df_stop(dpi_rp_ior({ 16'd0, dut.c_io_address }, { 28'd0, dut.c_io_byteenable }, df_n));
        df_io_k = 1'b0; df_io_fl = 1'b1;    // (the value stays until the read's data phase, then the next one is loaded)
    end
    if (dut.c_io_readdatavalid) begin df_io_fl = 1'b0; df_next_io; end
    if (df_dbg && dut.cpu.commit.cmt && dut.cpu.commit.w_end && dut.cpu.commit.rp_cnt + 3 >= dut.cpu.commit.rp_n && dut.cpu.commit.rp_cnt <= dut.cpu.commit.rp_n)
        $display("[diffdbg] cycle %0d: end of #%0d (rp_n %0d) int_q %b int_tk %b IF %b sh %b/%b evp %b cls %0d", cycles, dut.cpu.commit.rp_cnt + 1,
                 dut.cpu.commit.rp_n, dut.cpu.commit.int_q, dut.cpu.commit.int_tk, dut.cpu.commit.w_fl[9], dut.cpu.commit.int_sh,
                 dut.cpu.commit.sh_set, dut.cpu.commit.ev_pend, dut.cpu.commit.cls);
    if (df_dbg && (dut.c_io_readdatavalid || (dut.c_io_read && !dut.c_io_waitrequest)))
        $display("[diffdbg] cycle %0d: io rd %b acc %b a %h be %b rdv %b data %h rp_io_d %h", cycles, dut.c_io_read,
                 !dut.c_io_waitrequest, dut.c_io_address, dut.c_io_byteenable, dut.c_io_readdatavalid, dut.c_io_readdata, dut.rp_io_d);
    if (dut.c_io_write && !dut.c_io_waitrequest && df_tail < 0)
        df_stop(dpi_rp_iow({ 16'd0, dut.c_io_address }, { 28'd0, dut.c_io_byteenable }, dut.c_io_writedata, df_n));
    if (dut.cpu.commit.ev_go)
        dpi_rp_exc({ 24'd0, dut.cpu.commit.ev_vec }, dut.cpu.commit.ev_ret, { 16'd0, dut.cpu.commit.ev_err }, { 16'd0, dut.cpu.sel[1] }, df_n);
    if (dut.avm_read && !dut.avm_waitrequest && df_dev(dut.avm_address)) begin
        df_mm_a = dut.avm_address; df_mm_be = dut.avm_byteenable; df_mm_left = dut.avm_burstcount;
    end
    if (dut.avm_readdatavalid && df_mm_left != 3'd0) begin
        dpi_rp_mm(df_mm_a, { 28'd0, df_mm_be }, dut.avm_readdata, df_n);
        df_mm_a = df_mm_a + 32'd4; df_mm_left = df_mm_left - 3'd1;
    end
end
`endif

// ---------------------------------------------------------------- memory statistics
// (the memory system's clock: core 3 runs it on clk_cpu - bus75; the counts are in its cycles)
`ifdef CORE3
wire clk_mem = clk_cpu;
`else
wire clk_mem = clk;
`endif
integer st_rd_rom = 0, st_rd_lone = 0;
integer st_wr_tx = 0, st_rd_tx = 0, st_wr_beats = 0, st_rd_beats = 0, st_wait = 0, st_rwait = 0, st_busy = 0;
always @(posedge clk_mem) if (dut.cpu_rst_n) begin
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
longint max_cycles = MAX_CYCLES;
integer capture_at = 0;
initial begin
    if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = MAX_CYCLES;
    if (!$value$plusargs("capture_at=%d", capture_at)) capture_at = 0;
end
integer idle   = 0;
reg     result_pass = 1'b0;
reg     reported = 1'b0;
// +warm_at=N (+warm_len=M, default 2000): a warm reset (the board's BTN0) at cycle N - rst_n low for M clocks, the
// MIG not recalibrated; +warm_every=P repeats it every P cycles after that, +warm_count=C times in all (default:
// without end) - e.g. a bouncing button: +warm_len=3 +warm_every=400 +warm_count=6
integer warm_at, warm_len, warm_every, warm_count, warm_n = 0;
initial begin : warm_loop
    if (!$value$plusargs("warm_len=%d", warm_len)) warm_len = 2000;
    if (!$value$plusargs("warm_every=%d", warm_every)) warm_every = 0;
    if (!$value$plusargs("warm_count=%d", warm_count)) warm_count = 0;
    if ($value$plusargs("warm_at=%d", warm_at)) forever begin
        wait (cycles >= warm_at);
        warm_n = warm_n + 1;
        $display("[tb] cycle %0d: warm reset #%0d (BTN0)", cycles, warm_n);
        warm_hold = 1'b1; repeat (warm_len) @(posedge clk); warm_hold = 1'b0;
        if (warm_every == 0 || warm_n == warm_count) disable warm_loop;
        warm_at = cycles + warm_every;
    end
end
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
    if (cycles > 0 && cycles % 25000000 == 0)
        $display("[tb] cycle %0d (last POST code %02x, CPU at %h)", cycles, last_post, dut.cpu_linear_ip);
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
    if (trace_n > 0 && cycles % trace_n == 0 && cycles > 0) begin
        $display("[trace] cycle %0d: cs base %h eip %h (linear %h) post %02x", cycles, cs_base, dut.cpu.eip,
                 cs_base + dut.cpu.eip, last_post);
        $fflush;
    end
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
            line = mig.mem[ddr_line((a >> 4) + q)];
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
always @(posedge clk_mem) begin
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

// ... and the CPU's reads of that 64-byte block (command and data beats; the CPU has one read outstanding)
reg [2:0]  wrd_left = 3'd0;
always @(posedge clk_mem) begin
    if (dut.avm_read && !dut.avm_waitrequest && (dut.avm_address & ~32'h3F) == (watch_a & ~32'h3F)) begin
        $display("[watch] cycle %0d: read %h burst %0d", cycles, dut.avm_address, dut.avm_burstcount);
        wrd_left <= dut.avm_burstcount;
    end
    else if (dut.avm_readdatavalid && wrd_left != 3'd0) begin
        $display("[watch] cycle %0d:   data %h", cycles, dut.avm_readdata);
        wrd_left <= wrd_left - 3'd1;
    end
end

// +itrace=<first linear address>: from the first time the CPU executes there, write every
// new instruction address (CS base + EIP: the next instruction to retire) to build/itrace.txt, up to 3000000 entries.
reg [31:0] itrace_start = 32'hFFFFFFFF;
reg        itrace_on = 1'b0;
integer    itrace_fd = 0, itrace_n = 0;
reg [31:0] itrace_last = 32'd0;
initial if ($value$plusargs("itrace=%h", itrace_start)) itrace_fd = $fopen("build/itrace.txt", "w");
reg        itrace_cyc = 1'b0;                  // +itrace_cyc: each line also gets the cycle (a stall shows as a gap)
initial itrace_cyc = $test$plusargs("itrace_cyc");
always @(posedge clk_cpu) if (itrace_fd != 0 && dut.cpu_rst_n) begin
    if (!itrace_on && cur_lin == itrace_start) itrace_on <= 1'b1;
    if ((itrace_on || cur_lin == itrace_start) && cur_lin != itrace_last && itrace_n < 3000000) begin
        if (itrace_cyc) $fwrite(itrace_fd, "%h %0d\n", cur_lin, cycles); else $fwrite(itrace_fd, "%h\n", cur_lin);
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

`ifdef MEMLAT
`include "memlat_probe.vh"                      // (memlat) where the CPU waits on memory: sim/memlat
`endif
endmodule
