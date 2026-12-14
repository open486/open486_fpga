// Unit test: gameport.v (I/O 201h timings, buttons, absent sticks) and usb_keyboard's gamepad keys
// (joystick / keyboard mode, Select as a shift, the Select + Start toggle). The USB keyboard port stays idle.
//   iverilog -g2012 -o t.vvp tb_gameport.v ../../hw/rtl/port/gameport.v ../../hw/rtl/port/usb_keyboard.v \
//     && vvp t.vvp
`timescale 1ns/1ps
module tb_gameport;
reg clk = 0, usbclk = 0, rst_n = 0;
always #10 clk = ~clk;                     // 50 MHz
always #41.667 usbclk = ~usbclk;           // 12 MHz
reg  [11:0] pad = 0;                       // { l r u d a b x y lb rb sel sta }
reg  [1:0]  dev = 2'd3;
wire        kbmode;
wire        ov; wire [7:0] od;
usb_keyboard kb(.clk(clk), .rst_n(rst_n), .usbclk(usbclk), .usbrst_n(rst_n),
                .u_rep(1'b0), .u_on(1'b0), .u_mod(8'd0), .u_k1(8'd0), .u_k2(8'd0), .u_k3(8'd0), .u_k4(8'd0),
                .out_valid(ov), .out_data(od), .out_ready(1'b1), .pad(dev == 2'd3 ? pad : 12'd0),
                .pad_kbmode(kbmode));
reg [15:0] a = 16'h0200; reg [3:0] be = 4'b0010; reg rd = 0, wr = 0;
wire sel, rv; wire [31:0] rdat;
gameport #(.CLK_HZ(50_000_000)) gp(.clk(clk), .rst_n(rst_n), .io_address(a), .io_byteenable(be), .io_read(rd), .io_write(wr),
              .sel(sel), .io_readdatavalid(rv), .io_readdata(rdat), .dev_type(dev),
              .pad_l(pad[11]), .pad_r(pad[10]), .pad_u(pad[9]), .pad_d(pad[8]),
              .pad_a(pad[7]), .pad_b(pad[6]), .pad_x(pad[5]), .pad_y(pad[4]), .kbmode(kbmode));
// key bytes out of usb_keyboard
reg [7:0] kq [0:255]; integer kn = 0;
always @(posedge clk) if (ov) begin kq[kn] = od; kn = kn + 1; end
integer errs = 0;
task expect_keys(input [511:0] name, input integer n, input [63:0] bytes);
    integer i; reg [7:0] b;
    begin
        repeat (3000) @(posedge clk);
        if (kn != n) begin $display("FAIL %0s: %0d bytes, expected %0d", name, kn, n); errs = errs + 1; end
        else for (i = 0; i < n; i = i + 1) begin
            b = bytes >> (8 * (n - 1 - i));
            if (kq[i] !== b) begin $display("FAIL %0s: byte %0d = %h, expected %h", name, i, kq[i], b); errs = errs + 1; end
        end
        if (errs == 0) $display("ok   %0s", name);
        kn = 0;
    end
endtask
task rdport(output [7:0] v);
    begin @(posedge clk) rd <= 1; @(posedge clk) rd <= 0; while (!rv) @(posedge clk); v = rdat[15:8]; end
endtask
// fire the one-shots, return the time (us) each of bits 0 / 1 / 2 / 3 stays 1 (capped at 2000 us)
task measure(output integer t0, output integer t1, output integer t2, output integer t3);
    integer t; reg [7:0] v;
    begin
        @(posedge clk) wr <= 1; @(posedge clk) wr <= 0;
        t0 = -1; t1 = -1; t2 = -1; t3 = -1;
        for (t = 0; t < 2000; t = t + 1) begin
            rdport(v);
            if (t0 < 0 && !v[0]) t0 = t; if (t1 < 0 && !v[1]) t1 = t;
            if (t2 < 0 && !v[2]) t2 = t; if (t3 < 0 && !v[3]) t3 = t;
            repeat (50 - 3) @(posedge clk);            // ~1 us per read
        end
    end
endtask
function ok_t(input integer t, input integer want);
    ok_t = (want < 0) ? (t < 0) : (t >= want - 3 && t <= want + 3);
endfunction
task axes(input [511:0] name, input integer wx, input integer wy);
    integer t0, t1, t2, t3;
    begin
        measure(t0, t1, t2, t3);
        if (!ok_t(t0, wx) || !ok_t(t1, wy) || t2 >= 0 || t3 >= 0) begin
            $display("FAIL %0s: X %0d Y %0d B %0d %0d us (want X %0d Y %0d, B never)", name, t0, t1, t2, t3, wx, wy); errs = errs + 1; end
        else $display("ok   %0s: X %0d us, Y %0d us, B absent", name, t0, t1);
    end
endtask
reg [7:0] v;
initial begin
    repeat (20) @(posedge clk); rst_n = 1; repeat (20) @(posedge clk);
    // ---- game port, joystick mode
    axes("centred", 574, 574);
    pad = 12'b1000_0000_0000; repeat (10) @(posedge clk); axes("left", 24, 574);
    pad = 12'b0110_0000_0000; repeat (10) @(posedge clk); axes("right + up", 1124, 24);
    pad = 12'b0001_0000_0000; repeat (10) @(posedge clk); axes("down", 574, 1124);
    pad = 12'b0000_1010_0000; repeat (10) @(posedge clk); rdport(v);
    if (v[7:4] !== 4'b1010) begin $display("FAIL buttons A + X: %b", v[7:4]); errs = errs + 1; end else $display("ok   buttons A + X: %b", v[7:4]);
    pad = 12'b0000_0101_0000; repeat (10) @(posedge clk); rdport(v);
    if (v[7:4] !== 4'b0101) begin $display("FAIL buttons B + Y: %b", v[7:4]); errs = errs + 1; end else $display("ok   buttons B + Y: %b", v[7:4]);
    pad = 0; dev = 2'd2; repeat (10) @(posedge clk); axes("no pad (a mouse)", -1, -1); rdport(v);
    if (v[7:4] !== 4'hF) begin $display("FAIL no pad: buttons %b", v[7:4]); errs = errs + 1; end
    dev = 2'd3; repeat (10) @(posedge clk);
    expect_keys("d-pad / A-Y in joystick mode: no keys", 0, 0);
    // ---- joystick-mode keys
    pad = 12'b0000_0000_0001; expect_keys("Start -> Enter make", 1, 64'h5A);
    pad = 0;                  expect_keys("Start release -> Enter break", 2, 64'hF05A);
    pad = 12'b0000_0000_0010; expect_keys("Select press: nothing yet", 0, 0);
    pad = 0;                  expect_keys("Select release -> Esc make + break", 3, 64'h76F076);
    pad = 12'b0000_0000_1000; expect_keys("L -> PgUp make", 2, 64'hE07D);
    pad = 0;                  expect_keys("L release -> PgUp break", 3, 64'hE0F07D);
    pad = 12'b0000_0000_0100; expect_keys("R -> PgDn make", 2, 64'hE07A);
    pad = 0;                  expect_keys("R release", 3, 64'hE0F07A);
    // ---- toggle to keyboard mode: Select held, Start pressed - no keys
    pad = 12'b0000_0000_0010; expect_keys("Select held", 0, 0);
    pad = 12'b0000_0000_0011; expect_keys("+ Start: toggle, no Enter", 0, 0);
    pad = 12'b0000_0000_0010; expect_keys("Start released", 0, 0);
    pad = 0;                  expect_keys("Select released after a toggle: no Esc", 0, 0);
    if (!kbmode) begin $display("FAIL not in keyboard mode"); errs = errs + 1; end
    axes("keyboard mode: game port shows no joystick", -1, -1);
    pad = 12'b1000_0000_0000; expect_keys("left -> arrow make", 2, 64'hE06B);
    pad = 12'b1000_1000_0000; expect_keys("+ A -> Z make", 1, 64'h1A);
    pad = 0;                  expect_keys("release both", 5, 64'h00F01AE0F06B);   // (slot order: Z first, then left)
    pad = 12'b0000_0000_1000; expect_keys("L -> D", 1, 64'h23);
    pad = 12'b0000_0000_0100; expect_keys("L up, R down -> D break, C make", 3, 64'hF02321);
    pad = 12'b0000_0011_0000; expect_keys("R up, X + Y -> A, S, C break", 4, 64'h1C1BF021);
    pad = 0;                  expect_keys("release", 4, 64'hF01CF01B);
    // ---- back to joystick mode with a d-pad direction held: its arrow is released
    pad = 12'b0010_0000_0000; expect_keys("up held -> up arrow", 2, 64'hE075);
    pad = 12'b0010_0000_0010; expect_keys("+ Select", 0, 0);
    pad = 12'b0010_0000_0011; expect_keys("+ Start: toggle -> up arrow break", 3, 64'hE0F075);
    pad = 0;                  expect_keys("release all", 0, 0);
    if (kbmode) begin $display("FAIL still in keyboard mode"); errs = errs + 1; end
    if (errs == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d)", errs);
    $finish;
end
endmodule
