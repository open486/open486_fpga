// USB keyboard -> PS/2 keyboard byte stream.
//
// usb_ports routes the reports of a USB keyboard on either port here (usbclk domain): modifier
// bits plus up to four pressed keys (HID boot protocol). Each keyboard report crosses to
// clk with a toggle handshake (the report fields are captured in the USB domain and stay
// unchanged until the next report, >= 1 ms later). The translator diffs it against the
// previous report and emits scan code set 2 make / break sequences, one byte at a time,
// into ps2_device (out_* -> in_*):
//   modifiers that changed, then released keys (break), then newly pressed keys (make).
// Like a PS/2 keyboard, the last key pressed repeats (typematic) while held:
// first after REPEAT_DELAY_MS, then every REPEAT_RATE_MS. The 8042 translates set 2 to
// set 1 for the PC as usual.
module usb_keyboard #(
    parameter CLK_HZ          = 50_000_000,
    parameter REPEAT_DELAY_MS = 500,
    parameter REPEAT_RATE_MS  = 33
)(
    input               clk,
    input               rst_n,

    input               usbclk,         // 12 MHz
    input               usbrst_n,       // synchronous to usbclk
    input               u_rep,          // usbclk domain (usb_ports): a keyboard report, u_* valid while 1
    input               u_on,           // usbclk domain: a keyboard is attached (either port)
    input       [7:0]   u_mod, u_k1, u_k2, u_k3, u_k4,

    output reg          out_valid,
    output reg  [7:0]   out_data,
    input               out_ready,

    input       [11:0]  pad,            // usbclk domain (usb_ports): a gamepad's { left right up down A B X Y L R Select Start }
    output reg          pad_kbmode      // clk domain: 1 = the pad is a keyboard (gameport.v then shows no joystick)
);

// ---------------------------------------------------------------- report capture (usbclk)
reg [39:0] cap;                         // {mod, k1, k2, k3, k4}
reg        cap_tgl;
always @(posedge usbclk) begin
    if (!usbrst_n) begin
        cap <= 40'd0; cap_tgl <= 1'b0;
    end else if (u_rep) begin
        cap     <= { u_mod, u_k1, u_k2, u_k3, u_k4 };
        cap_tgl <= ~cap_tgl;
    end else if (!u_on && cap != 40'd0) begin
        cap     <= 40'd0;               // unplugged: release everything
        cap_tgl <= ~cap_tgl;
    end
end

// ---------------------------------------------------------------- crossing (clk)
reg [2:0]  tgl_s;
reg        new_rep;
reg [39:0] rep;
always @(posedge clk) begin
    tgl_s   <= { tgl_s[1:0], cap_tgl };
    new_rep <= tgl_s[2] ^ tgl_s[1];
    if (tgl_s[2] ^ tgl_s[1]) rep <= cap;    // cap stable since well before the toggle arrived
end

// ---------------------------------------------------------------- scan codes
// {special, extended, code}: special 1 = Print Screen / Pause (handled separately), code 0 = none
function [9:0] set2(input [7:0] u);
    case (u)
    8'h04: set2 = 10'h01C; 8'h05: set2 = 10'h032; 8'h06: set2 = 10'h021; 8'h07: set2 = 10'h023; // a b c d
    8'h08: set2 = 10'h024; 8'h09: set2 = 10'h02B; 8'h0A: set2 = 10'h034; 8'h0B: set2 = 10'h033; // e f g h
    8'h0C: set2 = 10'h043; 8'h0D: set2 = 10'h03B; 8'h0E: set2 = 10'h042; 8'h0F: set2 = 10'h04B; // i j k l
    8'h10: set2 = 10'h03A; 8'h11: set2 = 10'h031; 8'h12: set2 = 10'h044; 8'h13: set2 = 10'h04D; // m n o p
    8'h14: set2 = 10'h015; 8'h15: set2 = 10'h02D; 8'h16: set2 = 10'h01B; 8'h17: set2 = 10'h02C; // q r s t
    8'h18: set2 = 10'h03C; 8'h19: set2 = 10'h02A; 8'h1A: set2 = 10'h01D; 8'h1B: set2 = 10'h022; // u v w x
    8'h1C: set2 = 10'h035; 8'h1D: set2 = 10'h01A;                                               // y z
    8'h1E: set2 = 10'h016; 8'h1F: set2 = 10'h01E; 8'h20: set2 = 10'h026; 8'h21: set2 = 10'h025; // 1 2 3 4
    8'h22: set2 = 10'h02E; 8'h23: set2 = 10'h036; 8'h24: set2 = 10'h03D; 8'h25: set2 = 10'h03E; // 5 6 7 8
    8'h26: set2 = 10'h046; 8'h27: set2 = 10'h045;                                               // 9 0
    8'h28: set2 = 10'h05A; 8'h29: set2 = 10'h076; 8'h2A: set2 = 10'h066; 8'h2B: set2 = 10'h00D; // enter esc bksp tab
    8'h2C: set2 = 10'h029; 8'h2D: set2 = 10'h04E; 8'h2E: set2 = 10'h055; 8'h2F: set2 = 10'h054; // space - = [
    8'h30: set2 = 10'h05B; 8'h31: set2 = 10'h05D; 8'h32: set2 = 10'h05D; 8'h33: set2 = 10'h04C; // ] \ #(non-US) ;
    8'h34: set2 = 10'h052; 8'h35: set2 = 10'h00E; 8'h36: set2 = 10'h041; 8'h37: set2 = 10'h049; // ' ` , .
    8'h38: set2 = 10'h04A; 8'h39: set2 = 10'h058;                                               // / caps
    8'h3A: set2 = 10'h005; 8'h3B: set2 = 10'h006; 8'h3C: set2 = 10'h004; 8'h3D: set2 = 10'h00C; // F1-F4
    8'h3E: set2 = 10'h003; 8'h3F: set2 = 10'h00B; 8'h40: set2 = 10'h083; 8'h41: set2 = 10'h00A; // F5-F8
    8'h42: set2 = 10'h001; 8'h43: set2 = 10'h009; 8'h44: set2 = 10'h078; 8'h45: set2 = 10'h007; // F9-F12
    8'h46: set2 = 10'h27C; 8'h47: set2 = 10'h07E; 8'h48: set2 = 10'h277;                        // prtsc scroll pause
    8'h49: set2 = 10'h170; 8'h4A: set2 = 10'h16C; 8'h4B: set2 = 10'h17D; 8'h4C: set2 = 10'h171; // ins home pgup del
    8'h4D: set2 = 10'h169; 8'h4E: set2 = 10'h17A; 8'h4F: set2 = 10'h174; 8'h50: set2 = 10'h16B; // end pgdn right left
    8'h51: set2 = 10'h172; 8'h52: set2 = 10'h175;                                               // down up
    8'h53: set2 = 10'h077; 8'h54: set2 = 10'h14A; 8'h55: set2 = 10'h07C; 8'h56: set2 = 10'h07B; // numlk kp/ kp* kp-
    8'h57: set2 = 10'h079; 8'h58: set2 = 10'h15A; 8'h59: set2 = 10'h069; 8'h5A: set2 = 10'h072; // kp+ kpenter kp1 kp2
    8'h5B: set2 = 10'h07A; 8'h5C: set2 = 10'h06B; 8'h5D: set2 = 10'h073; 8'h5E: set2 = 10'h074; // kp3-kp6
    8'h5F: set2 = 10'h06C; 8'h60: set2 = 10'h075; 8'h61: set2 = 10'h07D; 8'h62: set2 = 10'h070; // kp7-kp9 kp0
    8'h63: set2 = 10'h071; 8'h64: set2 = 10'h061; 8'h65: set2 = 10'h12F;                        // kp. \(non-US) app
    default: set2 = 10'h000;
    endcase
endfunction

// modifier bit i: LCtrl LShift LAlt LGUI RCtrl RShift RAlt RGUI
function [9:0] mod2set2(input [2:0] i);
    case (i)
    3'd0: mod2set2 = 10'h014; 3'd1: mod2set2 = 10'h012; 3'd2: mod2set2 = 10'h011; 3'd3: mod2set2 = 10'h11F;
    3'd4: mod2set2 = 10'h114; 3'd5: mod2set2 = 10'h059; 3'd6: mod2set2 = 10'h111; default: mod2set2 = 10'h127;
    endcase
endfunction

// Byte sequence for one key event, up to 8 bytes: kept as a kind and the scan code, each byte generated when it is
// sent (seq_byte) - not as a 64-bit shift register (-~200 LUTs, 5 Dec 2026).
//   K_MK sc | K_BRK F0 sc | K_EMK E0 sc | K_EBRK E0 F0 sc | K_PSM E0 12 E0 7C | K_PSB E0 F0 7C E0 F0 12 |
//   K_PAU E1 14 77 E1 F0 14 F0 77
localparam [2:0] K_MK = 3'd0, K_BRK = 3'd1, K_EMK = 3'd2, K_EBRK = 3'd3, K_PSM = 3'd4, K_PSB = 3'd5, K_PAU = 3'd6;
reg [2:0]  seq_kind;
reg [7:0]  seq_sc;
reg [3:0]  seq_len;
task build(input [9:0] sc, input brk);
    begin
        seq_kind = K_MK; seq_sc = sc[7:0]; seq_len = 4'd0;
        if (sc[9] && sc[7:0] == 8'h7C) begin                        // Print Screen
            if (!brk) begin seq_kind = K_PSM; seq_len = 4'd4; end
            else      begin seq_kind = K_PSB; seq_len = 4'd6; end
        end else if (sc[9]) begin                                   // Pause: make only
            if (!brk) begin seq_kind = K_PAU; seq_len = 4'd8; end
        end else if (sc[7:0] != 8'h00) begin
            if (sc[8] && brk) begin seq_kind = K_EBRK; seq_len = 4'd3; end
            else if (sc[8])   begin seq_kind = K_EMK;  seq_len = 4'd2; end
            else if (brk)     begin seq_kind = K_BRK;  seq_len = 4'd2; end
            else              begin seq_kind = K_MK;   seq_len = 4'd1; end
        end
    end
endtask
function [7:0] seq_byte(input [2:0] kind, input [7:0] sc, input [2:0] pos);
    case (kind)
    K_BRK:   seq_byte = pos == 3'd0 ? 8'hF0 : sc;
    K_EMK:   seq_byte = pos == 3'd0 ? 8'hE0 : sc;
    K_EBRK:  seq_byte = pos == 3'd0 ? 8'hE0 : pos == 3'd1 ? 8'hF0 : sc;
    K_PSM:   case (pos[1:0]) 2'd0: seq_byte = 8'hE0; 2'd1: seq_byte = 8'h12; 2'd2: seq_byte = 8'hE0; default: seq_byte = 8'h7C; endcase
    K_PSB:   case (pos) 3'd0, 3'd3: seq_byte = 8'hE0; 3'd1, 3'd4: seq_byte = 8'hF0; 3'd2: seq_byte = 8'h7C; default: seq_byte = 8'h12; endcase
    K_PAU:   case (pos) 3'd0, 3'd3: seq_byte = 8'hE1; 3'd1, 3'd5: seq_byte = 8'h14; 3'd2, 3'd7: seq_byte = 8'h77; default: seq_byte = 8'hF0; endcase
    default: seq_byte = sc;
    endcase
endfunction

// ---------------------------------------------------------------- report diff
localparam integer DELAY_CYC = CLK_HZ / 1000 * REPEAT_DELAY_MS;
localparam integer RATE_CYC  = CLK_HZ / 1000 * REPEAT_RATE_MS;

reg [39:0] prev, cur;                   // {mod, k1..k4}
reg        pending;                     // a newer report waits in `rep`
reg        busy;                        // walking steps 0..15 over `cur`
reg [3:0]  step;
reg [2:0]  okind;                       // the sequence being sent (build): kind, scan code, next byte
reg [7:0]  osc;
reg [2:0]  opos;
reg [3:0]  olen;
reg [7:0]  rpt_key;                     // usage id that repeats (0 = none)
// ---------------------------------------------------------------- gamepad keys (usb_mouse's port)
// Two modes, toggled on the pad: hold Select, press Start (joystick mode after reset).
//   joystick mode: d-pad + A B X Y -> the game port (gameport.v); Start Enter, Select Esc, L PgUp, R PgDn
//   keyboard mode: everything is keys - d-pad arrows, X A, Y S, L D (top row), A Z, B X, R C (bottom row),
//                  Start Enter, Select Esc (for games with key setup, e.g. Mortal Kombat 2's six buttons)
// Select is a shift: its Esc goes out when it is released without Start having been pressed meanwhile (a
// make and then a break); Start pressed with Select held toggles the mode and sends nothing (Start is no Enter
// while Select is held - decided in the same cycle, so not even a first-cycle make leaks).
// The wanted state of each key slot (pk_vk) is diffed against what was sent (pk_prev); each change becomes one
// make / break sequence, sent only between keyboard reports (never inside one's sequence); no typematic.
// Each mode's L / R keys have their own slots, so a switch releases the old mode's keys and presses the new's.
reg [11:0] pk_s1, pk_s2;
always @(posedge clk) begin pk_s1 <= pad; pk_s2 <= pk_s1; end
wire p_l = pk_s2[11], p_r = pk_s2[10], p_u = pk_s2[9], p_d = pk_s2[8];
wire p_a = pk_s2[7], p_b = pk_s2[6], p_x = pk_s2[5], p_y = pk_s2[4], p_lb = pk_s2[3], p_rb = pk_s2[2];
wire p_sel = pk_s2[1], p_sta = pk_s2[0];
reg        p_sel_r, p_sta_r, sel_used, sta_mask, esc_req;
reg [13:0] pk_prev;
wire       km = pad_kbmode;
// slots: 0 Enter, 1 Esc, 2 PgUp, 3 PgDn, 4 Z, 5 X, 6 A, 7 S, 8 left, 9 right, 10 up, 11 down, 12 D, 13 C
wire [13:0] pk_vk = { km & p_rb, km & p_lb, km & p_d, km & p_u, km & p_r, km & p_l,
                      km & p_y, km & p_x, km & p_b, km & p_a, ~km & p_rb, ~km & p_lb, esc_req, p_sta & ~sta_mask & ~p_sel };
wire [13:0] pk_chg = pk_vk ^ pk_prev;
reg  [3:0]  pk_i;
integer     pki;
always @(*) begin pk_i = 4'd0; for (pki = 13; pki >= 0; pki = pki - 1) if (pk_chg[pki]) pk_i = pki[3:0]; end
function [7:0] pk_usage(input [3:0] i);
    case (i)
    4'd0: pk_usage = 8'h28; 4'd1: pk_usage = 8'h29; 4'd2: pk_usage = 8'h4B; 4'd3: pk_usage = 8'h4E;    // Enter Esc PgUp PgDn
    4'd4: pk_usage = 8'h1D; 4'd5: pk_usage = 8'h1B; 4'd6: pk_usage = 8'h04; 4'd7: pk_usage = 8'h16;    // Z X A S
    4'd8: pk_usage = 8'h50; 4'd9: pk_usage = 8'h4F; 4'd10: pk_usage = 8'h52; 4'd11: pk_usage = 8'h51;  // left right up down
    4'd12: pk_usage = 8'h07; default: pk_usage = 8'h06;                                                // D C
    endcase
endfunction
always @(posedge clk) begin
    if (!rst_n) begin
        pad_kbmode <= 1'b0; p_sel_r <= 1'b0; p_sta_r <= 1'b0; sel_used <= 1'b0; sta_mask <= 1'b0; esc_req <= 1'b0;
    end else begin
        p_sel_r <= p_sel; p_sta_r <= p_sta;
        if (p_sta && !p_sta_r && p_sel) begin pad_kbmode <= ~pad_kbmode; sel_used <= 1'b1; sta_mask <= 1'b1; end
        if (!p_sta) sta_mask <= 1'b0;
        if (!p_sel && p_sel_r) begin if (!sel_used) esc_req <= 1'b1; sel_used <= 1'b0; end
        if (esc_req && pk_prev[1]) esc_req <= 1'b0;          // its make went out: now the break
    end
end
reg [31:0] rpt_cnt;

function in_set(input [7:0] u, input [31:0] keys);
    in_set = (u != 8'h00) && (u == keys[31:24] || u == keys[23:16] || u == keys[15:8] || u == keys[7:0]);
endfunction

wire [7:0] cur_mod  = cur[39:32];
wire [7:0] prev_mod = prev[39:32];
wire [7:0] old_k    = prev[31 - 8*(step[1:0]) -: 8];
wire [7:0] new_k    = cur [31 - 8*(step[1:0]) -: 8];
wire [9:0] new_sc   = set2(new_k);
wire       rollover = (rep[31:24] == 8'h01);    // phantom state: too many keys, ignore

always @(posedge clk) begin
    if (!rst_n) begin
        prev <= 40'd0; cur <= 40'd0; pending <= 1'b0; busy <= 1'b0; step <= 4'd0;
        olen <= 4'd0; out_valid <= 1'b0; rpt_key <= 8'd0; rpt_cnt <= 32'd0; pk_prev <= 14'd0;
    end else begin
        if (new_rep && !rollover) pending <= 1'b1;

        // byte output: one byte at a time into ps2_device
        if (out_valid && out_ready) out_valid <= 1'b0;
        if (!out_valid && olen != 4'd0) begin
            out_valid <= 1'b1;
            out_data  <= seq_byte(okind, osc, opos);
            opos      <= opos + 3'd1;
            olen      <= olen - 4'd1;
        end

        if (olen == 4'd0 && !out_valid) begin
            if (busy) begin
                // one step per cycle; a step that produces bytes waits for them to drain
                if (step < 4'd8) begin
                    if (cur_mod[step[2:0]] != prev_mod[step[2:0]]) begin
                        build(mod2set2(step[2:0]), !cur_mod[step[2:0]]);
                        okind <= seq_kind; osc <= seq_sc; opos <= 3'd0; olen <= seq_len;
                    end
                end else if (step < 4'd12) begin
                    if (old_k != 8'h00 && !in_set(old_k, cur[31:0])) begin
                        build(set2(old_k), 1'b1);
                        okind <= seq_kind; osc <= seq_sc; opos <= 3'd0; olen <= seq_len;
                        if (old_k == rpt_key) rpt_key <= 8'd0;
                    end
                end else begin
                    if (new_k != 8'h00 && !in_set(new_k, prev[31:0])) begin
                        build(new_sc, 1'b0);
                        okind <= seq_kind; osc <= seq_sc; opos <= 3'd0; olen <= seq_len;
                        if (new_sc != 10'd0 && !new_sc[9]) begin
                            rpt_key <= new_k; rpt_cnt <= DELAY_CYC;
                        end
                    end
                end
                step <= step + 4'd1;
                if (step == 4'd15) begin busy <= 1'b0; prev <= cur; end
            end else if (pending) begin
                pending <= 1'b0;
                cur     <= rep;
                busy    <= 1'b1;
                step    <= 4'd0;
            end else if (pk_chg != 4'd0) begin
                build(set2(pk_usage(pk_i)), !pk_vk[pk_i]);
                okind <= seq_kind; osc <= seq_sc; opos <= 3'd0; olen <= seq_len;
                pk_prev[pk_i] <= pk_vk[pk_i];
            end else if (rpt_key != 8'd0) begin
                // typematic repeat of the last key pressed, while it is still held
                if (rpt_cnt != 32'd0) rpt_cnt <= rpt_cnt - 32'd1;
                else begin
                    build(set2(rpt_key), 1'b0);
                    okind <= seq_kind; osc <= seq_sc; opos <= 3'd0; olen <= seq_len;
                    rpt_cnt <= RATE_CYC;
                end
            end
        end
    end
end

endmodule
