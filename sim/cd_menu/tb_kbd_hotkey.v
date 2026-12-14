// The CD-ROM menu's hotkey filter (hw/rtl/port/kbd_hotkey.v): set 2 bytes in, the bytes the PC gets out (taken with a
// jittery ready, as ps2_device's FIFO), the menu's events. Checks: keys pass unchanged while the menu is closed
// (plain, E0, F0, Ctrl+Alt+Del, Print Screen, Pause); Ctrl+Alt+Scroll Lock opens it, its 7E is not passed and the
// held modifiers' breaks are (left / right, Shift, in a fixed order; E0 12 of Print Screen is no Shift; a Pause's 14 is no
// Ctrl); Ctrl or Alt alone + Scroll Lock pass; nothing passes while open, makes become events (breaks do not); after
// `close` the closing key (its typematic makes and its break) is swallowed and other keys pass again; back-pressure.
// Prints "FAIL ..." lines and "tb_kbd_hotkey: PASS" or "tb_kbd_hotkey: FAIL (n)".
`timescale 1ns/1ps
module tb;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg        in_valid = 0;
reg  [7:0] in_data = 0;
wire       in_ready, out_valid, open, kev;
wire [7:0] out_data;
wire [8:0] kcode;
reg        out_ready = 1, close = 0;
kbd_hotkey dut (.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
    .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready), .open(open), .close(close), .kev(kev), .kcode(kcode));

integer errors = 0, seed = 7;
reg [7:0] outq [0:255];
integer   on = 0;
reg [8:0] evq [0:63];
integer   en = 0;
reg       jitter = 1;
always @(posedge clk) begin
    if (out_valid && out_ready) begin outq[on] = out_data; on = on + 1; end
    if (kev) begin evq[en] = kcode; en = en + 1; end
    out_ready <= jitter ? ($random(seed) & 3) != 0 : out_ready;
end

task put(input [7:0] b);
    begin
        @(negedge clk); in_valid = 1; in_data = b;
        @(posedge clk); while (!in_ready) @(posedge clk);
        @(negedge clk); in_valid = 0;
    end
endtask
task settle; repeat (60) @(posedge clk); endtask
task clear; begin settle; on = 0; en = 0; end endtask
// the bytes out since `clear`, as hex text, against the expected
reg [8*200:1] got;
integer k;
task expect_out(input [8*200:1] want, input [8*40:1] what);
    begin
        settle;
        got = "";
        for (k = 0; k < on; k = k + 1)
            if (k == 0) $sformat(got, "%02X", outq[k]); else $sformat(got, "%0s %02X", got, outq[k]);
        if (got != want) begin errors = errors + 1; $display("FAIL %0s: out \"%0s\", want \"%0s\"", what, got, want); end
    end
endtask
task expect_ev(input integer n, input [8:0] c0, input [8:0] c1, input [8*40:1] what);
    begin
        settle;
        if (en != n || (n > 0 && evq[0] != c0) || (n > 1 && evq[1] != c1)) begin
            errors = errors + 1;
            $display("FAIL %0s: %0d events (%03X %03X), want %0d (%03X %03X)", what, en, evq[0], evq[1], n, c0, c1);
        end
    end
endtask
task expect_open(input o, input [8*40:1] what);
    if (open !== o) begin errors = errors + 1; $display("FAIL %0s: open = %b", what, open); end
endtask
task do_close; begin @(negedge clk); close = 1; @(negedge clk); close = 0; end endtask

initial begin
    repeat (5) @(posedge clk); rst_n = 1; repeat (5) @(posedge clk);

    // ---- closed: everything passes
    clear; put(8'h1C); put(8'hF0); put(8'h1C); put(8'hE0); put(8'h75); put(8'hE0); put(8'hF0); put(8'h75);
    expect_out("1c f0 1c e0 75 e0 f0 75", "plain / extended keys"); expect_open(0, "plain keys");
    clear; put(8'h14); put(8'h11); put(8'hE0); put(8'h71); put(8'hE0); put(8'hF0); put(8'h71); put(8'hF0); put(8'h11); put(8'hF0); put(8'h14);
    expect_out("14 11 e0 71 e0 f0 71 f0 11 f0 14", "Ctrl+Alt+Del"); expect_open(0, "Ctrl+Alt+Del");
    clear; put(8'h14); put(8'h7E); put(8'hF0); put(8'h7E); put(8'hF0); put(8'h14);
    expect_out("14 7e f0 7e f0 14", "Ctrl+Scroll Lock"); expect_open(0, "Ctrl+Scroll Lock");
    clear; put(8'h11); put(8'h7E); put(8'hF0); put(8'h7E); put(8'hF0); put(8'h11);
    expect_out("11 7e f0 7e f0 11", "Alt+Scroll Lock"); expect_open(0, "Alt+Scroll Lock");
    clear; put(8'h14); put(8'h11); put(8'hF0); put(8'h14); put(8'h7E); put(8'hF0); put(8'h7E); put(8'hF0); put(8'h11);
    expect_out("14 11 f0 14 7e f0 7e f0 11", "Ctrl released, then Alt+Scroll Lock"); expect_open(0, "Ctrl released");
    // a Pause's first half alone: its 14 is no Ctrl make
    clear; put(8'hE1); put(8'h14); put(8'h77); put(8'h11); put(8'h7E); put(8'hF0); put(8'h7E); put(8'hF0); put(8'h11);
    expect_out("e1 14 77 11 7e f0 7e f0 11", "Pause's 14 + Alt+Scroll Lock"); expect_open(0, "Pause");
    clear; put(8'hE1); put(8'h14); put(8'h77); put(8'hE1); put(8'hF0); put(8'h14); put(8'hF0); put(8'h77);
    expect_out("e1 14 77 e1 f0 14 f0 77", "Pause");

    // ---- Ctrl+Alt+Scroll Lock (left keys): the breaks, then the menu has the keys
    clear; put(8'h14); put(8'h11); put(8'h7E);
    expect_out("14 11 f0 14 f0 11", "open: left Ctrl / Alt breaks"); expect_open(1, "open");
    clear; put(8'hF0); put(8'h7E); put(8'hE0); put(8'h72); put(8'hE0); put(8'hF0); put(8'h72); put(8'hF0); put(8'h11);
    put(8'hF0); put(8'h14); put(8'h1C); put(8'hF0); put(8'h1C);
    expect_out("", "open: nothing to the PC"); expect_ev(2, 9'h172, 9'h01C, "open: Down, a");
    // Enter closes; its typematic and its break are swallowed, the next key passes
    clear; put(8'h5A); expect_ev(1, 9'h05A, 0, "Enter"); do_close; expect_open(0, "closed");
    put(8'h5A); put(8'h5A); put(8'hF0); put(8'h5A); put(8'h1C); put(8'hF0); put(8'h1C); put(8'h5A); put(8'hF0); put(8'h5A);
    expect_out("1c f0 1c 5a f0 5a", "after close: Enter swallowed until released");

    // ---- right Ctrl + right Alt (AltGr) + left Shift, after Print Screen (E0 12 is not Shift)
    clear; put(8'hE0); put(8'h12); put(8'hE0); put(8'h7C); put(8'hE0); put(8'hF0); put(8'h7C); put(8'hE0); put(8'hF0); put(8'h12);
    expect_out("e0 12 e0 7c e0 f0 7c e0 f0 12", "Print Screen");
    clear; put(8'h12); put(8'hE0); put(8'h12); put(8'hE0); put(8'h14); put(8'hE0); put(8'h11); put(8'h7E);
    expect_out("12 e0 12 e0 14 e0 11 e0 f0 14 f0 12 e0 f0 11", "open: right Ctrl / Shift / AltGr breaks"); expect_open(1, "open 2");
    clear; put(8'h76); expect_ev(1, 9'h076, 0, "Esc"); do_close;
    put(8'hF0); put(8'h76); put(8'hF0); put(8'h12); put(8'hE0); put(8'hF0); put(8'h11);
    expect_out("f0 12 e0 f0 11", "after Esc: the other releases pass");

    // ---- back-pressure: the PC's FIFO full for a while
    jitter = 0; out_ready = 0;
    clear;
    fork
        begin put(8'h14); put(8'h11); put(8'h7E); put(8'h76); end
        begin repeat (200) @(posedge clk); out_ready = 1; end
    join
    jitter = 1;
    expect_out("14 11 f0 14 f0 11", "back-pressure"); expect_ev(1, 9'h076, 0, "back-pressure: Esc");
    do_close;

    if (errors == 0) $display("tb_kbd_hotkey: PASS"); else $display("tb_kbd_hotkey: FAIL (%0d)", errors);
    $finish;
end
initial begin #2000000; $display("tb_kbd_hotkey: FAIL (timeout)"); $finish; end
endmodule
