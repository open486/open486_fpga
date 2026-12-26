// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's real-time clock and CMOS RAM (MC146818): ports 70h (index) / 71h (data), IRQ 8.
//
// The 128 bytes - the clock's fields (00h-09h, century 32h) included - are one RAM. Once a second an update sequence
// steps through the fields with one shared incrementer (BCD or binary, 12 / 24 hour, days per month, leap years by
// year mod 4), then compares the alarm (don't-care: bits 7:6 = 11); UIP (A bit 7) is up from 244 us before it until it
// is done. Registers: A { UIP, divider (11x: held; 010: running), rate }, B { SET (no updates; clears UIE), PIE,
// AIE, UIE, SQWE, DM, 24/12, DSE (not done) }, C { IRQF, PF, AF, UF } (cleared by reading it), D { VRT }.
// Periodic interrupt: rate 1-15 from the 32.768 kHz time base (CLK_HZ divided exactly on average).
// mgmt: boot_config's CMOS image (addresses 00h-7Fh; the rest ignored) - written at power-up only (pc_peripherals).
// Register reads: rd is the first cycle of a read; rdata is valid from the next cycle on.
module rtc146818 #(
    parameter CLK_HZ = 50_000_000
)(
    input               clk,
    input               rst_n,                  // (pc_peripherals keeps it released after the first configuration)
    input               a0,                     // 70h / 71h
    input               wr,
    input               rd,
    input       [7:0]   wdata,
    output reg  [7:0]   rdata,
    output              irq,
    input       [7:0]   mgmt_address,
    input               mgmt_write,
    input       [31:0]  mgmt_writedata
);

// ---------------------------------------------------------------- 32.768 kHz time base, divider chain
localparam [31:0] F = 32768;
reg signed [28:0] acc;                          // (-CLK_HZ .. F: one adder; its sign says a tick is due)
reg        tick;
always @(posedge clk) begin
    if (!rst_n) begin acc <= 29'sd0; tick <= 1'b0; end
    else begin acc <= acc + (acc[28] ? $signed(F[28:0]) : $signed(F[28:0] - CLK_HZ[28:0])); tick <= !acc[28]; end
end

reg  [7:0] ram [0:127];                         // CMOS (00h-09h, 32h: the clock; 0Ah-0Dh are the registers below)
reg  [6:0] idx;
reg  [3:0] rate;
reg  [2:0] dv;
reg  [7:0] regb;
reg        pf, af, uf;
reg [14:0] div;                                 // 32.768 kHz ticks within the second
reg        uip;
wire       run = dv == 3'b010;
wire       set = regb[7];
wire       bin = regb[2], h24 = regb[1];

assign irq = (pf && regb[6]) || (af && regb[5]) || (uf && regb[4]);

// ---------------------------------------------------------------- update sequence
// steps: read year, month (for the days of the month); then seconds, minutes, hours, day of week, date, month,
// year, century - each incremented while the one before wrapped; then the alarm compare
localparam E_IDLE = 4'd0, E_YR = 4'd1, E_MO = 4'd2, E_SEC = 4'd3, E_MIN = 4'd4, E_HR = 4'd5, E_DOW = 4'd6, E_DOM = 4'd7,
           E_MON = 4'd8, E_YEAR = 4'd9, E_CEN = 4'd10, E_AS = 4'd11, E_AM = 4'd12, E_AH = 4'd13, E_DONE = 4'd14;
reg  [3:0] es;
reg        carry;
reg  [7:0] yr, mo;
reg        amatch;
wire [6:0] ea = (es == E_YR || es == E_YEAR) ? 7'h09 : (es == E_MO || es == E_MON) ? 7'h08 :
                (es == E_SEC || es == E_AS) ? 7'h00 : (es == E_MIN || es == E_AM) ? 7'h02 :
                (es == E_HR || es == E_AH) ? 7'h04 : (es == E_DOW) ? 7'h06 : (es == E_DOM) ? 7'h07 : 7'h32;
wire [7:0] ev = ram[ea];
wire [6:0] alarm_a = (es == E_AS) ? 7'h01 : (es == E_AM) ? 7'h03 : 7'h05;
wire [7:0] alarm_v = ram[alarm_a];

// a value in the clock's encoding
function [7:0] enc(input [6:0] n, input b);
    reg [6:0] t, o;
    begin
        t = n / 7'd10; o = n % 7'd10;
        enc = b ? { 1'b0, n } : { t[3:0], o[3:0] };
    end
endfunction
// v + 1 in the clock's encoding (BCD: no carry out of a nibble other than at 9)
function [7:0] inc(input [7:0] v, input b);
    inc = (!b && v[3:0] == 4'd9) ? { v[7:4] + 4'd1, 4'd0 } : v + 8'd1;
endfunction
wire       leap = bin ? (yr[1:0] == 2'd0) : ((yr[4] == 1'b0 && yr[1:0] == 2'd0) || (yr[4] == 1'b1 && yr[1:0] == 2'd2));
wire [6:0] mo_n = bin ? mo[6:0] : ({ 3'd0, mo[7:4] } * 7'd10 + { 3'd0, mo[3:0] });
wire [6:0] dim  = (mo_n == 7'd2) ? (leap ? 7'd29 : 7'd28) :
                  (mo_n == 7'd4 || mo_n == 7'd6 || mo_n == 7'd9 || mo_n == 7'd11) ? 7'd30 : 7'd31;
// the field's last value and its first
reg  [7:0] last, first;
always @* begin
    first = 8'd0;
    case (es)
    E_SEC, E_MIN: last = enc(7'd59, bin);
    E_DOW: begin last = 8'd7; first = 8'd1; end
    E_DOM: begin last = enc(dim, bin); first = 8'd1; end
    E_MON: begin last = enc(7'd12, bin); first = 8'd1; end
    default: last = enc(7'd99, bin);                                    // year, century
    endcase
end
// hours: 24 h wrap at 23; 12 h: 11 -> 12 flips AM / PM (PM -> AM: a new day), 12 -> 1
wire [7:0] h12  = { 1'b0, ev[6:0] };
wire       h_w  = h24 ? (ev == enc(7'd23, bin)) : (h12 == enc(7'd11, bin) && ev[7]);
wire [7:0] e12  = enc(7'd12, bin);
wire [7:0] h12i = inc(h12, bin);
wire [7:0] h_nx = h24 ? (h_w ? 8'd0 : inc(ev, bin)) :
                  (h12 == e12) ? { ev[7], 7'd1 } :
                  (h12 == enc(7'd11, bin)) ? { !ev[7], e12[6:0] } : { ev[7], h12i[6:0] };
wire       f_w  = (es == E_HR) ? h_w : (ev == last);                    // this field wraps
wire [7:0] f_nx = (es == E_HR) ? h_nx : f_w ? first : inc(ev, bin);
wire       e_step = es >= E_SEC && es <= E_CEN;
wire       e_wr   = e_step && carry;

// ---------------------------------------------------------------- RAM write port: the CPU / boot_config, else the sequence
wire       c_wr   = wr && a0;
wire       m_wr   = mgmt_write && !mgmt_address[7];
wire       stall  = c_wr || m_wr;                                       // the sequence waits a clock
wire [6:0] w_a    = c_wr ? idx : m_wr ? mgmt_address[6:0] : ea;
wire [7:0] w_d    = c_wr ? wdata : m_wr ? mgmt_writedata[7:0] : f_nx;
always @(posedge clk) if (c_wr || m_wr || (e_wr && !stall)) ram[w_a] <= w_d;

wire [7:0] rega = { uip, dv, rate };

always @(posedge clk) begin
    if (!rst_n) begin
        idx <= 7'd0; rate <= 4'd6; dv <= 3'b010; regb <= 8'h02; pf <= 1'b0; af <= 1'b0; uf <= 1'b0;
        div <= 15'd0; uip <= 1'b0; es <= E_IDLE; carry <= 1'b0; yr <= 8'd0; mo <= 8'd1; amatch <= 1'b0; rdata <= 8'hFF;
    end else begin
        // ---- time base
        if (dv[2:1] == 2'b11) div <= 15'h4000;                         // held; the first update half a second on
        else if (tick && run) begin
            div <= div + 15'd1;
            if (div == 15'h7FF8 && !set) uip <= 1'b1;                   // 244 us before the update
            if (div == 15'h7FFF) begin
                if (!set) begin es <= E_YR; carry <= 1'b1; end
                else uip <= 1'b0;
            end
            // periodic: every 2^(rate-1) ticks (rates 1, 2 as 8, 9)
            if (rate != 4'd0 && ((div + 15'd1) & ((15'd1 << ((rate < 4'd3 ? rate + 4'd7 : rate) - 4'd1)) - 15'd1)) == 15'd0)
                pf <= 1'b1;
        end

        // ---- the update sequence
        if (es != E_IDLE && !stall) begin
            case (es)
            E_YR:  yr <= ev;
            E_MO:  mo <= ev;
            E_AS, E_AM, E_AH: amatch <= (es == E_AS || amatch) && (alarm_v[7:6] == 2'b11 || alarm_v == ev);
            default: ;
            endcase
            if (e_step) begin
                if (es == E_YEAR) yr <= f_nx;                           // (not needed after: kept tidy)
                carry <= carry && f_w;
            end
            if (es == E_DOW) carry <= carry;                            // day of week and date wrap from the hour
            es <= (es == E_AH) ? E_DONE : (es == E_DONE) ? E_IDLE : es + 4'd1;
            if (es == E_DONE) begin
                uf <= 1'b1; uip <= 1'b0;
                if (amatch) af <= 1'b1;
            end
        end

        // ---- ports
        if (wr && !a0) idx <= wdata[6:0];                               // (bit 7: NMI mask, not used)
        if (wr && a0) case (idx)
            7'h0A: begin dv <= wdata[6:4]; rate <= wdata[3:0]; end
            7'h0B: begin regb <= wdata[7] ? (wdata & 8'hEF) : wdata; if (wdata[7]) uip <= 1'b0; end
            default: ;
        endcase
        if (m_wr && mgmt_address[6:0] == 7'h0A) begin dv <= mgmt_writedata[6:4]; rate <= mgmt_writedata[3:0]; end
        if (m_wr && mgmt_address[6:0] == 7'h0B) regb <= mgmt_writedata[7:0];
        if (rd) begin
            rdata <= !a0 ? 8'hFF : (idx == 7'h0A) ? rega : (idx == 7'h0B) ? regb :
                     (idx == 7'h0C) ? { irq, pf, af, uf, 4'd0 } : (idx == 7'h0D) ? 8'h80 : ram[idx];
            if (a0 && idx == 7'h0C) begin pf <= 1'b0; af <= 1'b0; uf <= 1'b0; end
        end
    end
end

endmodule
