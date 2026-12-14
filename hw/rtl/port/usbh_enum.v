// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// USB host device handling (one port, one low-speed HID device), on usbh_xact / usbh_line. Written from the
// USB 2.0 specification (ch. 9: device states, standard requests, descriptors; 7.1.7: reset, keep-alive,
// attach / detach) and HID 1.11 (class requests SET_IDLE / SET_PROTOCOL / SET_REPORT, boot devices).
//
// States (st, also in the diagnostics):
//   DET     nothing attached. D- pulled up for 100 ms: a low-speed device -> RST. D+ for 100 ms: full speed -> FS.
//   FS      a full-speed device: not supported (spec D1); waits for its detach.
//   RST     bus reset: SE0 for 20 ms, then RWAIT: 20 ms of keep-alives.
//   DEV8    GET_DESCRIPTOR(device, 8) at address 0.     ADDR / AWAIT  SET_ADDRESS(1), 10 ms.
//   CFG     GET_DESCRIPTOR(configuration, 255; the device sends its total length, ending with a short or empty
//           packet): the configuration value, the first HID interface (class 3), its first interrupt IN endpoint
//           and bInterval, walked descriptor by descriptor as the packets arrive.
//   SETCFG  SET_CONFIGURATION.   PROTO / IDLE  boot devices: SET_PROTOCOL(boot), SET_IDLE(0); a failure is ignored.
//   RUN     IN on the endpoint every bInterval ms (at least 8); good reports go out on rep. A keyboard's LEDs are
//           sent with SET_REPORT(output) (LEDS) when they change. No reply at all (not even a NAK) for 500 ms:
//           the device is gone or has reset itself -> RST (enumerated again, typ 0 meanwhile).
//   UNSUP   no usable HID interface (a hub, a full-speed-only device, another class): waits for its detach.
//   RETRY   a request failed (3 transmission errors, a STALL, 500 ms of NAKs): 500 ms, then RST.
// Detach: SE0 for more than 30 clocks (2.5 us) while we are not driving -> DET, from any state.
// Keep-alive: an EOP at each 1 ms frame start from RWAIT on (a low-speed device suspends after 3 ms without);
// transactions start only in the first ~85 % of a frame, so they never overlap it.
module usbh_enum #(
    parameter CLK_MS = 12000                    // clocks per ms (12 MHz)
)(
    input               clk,
    input               rst,
    input       [1:0]   line,                   // { D+, D- } (synchronised, usbh_line)
    input               oe,                     // we are driving the line
    input               line_busy,              // usbh_line sending
    output reg          eop_go,
    output              reset_drv,
    input       [2:0]   leds,                   // keyboard LEDs { scroll, caps, num } = HID LED report bits 2-0

    output reg          x_go,
    output reg  [1:0]   x_kind,
    output      [6:0]   x_addr,
    output reg  [3:0]   x_endp,
    output reg          x_tog,
    output reg  [3:0]   x_olen,
    input       [2:0]   x_oidx,
    output      [7:0]   x_obyte,
    input               x_done,
    input       [2:0]   x_res,
    input       [63:0]  x_rbuf,
    input       [3:0]   x_rlen,
    input               x_rtog,
    input               x_busy,

    output reg  [1:0]   typ,                    // 0 none, 1 keyboard, 2 mouse, 3 gamepad (in RUN only)
    output reg          rep,                    // a good report: x_rbuf / x_rlen
    output              attached,
    output              err,                    // UNSUP / RETRY / FS
    output      [13:0]  diag                    // { st, last result, transmission errors (wraps at 63) }
);

localparam RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2, RES_DATA = 3'd3, RES_TOUT = 3'd4, RES_ERR = 3'd5;
localparam K_SETUP = 2'd0, K_IN = 2'd1, K_OUT = 2'd2;
localparam [4:0] S_DET = 5'd0, S_FS = 5'd1, S_RST = 5'd2, S_RWAIT = 5'd3, S_DEV8 = 5'd4, S_ADDR = 5'd5,
                 S_AWAIT = 5'd6, S_CFG = 5'd8, S_SETCFG = 5'd9, S_PROTO = 5'd10, S_IDLE = 5'd11,
                 S_RUN = 5'd12, S_LEDS = 5'd13, S_UNSUP = 5'd14, S_RETRY = 5'd15;
localparam [2:0] C_SETUP = 3'd0, C_IN = 3'd1, C_OUT = 3'd2, C_SIN = 3'd3, C_SOUT = 3'd4, C_PARSE = 3'd5;

reg [4:0]  st;
reg [2:0]  cst;                 // control transfer stage
reg        xw;                  // a transaction is out, waiting for x_done
reg        nfr;                 // wait for the next frame before the next transaction (after a NAK)
reg [1:0]  tries;
reg [2:0]  pidx;                // C_PARSE: byte of x_rbuf
reg [9:0]  ms;                  // ms in this state (saturates)
reg [13:0] fcnt;
reg        ka_pend;
reg [5:0]  se0n;
reg [2:0]  lres;
reg [5:0]  nerr;
// descriptor results
reg [7:0]  cfgv;
reg [7:0]  left;                // bytes of the current descriptor still to come (0: the next byte starts one)
reg [3:0]  rel;                 // the current byte's place in its descriptor (saturates at 15)
reg        d_if, d_ep, d_cfg;   // the descriptor is an interface / an endpoint / the configuration
reg [7:0]  if_t;                // interface fields while walking
reg        cls3_t;
reg [1:0]  sub_t;                // subclass: 0, 1 (boot) or 2 (another)
reg        in_hid;              // inside the chosen HID interface
reg        hid_ok, ep_ok, ep_now;
reg [7:0]  ifn;
reg [1:0]  sub;                  // as sub_t
reg [1:0]  proto;                // boot protocol: 1 keyboard, 2 mouse, 0 another
reg        ep_in_t;              // endpoint fields while walking: IN, number
reg [3:0]  ep_n_t;
reg [3:0]  epn;
reg [7:0]  bint;
// RUN
reg        tog_in;
reg [7:0]  pms;                 // ms since the last poll
reg [9:0]  gms;                 // ms since the device last answered
reg [3:0]  led_sent;            // 8: not sent yet
reg [2:0]  led_cur;

assign attached  = st != S_DET;
assign err       = st == S_UNSUP || st == S_RETRY || st == S_FS;
assign diag      = { st, lres, nerr };
assign reset_drv = st == S_RST;
assign x_addr    = (st == S_DEV8 || st == S_ADDR) ? 7'd0 : 7'd1;

wire ls_j  = line == 2'b01;     // low-speed idle (D- pulled up)
wire fs_j  = line == 2'b10;
wire se0   = line == 2'b00;
wire tick  = fcnt == CLK_MS - 1;
wire slot  = fcnt < CLK_MS - CLK_MS / 7 && !ka_pend && !eop_go && !x_busy && !line_busy;
wire ctl_st = st == S_DEV8 || st == S_ADDR || st == S_CFG || st == S_SETCFG || st == S_PROTO ||
              st == S_IDLE || st == S_LEDS;

// the request's 8 SETUP bytes: a table on { st[3:0], byte }, plus wValue = cfgv (SETCFG) and wIndex = ifn
reg [7:0] rom;
always @* begin
    case ({ st[3:0], x_oidx })
    7'h20: rom = 8'h80;
    7'h21: rom = 8'h06;
    7'h23: rom = 8'h01;
    7'h26: rom = 8'h08;
    7'h29: rom = 8'h05;
    7'h2A: rom = 8'h01;
    7'h40: rom = 8'h80;
    7'h41: rom = 8'h06;
    7'h43: rom = 8'h02;
    7'h46: rom = 8'hFF;
    7'h49: rom = 8'h09;
    7'h50: rom = 8'h21;
    7'h51: rom = 8'h0B;
    7'h58: rom = 8'h21;
    7'h59: rom = 8'h0A;
    7'h68: rom = 8'h21;
    7'h69: rom = 8'h09;
    7'h6B: rom = 8'h02;
    7'h6E: rom = 8'h01;
    default: rom = 8'h00;
    endcase
end
wire [7:0] sb = (x_oidx == 3'd2 && st == S_SETCFG) ? cfgv :
                (x_oidx == 3'd4 && (st == S_PROTO || st == S_IDLE || st == S_LEDS)) ? ifn : rom;
assign x_obyte = cst == C_OUT ? { 5'd0, led_cur } : sb;
wire       din  = st == S_DEV8 || st == S_CFG;             // an IN data stage
wire       dout = st == S_LEDS;

// descriptor walk: one byte of x_rbuf per clock
wire [7:0] pb   = x_rbuf[8 * pidx +: 8];

task go_st(input [4:0] s); begin st <= s; ms <= 10'd0; cst <= C_SETUP; tries <= 2'd0; xw <= 1'b0; nfr <= 1'b0; end endtask
task xgo(input [1:0] kd, input [3:0] ep, input tg, input [3:0] ol);
    begin x_go <= 1'b1; x_kind <= kd; x_endp <= ep; x_tog <= tg; x_olen <= ol; xw <= 1'b1; end
endtask
// a control request finished (ok) or failed
task ctl_end(input ok);
    begin
        case (st)
        S_DEV8:   go_st(ok ? S_ADDR : S_RETRY);
        S_ADDR:   go_st(ok ? S_AWAIT : S_RETRY);
        S_CFG:    if (!ok) go_st(S_RETRY);
                  else if (!hid_ok || !ep_ok || (sub == 2'd1 && proto == 2'd0) || sub == 2'd2) go_st(S_UNSUP);
                  else go_st(S_SETCFG);
        S_SETCFG: go_st(!ok ? S_RETRY : sub == 2'd1 ? S_PROTO : S_RUN);
        S_PROTO:  go_st(S_IDLE);                // optional requests: a failure (often a STALL) is ignored
        S_IDLE:   go_st(S_RUN);
        default:  begin go_st(S_RUN); if (ok) led_sent <= { 1'b0, led_cur }; end   // LEDS
        endcase
    end
endtask

always @(posedge clk) begin
    x_go <= 1'b0; eop_go <= 1'b0; rep <= 1'b0;
    if (rst) begin
        st <= S_DET; ms <= 10'd0; fcnt <= 14'd0; ka_pend <= 1'b0; se0n <= 6'd0; typ <= 2'd0; xw <= 1'b0;
        lres <= 3'd0; nerr <= 6'd0; cst <= C_SETUP;
    end else begin
        // ---- frame timer, keep-alive
        fcnt <= tick ? 14'd0 : fcnt + 14'd1;
        if (tick && ms != 10'h3FF) ms <= ms + 10'd1;
        if (tick && st >= S_RWAIT && st != S_UNSUP && st != S_RETRY) ka_pend <= 1'b1;
        if (ka_pend && !x_busy && !line_busy && !eop_go) begin ka_pend <= 1'b0; eop_go <= 1'b1; end
        if (tick) nfr <= 1'b0;                  // after a NAK: the next try in the next frame

        // ---- detach: SE0 while we are not driving
        se0n <= (se0 && !oe && !line_busy) ? (se0n == 6'd63 ? se0n : se0n + 6'd1) : 6'd0;

        if (x_done) begin
            xw <= 1'b0; lres <= x_res;
            if (x_res == RES_TOUT || x_res == RES_ERR) nerr <= nerr + 6'd1;
        end

        if (st != S_DET && st != S_RST && se0n == 6'd30) begin
            go_st(S_DET); typ <= 2'd0; ka_pend <= 1'b0;
        end else case (st)
        S_DET: begin
            typ <= 2'd0;
            if (!ls_j && !fs_j) ms <= 10'd0;
            if (ms == 10'd100) go_st(ls_j ? S_RST : S_FS);
        end
        S_FS, S_UNSUP: ;
        S_RST:   begin typ <= 2'd0; if (ms == 10'd20) go_st(S_RWAIT); end
        S_RWAIT: if (ms == 10'd20) begin go_st(S_DEV8); hid_ok <= 1'b0; ep_ok <= 1'b0; end
        S_AWAIT: if (ms == 10'd10) go_st(S_CFG);
        S_RETRY: if (ms == 10'd500) go_st(S_RST);
        S_RUN: begin
            if (tick) begin
                if (pms != 8'hFF) pms <= pms + 8'd1;
                if (gms != 10'h3FF) gms <= gms + 10'd1;
            end
            if (gms >= 10'd500) go_st(S_RST);
            else if (xw && x_done) begin
                if (x_res == RES_DATA || x_res == RES_NAK) gms <= 10'd0;
                if (x_res == RES_DATA && x_rtog == tog_in) begin tog_in <= ~tog_in; rep <= 1'b1; end
                if (typ == 2'd1 && { 1'b0, leds } != led_sent) begin led_cur <= leds; go_st(S_LEDS); end
            end else if (!xw && slot && pms >= (bint < 8'd8 ? 8'd8 : bint)) begin
                pms <= 8'd0; xgo(K_IN, epn, 1'b0, 4'd0);
            end
        end
        default: ;
        endcase

        // ---- control transfers (DEV8 .. IDLE, LEDS)
        if (ctl_st && se0n != 6'd30) begin
            if (ms == 10'd500) ctl_end(1'b0);          // 500 ms: give up
            else if (cst == C_PARSE) begin
                // CFG: the descriptor walk (DEV8's bytes are not needed)
                if (st == S_CFG) begin
                    if (left == 8'd0) begin                 // a descriptor's first byte: its length
                        left <= (pb == 8'd0) ? 8'd0 : pb - 8'd1; rel <= 4'd1; d_if <= 1'b0; d_ep <= 1'b0; d_cfg <= 1'b0;
                    end else begin
                        left <= left - 8'd1; rel <= (rel == 4'd15) ? rel : rel + 4'd1;
                        if (rel == 4'd1) begin d_if <= pb == 8'h04; d_ep <= pb == 8'h05; d_cfg <= pb == 8'h02; end
                        if (d_cfg && rel == 4'd5) cfgv <= pb;
                        if (d_if) begin
                            if (rel == 4'd2) if_t <= pb;
                            if (rel == 4'd5) cls3_t <= pb == 8'h03;
                            if (rel == 4'd6) sub_t <= pb == 8'd0 ? 2'd0 : pb == 8'd1 ? 2'd1 : 2'd2;
                            if (rel == 4'd7) begin
                                in_hid <= !hid_ok && cls3_t;
                                if (!hid_ok && cls3_t) begin hid_ok <= 1'b1; ifn <= if_t; sub <= sub_t; proto <= (pb == 8'd1 || pb == 8'd2) ? pb[1:0] : 2'd0; end
                            end
                        end
                        if (d_ep) begin
                            if (rel == 4'd2) begin ep_in_t <= pb[7]; ep_n_t <= pb[3:0]; end
                            if (rel == 4'd3 && in_hid && !ep_ok && ep_in_t && pb[1:0] == 2'b11) begin
                                ep_ok <= 1'b1; ep_now <= 1'b1; epn <= ep_n_t;
                            end
                            if (rel == 4'd6 && ep_now) begin bint <= pb; ep_now <= 1'b0; end
                        end
                    end
                end
                pidx <= pidx + 3'd1;
                if ({ 1'b0, pidx } + 4'd1 >= x_rlen) begin
                    cst <= (x_rlen < 4'd8 || st == S_DEV8) ? C_SOUT : C_IN;     // a short packet ends the data
                    x_tog <= ~x_tog;
                end
            end else if (xw && x_done) begin
                if (x_res == RES_STALL) ctl_end(1'b0);
                else if (x_res == RES_TOUT || x_res == RES_ERR) begin
                    if (tries == 2'd2) ctl_end(1'b0); else tries <= tries + 2'd1;
                end else if (x_res == RES_NAK) nfr <= 1'b1;
                else case (cst)
                C_SETUP: if (x_res == RES_ACK) begin
                    tries <= 2'd0;
                    cst <= din ? C_IN : dout ? C_OUT : C_SIN; x_tog <= 1'b1;
                    if (st == S_CFG) begin left <= 8'd0; in_hid <= 1'b0; ep_now <= 1'b0; bint <= 8'd10; end
                end
                C_IN: if (x_res == RES_DATA && x_rtog == x_tog) begin
                    tries <= 2'd0;
                    if (x_rlen == 4'd0) begin cst <= C_SOUT; x_tog <= ~x_tog; end
                    else begin cst <= C_PARSE; pidx <= 3'd0; end
                end
                C_OUT:  if (x_res == RES_ACK) begin tries <= 2'd0; cst <= C_SIN; x_tog <= 1'b1; end
                C_SIN:  if (x_res == RES_DATA) ctl_end(1'b1);
                C_SOUT: if (x_res == RES_ACK) ctl_end(1'b1);
                default: ;
                endcase
            end else if (!xw && slot && !nfr) begin
                case (cst)
                C_SETUP: xgo(K_SETUP, 4'd0, 1'b0, 4'd8);
                C_IN:    xgo(K_IN, 4'd0, x_tog, 4'd0);
                C_OUT:   xgo(K_OUT, 4'd0, 1'b1, 4'd1);
                C_SIN:   xgo(K_IN, 4'd0, 1'b1, 4'd0);
                C_SOUT:  xgo(K_OUT, 4'd0, 1'b1, 4'd0);
                default: ;
                endcase
            end
        end

        // ---- entering RUN: the device type, toggles, LEDs unknown
        if (st != S_RUN && st != S_LEDS) begin tog_in <= 1'b0; pms <= 8'hFF; gms <= 10'd0; led_sent <= 4'h8; end
        if (st == S_RUN || st == S_LEDS)
            typ <= sub == 2'd0 ? 2'd3 : proto == 2'd1 ? 2'd1 : 2'd2;
        else typ <= 2'd0;
        if (st == S_LEDS && tick && gms != 10'h3FF) gms <= gms + 10'd1;
    end
end

endmodule
