// OPL3 (Yamaha YMF262) compatible FM synthesizer, our own implementation, for sb16.v.
//
// Register interface as on the chip: wr with a = { A1, A0 }: A0 = 0 writes the index
// register (A1 selects register array 0 or 1), A0 = 1 writes the data register. status:
// the timer flags (bit 7 any, bit 6 timer 1, bit 5 timer 2; bits 2:1 = 0 as on an OPL3).
//
// Sound: 18 channels / 36 operators, OPL2 mode and OPL3 mode (NEW, 0x105 bit 0):
// waveforms (4, or 8 with NEW), F-number / block / MULT phase generator, ADSR envelopes
// with KSR, KSL, TL and EG type, tremolo / vibrato LFOs with the depth bits of 0xBD,
// feedback, FM / AM connections, 4-operator connections (0x104), stereo output bits
// (0xC0 bits 4 / 5; without NEW both sides), rhythm mode with the noise generator.
// Not implemented: CSM mode, the 4-channel outputs (0xC0 bits 6 / 7).
//
// One sample per tick (49,716 Hz: the chip's 14.318 MHz / 288). The operators are
// computed one after another, 14 clocks each (~510 clocks per sample), with the register
// file, the operator state and the log-sine / exponent tables in block RAM. The arithmetic
// follows the chip as decapped and described by Nuked-OPL3, used as the test oracle in
// sim/opl3: the output matches it sample for sample, including the chip's timing quirk
// (the left mix is taken after operator 14, the right one after operator 32 and output one
// sample later).
module opl3 #(
    parameter CLK_HZ   = 50_000_000,
    parameter OPL2_WSE = 0,         // 1: honour the OPL2 waveform-select enable (0x01 bit 5)
    // 1: starting timer 1 through bank 0 (reg 4 bit 0 - the AdLib detection every AdLib-era
    // program runs first) clears NEW: back to OPL2 mode. Not a YMF262 behaviour: Windows' FM
    // driver leaves the chip in OPL3 mode, "Restart in MS-DOS mode" does not reset the card,
    // and OPL2 programs (which never write 0x105) would then play into channels whose
    // left / right outputs are off. Windows' driver detects the chip only before setting NEW.
    parameter ADLIB_RESET = 0
                                    //    while NEW = 0. The YMF262 ignores it (all waveforms
                                    //    selectable), so the default is 0.
) (
    input                   clk,
    input                   rst_n,

    input                   wr,
    input       [1:0]       a,
    input       [7:0]       din,
    output      [7:0]       status,

    input                   tick,       // compute the next sample (ignored while busy)
    output reg signed [15:0] out_l,
    output reg signed [15:0] out_r,
    output reg              out_valid   // one clock: out_l / out_r hold a new sample
);

// ---------------------------------------------------------------- operator / channel numbering
// Operator s = 0..35 (18 per register array). In each array, operators 0..5 belong to
// channels 0..2, 6..11 to 3..5, 12..17 to 6..8; within a group of six the first three are
// the channels' first operators (op1), the next three their second ones (op2). Register
// offset (0x20 + off etc.): off = 8 * group + position.
function [10:0] sdec(input [5:0] s);            // { bank, op, cl[3:0], off[4:0] }
    reg       bank, op;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [5:0] t;                                // (bit 5 always 0)
    /* verilator lint_on UNUSEDSIGNAL */
    reg [4:0] l;
    reg [1:0] g;
    reg [2:0] w;
    reg [3:0] cl;
    reg [4:0] off;
    begin
        bank = s >= 6'd18;
        t    = bank ? s - 6'd18 : s;
        l    = t[4:0];
        g    = (l >= 5'd12) ? 2'd2 : (l >= 5'd6) ? 2'd1 : 2'd0;
        w    = l[2:0] - { g[0], 2'b00 } - { g, 1'b0 };   // l - 6 g (mod 8)
        op   = w >= 3'd3;
        cl   = { 2'd0, g } + { 1'b0, g, 1'b0 } + { 2'd0, op ? w[1:0] - 2'd3 : w[1:0] };
        off  = { g, 3'd0 } + { 2'd0, w };
        sdec = { bank, op, cl, off };
    end
endfunction

// ---------------------------------------------------------------- tables
// kslrom: key-scale level per F-number top bits; mt: frequency multiplier x 2 (MULT)
function [6:0] kslrom(input [3:0] i);
    case (i)
        4'd0: kslrom = 7'd0;   4'd1: kslrom = 7'd32;  4'd2: kslrom = 7'd40;  4'd3: kslrom = 7'd45;
        4'd4: kslrom = 7'd48;  4'd5: kslrom = 7'd51;  4'd6: kslrom = 7'd53;  4'd7: kslrom = 7'd55;
        4'd8: kslrom = 7'd56;  4'd9: kslrom = 7'd58;  4'd10: kslrom = 7'd59; 4'd11: kslrom = 7'd60;
        4'd12: kslrom = 7'd61; 4'd13: kslrom = 7'd62; 4'd14: kslrom = 7'd63; default: kslrom = 7'd64;
    endcase
endfunction
function [3:0] mhalf(input [3:0] m);            // MULT factor for m >= 1 (m = 0: 1/2)
    case (m)
        4'd11: mhalf = 4'd10;
        4'd13: mhalf = 4'd12;
        4'd14, 4'd15: mhalf = 4'd15;
        default: mhalf = m;
    endcase
endfunction

// ---------------------------------------------------------------- register interface
reg  [7:0]  idx;
reg         bank_w;                             // index written with A1 = 1
reg  [5:0]  con4;                               // 0x104: 4-operator pairs
reg         newm;                               // 0x105 bit 0: OPL3 mode
reg         nts;                                // 0x08 bit 6
reg         wse;                                // 0x01 bit 5
reg  [7:0]  bd;                                 // 0xBD: AM / VIB depth, rhythm
reg  [17:0] keyn;                               // key-on per channel (from the 0xB0 writes)
reg  [17:0] ntsl;                               // NTS as of each channel's last frequency update

// the register file: 512 bytes { array, index } as written (0xE0 and 0xC0 as the chip
// latches them: the waveform masked to 2 bits and both outputs on while NEW = 0). The
// output bits of 0xC0 are kept inverted, so the cleared file has both outputs on, as the
// chip after a reset.
(* ram_style = "block" *) reg [7:0] regs [0:511];
reg  [8:0]  ra;                                 // engine read address
reg  [7:0]  rq;
reg         rw_en;
reg  [8:0]  rw_a;
reg  [7:0]  rw_d;
always @(posedge clk) begin
    if (rw_en) regs[rw_a] <= rw_d;
    rq <= regs[ra];
end

// operator state: { phase[18:0], env[8:0], eg stage[1:0], out[12:0], previous out[12:0] }
(* ram_style = "block" *) reg [55:0] st [0:63];
reg  [5:0]  sa;
reg  [55:0] sq;
reg         st_we;
reg  [5:0]  st_wa;
reg  [55:0] st_wd;
always @(posedge clk) begin
    if (st_we) st[st_wa] <= st_wd;
    sq <= st[sa];
end

// log-sine (0..255) and exponent (256..511) tables
reg  [8:0]  roma;
wire [11:0] romq;
opl3_rom rom (.clk(clk), .a(roma), .q(romq));

// after a reset, clear the register file and the operator state (512 clocks)
reg         clr;
reg  [8:0]  clr_a;

wire        dat_wr = wr && a[0] && !clr;
wire [3:0]  wcl = idx[3:0];
wire [2:0]  wci = { 2'd0, bank_w } + { 1'd0, bank_w, 1'b0 } + ((wcl < 4'd3) ? wcl[2:0] : wcl[2:0] - 3'd3);
wire [4:0]  wch = { 1'b0, wcl } + (bank_w ? 5'd9 : 5'd0);
wire        w_p = wcl < 4'd3 && con4[wci];                      // written channel: 4-op first half
wire        w_s = wcl >= 4'd3 && wcl < 4'd6 && con4[wci];       //                  4-op second half

always @(*) begin
    rw_en = clr || dat_wr;
    rw_a  = clr ? clr_a : { bank_w, idx };
    rw_d  = din;
    if (clr) rw_d = 8'd0;
    else if (idx[7:5] == 3'b111) rw_d = { 5'd0, din[2] & newm, din[1:0] };   // 0xE0-0xF5
    else if (idx[7:4] == 4'hC) rw_d = { din[7:6], newm ? ~din[5:4] : 2'b00, din[3:0] };  // 0xC0-0xC8
end

// key on / off (0xB0-0xB8): a channel's two operators, all four for a 4-op pair's first
// channel, nothing for its second one
// (both operators of a channel, so one bit a channel: keyn, below)
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        idx <= 8'd0; bank_w <= 1'b0; con4 <= 6'd0; newm <= 1'b0; nts <= 1'b0; wse <= 1'b0;
        bd <= 8'd0; keyn <= 18'd0; ntsl <= 18'd0;
    end else begin
        if (wr && !a[0]) begin idx <= din; bank_w <= a[1]; end
        if (dat_wr) begin
            if (!bank_w) case (idx)
                8'h01: wse <= din[5];
                8'h04: if (ADLIB_RESET != 0 && !din[7] && din[0]) newm <= 1'b0;
                8'h08: nts <= din[6];
                8'hBD: bd <= din;
                default: ;
            endcase
            else case (idx)
                8'h04: begin                            // the pairs' second channels: new key scale
                    con4 <= din[5:0];
                    ntsl[5:3] <= {3{nts}}; ntsl[14:12] <= {3{nts}};
                end
                8'h05: newm <= din[0];
                default: ;
            endcase
            // the chip takes NTS into a channel's key scale on its frequency writes only
            if ((idx[7:4] == 4'hA || idx[7:4] == 4'hB) && wcl < 4'd9 && !w_s) begin
                ntsl[wch] <= nts;
                if (w_p) ntsl[wch + 5'd3] <= nts;
            end
            if (idx[7:4] == 4'hB && wcl < 4'd9) begin
                if (!w_s) keyn[wch] <= din[5];
                if (w_p)  keyn[wch + 5'd3] <= din[5];
            end
        end
    end
end

// ---------------------------------------------------------------- timers (status register)
// Timer 1 counts 80 us steps, timer 2 320 us steps, from the preset (reg 2 / 3) to 256;
// reg 4: bit 7 clears the flags, bits 6 / 5 mask timer 1 / 2, bits 0 / 1 start them.
reg  [7:0]  t1v, t2v, t1, t2;
reg  [4:0]  tctl;                               // { mask1, mask2, -, start2, start1 }
reg         f1, f2;
reg  [12:0] tpre;                               // 80 us = 4000 cycles at 50 MHz, 4800 at 60
reg  [1:0]  tdiv4;
localparam integer TPRE_I = CLK_HZ / 12500 - 1;
localparam [12:0] TPRE = TPRE_I[12:0];
// a start loads the preset; the first step comes ~1 us later
wire        t_wr4 = dat_wr && !bank_w && idx == 8'h04 && !din[7];
wire        kick1 = t_wr4 && din[0] && !tctl[0];
wire        kick2 = t_wr4 && din[1] && !tctl[1];
assign status = { f1 | f2, f1, f2, 5'd0 };
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        t1v <= 8'd0; t2v <= 8'd0; t1 <= 8'd0; t2 <= 8'd0;
        tctl <= 5'd0; f1 <= 1'b0; f2 <= 1'b0; tpre <= 13'd0; tdiv4 <= 2'd0;
    end else begin
        if (dat_wr && !bank_w) case (idx)
            8'h02: t1v <= din;
            8'h03: t2v <= din;
            8'h04: if (din[7]) begin f1 <= 1'b0; f2 <= 1'b0; end
                   else begin
                       tctl <= { din[6:5], 1'b0, din[1:0] };
                       if (kick1) t1 <= t1v;
                       if (kick2) t2 <= t2v;
                   end
            default: ;
        endcase
        if (tpre == TPRE) begin
            tpre <= 13'd0;
            tdiv4 <= tdiv4 + 2'd1;
            if (tctl[0]) begin
                if (t1 == 8'hFF) begin t1 <= t1v; if (!tctl[4]) f1 <= 1'b1; end
                else t1 <= t1 + 8'd1;
            end
            if (tctl[1] && tdiv4 == 2'd3) begin
                if (t2 == 8'hFF) begin t2 <= t2v; if (!tctl[3]) f2 <= 1'b1; end
                else t2 <= t2 + 8'd1;
            end
        end else tpre <= tpre + 13'd1;
        // A started timer takes its first step ~1 us later (on a chip: anywhere within one
        // step). Detection code waits only a little longer than one 80 us step after the
        // start - Wolf3D's wait, from its own CPU-speed calibration, came out shorter on
        // this CPU and the test failed whenever the free-running step fell late.
        if (kick1 || kick2) tpre <= TPRE - 13'd50;
        if (kick2) tdiv4 <= 2'd3;
    end
end

// ---------------------------------------------------------------- sample engine
reg         busy;
reg  [3:0]  ph;                                 // step within the operator (0..13), 14-15: end
reg  [5:0]  s;                                  // operator
// chip-wide state
reg  [22:0] noise;
reg  [9:0]  lfo_t;                              // sample counter for the LFOs
reg  [7:0]  tpos;                               // tremolo position 0..209
reg  [4:0]  trem;                               // tremolo value (envelope units)
reg  [2:0]  vibpos;
reg  [12:0] egt;                                // envelope timer (steps every other sample)
reg         eg_state;
reg  [3:0]  eg_add;
reg  [1:0]  eg_lo;
reg  [3:0]  hh;                                 // hi-hat phase bits 8, 7, 3, 2
reg  [1:0]  tc;                                 // top-cymbal phase bits 5, 3
(* use_dsp = "yes" *) reg signed [19:0] acc_l, acc_r;
reg  signed [19:0] cl_r, cr_r;                  // (sys100 G) the operator's part, added a clock after step 13
reg         acc_go;
reg  signed [15:0] r_prev;                      // the right sample, output one sample later
// latched for the operator
reg  [7:0]  r20, r40, r60, r80, c0o, c0p, fa0, fb0;
reg  [2:0]  re0;
reg  [18:0] phase;
reg  [8:0]  rout;
reg  [1:0]  gen;
reg  signed [12:0] outo, prout, modo;
// results of the steps
reg  [9:0]  eg_out_r, pout_r, mod_r;
reg  [8:0]  rout_n;
reg  [1:0]  gen_n;
reg  [18:0] phase_n;
reg  [1:0]  w_r, pan_r;
reg         neg_r, use_rom_r;
reg  [12:0] cval_r;
reg  [4:0]  lsh_r;

// the operator's place and its channel's mode
wire [10:0] sd   = sdec(s);
wire        s_bk = sd[10];
wire        s_op = sd[9];
wire [3:0]  s_cl = sd[8:5];
wire [4:0]  s_off = sd[4:0];
wire [3:0]  s_pcl = (s_cl < 4'd3) ? s_cl + 4'd3 : s_cl - 4'd3;   // 4-op partner (channels 0..5)
wire [2:0]  s_ci = { 2'd0, s_bk } + { 1'd0, s_bk, 1'b0 } + ((s_cl < 4'd3) ? s_cl[2:0] : s_cl[2:0] - 3'd3);
wire        s_p  = s_cl < 4'd3 && con4[s_ci];
wire        s_s  = s_cl >= 4'd3 && s_cl < 4'd6 && con4[s_ci];
wire        s_dr = !s_bk && s_cl >= 4'd6 && bd[5];
wire [3:0]  s_fch = s_s ? s_pcl : s_cl;          // the second half plays the first's frequency

// rhythm-mode key bits: 12 / 15 bass drum, 13 hi-hat, 14 tom, 16 snare, 17 top cymbal
reg         dkey;
always @(*) begin
    case (s)
        6'd12, 6'd15: dkey = bd[4];
        6'd13: dkey = bd[0];
        6'd14: dkey = bd[2];
        6'd16: dkey = bd[3];
        6'd17: dkey = bd[1];
        default: dkey = 1'b0;
    endcase
    dkey = dkey & bd[5];
end

// read addresses per step
always @(*) begin
    case (ph)
        4'd0: ra = { s_bk, 3'b001, s_off };
        4'd1: ra = { s_bk, 3'b010, s_off };
        4'd2: ra = { s_bk, 3'b011, s_off };
        4'd3: ra = { s_bk, 3'b100, s_off };
        4'd4: ra = { s_bk, 3'b111, s_off };
        4'd5: ra = { s_bk, 4'hC, s_cl };
        4'd6: ra = { s_bk, 4'hC, s_pcl };
        4'd7: ra = { s_bk, 4'hA, s_fch };
        default: ra = { s_bk, 4'hB, s_fch };
    endcase
    sa = (ph == 4'd8) ? s - 6'd3 : s;           // step 8: the modulating operator's output
    if (clr) sa = clr_a[5:0];
end

// ---- step 10: envelope and phase generator
wire [9:0]  fnum = { fb0[1:0], fa0 };
wire [2:0]  blk  = fb0[4:2];
// key one clock behind keyn / BD (85 MHz: the 36-way keyn[s] select -> envelope -> rout_n was one clock); s holds
// for the operator's 14 steps and key is used at step 10, so it only sees a key write one clock later.
reg         key;
wire [4:0]  s_chk   = { 1'b0, sd[8:5] } + (sd[10] ? 5'd9 : 5'd0);      // the operator's channel
always @(posedge clk) key <= keyn[s_chk] | dkey;
wire        egrst = key && gen == 2'd3;         // key on in release: restart the attack
reg  [3:0]  reg_rate;
always @(*) begin
    if (egrst) reg_rate = r60[7:4];
    else case (gen)
        2'd0: reg_rate = r60[7:4];
        2'd1: reg_rate = r60[3:0];
        2'd2: reg_rate = r20[5] ? 4'd0 : r80[3:0];
        default: reg_rate = r80[3:0];
    endcase
end
wire [4:0]  s_ch    = { 1'b0, s_cl } + (s_bk ? 5'd9 : 5'd0);
wire [3:0]  ksv     = { blk, ntsl[s_ch] ? fnum[8] : fnum[9] };
wire [3:0]  ks      = r20[4] ? ksv : { 2'd0, ksv[3:2] };
wire [6:0]  rate    = { 3'd0, ks } + { 1'b0, reg_rate, 2'b00 };
wire [3:0]  rate_hi = rate[6] ? 4'd15 : rate[5:2];
wire [1:0]  rate_lo = rate[1:0];
wire [4:0]  eg_shift = { 1'b0, rate_hi } + { 1'b0, eg_add };
reg         incstep;
always @(*) begin
    case (rate_lo)
        2'd0: incstep = 1'b0;
        2'd1: incstep = eg_lo == 2'd0;
        2'd2: incstep = !eg_lo[0];
        default: incstep = eg_lo != 2'd3;
    endcase
end
reg  [2:0]  shift;                              // 0..3
always @(*) begin : shf
    reg [2:0] t;
    shift = 3'd0;
    if (reg_rate != 4'd0) begin
        if (rate_hi < 4'd12) begin
            if (eg_state) case (eg_shift)
                5'd12: shift = 3'd1;
                5'd13: shift = { 2'd0, rate_lo[1] };
                5'd14: shift = { 2'd0, rate_lo[0] };
                default: ;
            endcase
        end else begin
            t = { 1'b0, rate_hi[1:0] } + { 2'd0, incstep };
            shift = t[2] ? 3'd3 : t;
            if (shift == 3'd0) shift = { 2'd0, eg_state };
        end
    end
end
wire        eg_off = rout[8:3] == 6'h3F;
reg  [8:0]  rout_c;
reg  [1:0]  gen_c;
// (sys100 Y5) the rate part registered at step 10, the envelope's next value at step 11 (written at 13; rout, gen, r80 hold)
reg         key_r, r15_r;
reg  [2:0]  shift_r;
wire        egrst_r = key_r && gen == 2'd3;
always @(*) begin : egc
    reg [8:0]  r0, inc;
    reg signed [10:0] ninv;
    /* verilator lint_off UNUSEDSIGNAL */
    reg signed [10:0] ainc;
    /* verilator lint_on UNUSEDSIGNAL */
    r0 = rout;
    if (egrst_r && r15_r) r0 = 9'd0;                   // instant attack
    if (gen != 2'd0 && !egrst_r && eg_off) r0 = 9'h1FF;
    inc = 9'd0;
    gen_c = gen;
    ninv = ~$signed({ 2'b00, rout });
    case (gen)
        2'd0: if (rout == 9'd0) gen_c = 2'd1;
              else if (key_r && shift_r != 3'd0 && !r15_r) begin
                  ainc = ninv >>> (3'd4 - shift_r);         // ~env >> (4 - shift_r), arithmetic
                  inc = ainc[8:0];
              end
        2'd1: if ({ 1'b0, rout[8:4] } == ((r80[7:4] == 4'hF) ? 6'h1F : { 2'd0, r80[7:4] })) gen_c = 2'd2;
              else if (!eg_off && !egrst_r && shift_r != 3'd0) inc = 9'd1 << (shift_r - 3'd1);
        default: if (!eg_off && !egrst_r && shift_r != 3'd0) inc = 9'd1 << (shift_r - 3'd1);
    endcase
    rout_c = r0 + inc;
    if (egrst_r) gen_c = 2'd0;
    if (!key_r) gen_c = 2'd3;
end
// output level: envelope + total level + key scaling + tremolo
wire signed [9:0] ksl_t = $signed({ 1'b0, kslrom(fnum[9:6]), 2'b00 }) - $signed({ 1'b0, 4'd8 - { 1'b0, blk }, 5'd0 });
wire [7:0]  eg_ksl = ksl_t[9] ? 8'd0 : ksl_t[7:0];
reg  [7:0]  ksl_v;
always @(*) begin
    case (r40[7:6])
        2'd0: ksl_v = 8'd0;
        2'd1: ksl_v = { 1'b0, eg_ksl[7:1] };
        2'd2: ksl_v = { 2'd0, eg_ksl[7:2] };
        default: ksl_v = eg_ksl;
    endcase
end
wire [9:0]  eg_out = { 1'b0, rout } + { 2'd0, r40[5:0], 2'b00 } + { 2'd0, ksl_v } + { 5'd0, r20[7] ? trem : 5'd0 };
// phase: vibrato, block, multiplier
reg  [2:0]  vr;
always @(*) begin
    vr = fnum[9:7];
    if (vibpos[1:0] == 2'd0) vr = 3'd0;
    else if (vibpos[0]) vr = vr >> 1;
    if (!bd[6]) vr = vr >> 1;
end
wire [10:0] fv    = !r20[6] ? { 1'b0, fnum } : vibpos[2] ? { 1'b0, fnum } - { 8'd0, vr } : { 1'b0, fnum } + { 8'd0, vr };
wire [17:0] fsh   = { 7'd0, fv } << blk;
wire [16:0] basef = fsh[17:1];
// (sys100 V1) the increment over three steps of the operator (it was one: BD / F-number -> shift -> multiply -> add,
// -0.91 at 100 MHz): step 10 takes the shifted F-number and the phase base (the same clock as before, so a BD or
// key write lands as it did), step 11 the increment (the product from a registered operand), step 12 the sum;
// phase_n is written to the slot RAM at step 13 as before. No extra clocks.
reg  [16:0] basef_r;
reg  [18:0] pbase_r, pinc_r;
(* use_dsp = "yes" *) wire [20:0] pmul = basef_r * mhalf(r20[3:0]);
wire [18:0] pinc  = (r20[3:0] == 4'd0) ? { 3'd0, basef_r[16:1] } : pmul[18:0];
// modulation input and output weight by connection
wire signed [13:0] fbsum = prout + outo;
wire signed [13:0] fbsh  = fbsum >>> (4'd9 - { 1'b0, c0o[3:1] });
reg  [9:0]  mod_c;
reg  [1:0]  w_c;
always @(*) begin
    if (s_dr && s_cl != 4'd6) mod_c = 10'd0;                    // hi-hat, snare, tom, cymbal
    else if (!s_op && !s_s) mod_c = (c0o[3:1] == 3'd0) ? 10'd0 : fbsh[9:0];  // feedback
    else if (!s_op) mod_c = (!c0p[0] && c0o[0]) ? 10'd0 : modo[9:0];      // 4-op 3rd op
    else if (s_p) mod_c = c0o[0] ? 10'd0 : modo[9:0];
    else if (s_s) mod_c = (c0p[0] && c0o[0]) ? 10'd0 : modo[9:0];
    else mod_c = c0o[0] ? 10'd0 : modo[9:0];
    if (s_dr) w_c = (s_cl == 4'd6 && !s_op) ? 2'd0 : 2'd2;          // rhythm: counted twice
    else if (s_p) w_c = s_op ? { 1'b0, !c0o[0] && c0p[0] } : { 1'b0, c0o[0] };
    else if (s_s) w_c = s_op ? 2'd1 : { 1'b0, c0p[0] && c0o[0] };
    else w_c = s_op ? 2'd1 : { 1'b0, c0o[0] };
end

// ---- step 11: rhythm phase, waveform
wire        is_hh = s == 6'd13, is_sd = s == 6'd16, is_tc = s == 6'd17;
wire [3:0]  hh_n = is_hh ? { pout_r[8], pout_r[7], pout_r[3], pout_r[2] } : hh;
wire [1:0]  tc_n = (is_tc && bd[5]) ? { pout_r[5], pout_r[3] } : tc;
wire        rm_xor = (hh_n[0] ^ hh_n[2]) | (hh_n[1] ^ tc_n[1]) | (tc_n[0] ^ tc_n[1]);
reg  [9:0]  p;
always @(*) begin
    p = pout_r + mod_r;
    if (bd[5]) begin
        if (is_hh) p = { rm_xor, (rm_xor ^ noise[0]) ? 9'h0D0 : 9'h034 };
        else if (is_sd) p = { hh_n[3], hh_n[3] ^ noise[0], 8'h00 };
        else if (is_tc) p = { rm_xor, 9'h080 };
    end
end
wire [2:0]  wf = (OPL2_WSE != 0 && !newm && !wse) ? 3'd0 : re0;
reg  [7:0]  li;
reg         use_rom, neg;
reg  [12:0] cval;
always @(*) begin
    li = p[8] ? ~p[7:0] : p[7:0];
    use_rom = 1'b1; neg = 1'b0; cval = 13'h1000;
    case (wf)
        3'd0: neg = p[9];
        3'd1: use_rom = !p[9];
        3'd2: ;
        3'd3: begin use_rom = !p[8]; li = p[7:0]; end
        3'd4: begin neg = p[9:8] == 2'b01; use_rom = !p[9]; li = p[7] ? { ~p[6:0], 1'b0 } : { p[6:0], 1'b0 }; end
        3'd5: begin use_rom = !p[9]; li = p[7] ? { ~p[6:0], 1'b0 } : { p[6:0], 1'b0 }; end
        3'd6: begin neg = p[9]; use_rom = 1'b0; cval = 13'd0; end
        default: begin neg = p[9]; use_rom = 1'b0; cval = { 1'b0, p[9] ? ~p[8:0] : p[8:0], 3'b000 }; end
    endcase
end

// ---- step 12: level -> exponent table
wire [13:0] lvl = (use_rom_r ? { 2'd0, romq } : { 1'b0, cval_r }) + { 1'b0, eg_out_r, 3'b000 };
wire [12:0] lvc = lvl[13] ? 13'h1FFF : lvl[12:0];

// ---- step 13: output
wire [11:0] ex    = { romq[10:0], 1'b0 } >> lsh_r;
wire signed [12:0] out_c = neg_r ? ~{ 1'b0, ex } : { 1'b0, ex };
wire signed [12:0] wl  = (s <= 6'd14) ? out_c : outo;      // the left mix sees operators 15.. from the last sample
wire signed [12:0] wrt = (s <= 6'd32) ? out_c : outo;
wire signed [19:0] cl_ = (w_r == 2'd0 || !pan_r[0]) ? 20'sd0 : (w_r[1] ? { {6{wl[12]}}, wl, 1'b0 } : { {7{wl[12]}}, wl });
wire signed [19:0] cr_ = (w_r == 2'd0 || !pan_r[1]) ? 20'sd0 : (w_r[1] ? { {6{wrt[12]}}, wrt, 1'b0 } : { {7{wrt[12]}}, wrt });

function signed [15:0] clip(input signed [19:0] v);
    clip = (v > 20'sd32767) ? 16'sd32767 : (v < -20'sd32768) ? -16'sd32768 : v[15:0];
endfunction

// envelope timer: count trailing zeros
reg  [3:0]  ctz;
always @(*) begin : ctzc
    integer k;
    ctz = 4'd0;
    for (k = 12; k >= 0; k = k - 1) if (egt[k]) ctz = k[3:0] + 4'd1;
end

always @(*) begin
    case (ph)
        4'd11: roma = { 1'b0, li };
        default: roma = { 1'b1, lvc[7:0] };
    endcase
    st_we = clr || (busy && ph == 4'd13);
    st_wa = clr ? clr_a[5:0] : s;
    st_wd = clr ? { 19'd0, 9'h1FF, 2'd3, 13'd0, 13'd0 } : { phase_n, rout_n, gen_n, out_c, outo };
end

// tremolo: a triangle over 210 steps of 64 samples
wire [7:0]  tp = (lfo_t[5:0] != 6'h3F) ? tpos : (tpos == 8'd209) ? 8'd0 : tpos + 8'd1;
wire [7:0]  tv = (tp < 8'd105) ? tp : 8'd210 - tp;

// the operator's data path (no reset: each step loads what the next one uses)
always @(posedge clk) begin
    case (ph)
    4'd1: begin
        r20 <= rq;
        phase <= sq[55:37]; rout <= sq[36:28]; gen <= sq[27:26];
        outo <= sq[25:13]; prout <= sq[12:0];
    end
    4'd2: r40 <= rq;
    4'd3: r60 <= rq;
    4'd4: r80 <= rq;
    4'd5: re0 <= rq[2:0];
    4'd6: c0o <= rq;
    4'd7: c0p <= rq;
    4'd8: fa0 <= rq;
    4'd9: begin fb0 <= rq; modo <= sq[25:13]; end
    4'd10: begin
        eg_out_r <= eg_out; key_r <= key; shift_r <= shift; r15_r <= rate_hi == 4'd15;
        basef_r <= basef; pbase_r <= egrst ? 19'd0 : phase;
        pout_r <= phase[18:9];
        mod_r <= mod_c; w_r <= w_c; pan_r <= ~(s_p ? c0p[5:4] : c0o[5:4]);
    end
    4'd11: begin rout_n <= rout_c; gen_n <= gen_c; use_rom_r <= use_rom; neg_r <= neg; cval_r <= cval; pinc_r <= pinc; end
    4'd12: begin lsh_r <= lvc[12:8]; phase_n <= pbase_r + pinc_r; end
    default: ;
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        clr <= 1'b1; clr_a <= 9'd0;
        busy <= 1'b0; ph <= 4'd0; s <= 6'd0;
        noise <= 23'd1; lfo_t <= 10'd0; tpos <= 8'd0; trem <= 5'd0; vibpos <= 3'd0;
        egt <= 13'd0; eg_state <= 1'b0; eg_add <= 4'd0; eg_lo <= 2'd0; hh <= 4'd0; tc <= 2'd0;
        acc_l <= 20'sd0; acc_r <= 20'sd0; r_prev <= 16'sd0; acc_go <= 1'b0; cl_r <= 20'sd0; cr_r <= 20'sd0;
        out_l <= 16'sd0; out_r <= 16'sd0; out_valid <= 1'b0;
    end else begin
        out_valid <= 1'b0; acc_go <= 1'b0;
        cl_r <= cl_; cr_r <= cr_;
        if (acc_go) begin acc_l <= acc_l + cl_r; acc_r <= acc_r + cr_r; end
        if (clr) begin
            clr_a <= clr_a + 9'd1;
            if (clr_a == 9'd511) clr <= 1'b0;
        end else if (!busy) begin
            if (tick) begin busy <= 1'b1; ph <= 4'd0; s <= 6'd0; acc_l <= 20'sd0; acc_r <= 20'sd0; end
        end else begin
            ph <= ph + 4'd1;
            case (ph)
            4'd11: begin
                hh <= hh_n; tc <= tc_n;
                noise <= { noise[14] ^ noise[0], noise[22:1] };
            end
            4'd13: begin
                acc_go <= 1'b1;
                ph <= 4'd0;
                s <= s + 6'd1;
                if (s == 6'd35) ph <= 4'd14;
            end
            // (14: the last operator's part goes in)
            4'd15: begin                                    // end of the sample
                busy <= 1'b0;
                out_l <= clip(acc_l); out_r <= r_prev; r_prev <= clip(acc_r); out_valid <= 1'b1;
                tpos <= tp;
                trem <= bd[7] ? tv[6:2] : { 2'd0, tv[6:4] };
                if (lfo_t == 10'h3FF) vibpos <= vibpos + 3'd1;
                lfo_t <= lfo_t + 10'd1;
                if (eg_state) begin
                    eg_add <= ctz; eg_lo <= egt[1:0]; egt <= egt + 13'd1;
                end
                eg_state <= ~eg_state;
            end
            default: ;
            endcase
        end
    end
end

// bits the chip does not use (4-channel output bits, unused upper bits)
/* verilator lint_off UNUSEDSIGNAL */
wire        unused = &{ 1'b0, tctl[2], c0o[7:6], c0p[7:6], c0p[3:1], fb0[7:5], modo[12:10], ksl_t[8],
                        fsh[0], pmul[20:19], fbsh[13:10], tv[7], tv[1:0] };
/* verilator lint_on UNUSEDSIGNAL */

endmodule

// ---------------------------------------------------------------- tables (block ROM)
// 0..255: log-sine, round(-log2(sin((i + 0.5) / 256 * pi / 2)) * 256), a quarter wave in
// 1/256 octave units; 256..511: exponent, round(2 ^ ((255 - i) / 256) * 1024).
// Generated by tools/opl3_tables.py.
/* verilator lint_off DECLFILENAME */
module opl3_rom (
    input               clk,
    input       [8:0]   a,
    output reg  [11:0]  q
);
(* rom_style = "block" *) reg [11:0] t [0:511];
always @(posedge clk) q <= t[a];
integer n;
initial begin
    for (n = 0; n < 512; n = n + 1) t[n] = 12'd0;
// BEGIN GENERATED (tools/opl3_tables.py)
    t[0] = 12'h859; t[1] = 12'h6c3; t[2] = 12'h607; t[3] = 12'h58b; t[4] = 12'h52e; t[5] = 12'h4e4; t[6] = 12'h4a6; t[7] = 12'h471;
    t[8] = 12'h443; t[9] = 12'h41a; t[10] = 12'h3f5; t[11] = 12'h3d3; t[12] = 12'h3b5; t[13] = 12'h398; t[14] = 12'h37e; t[15] = 12'h365;
    t[16] = 12'h34e; t[17] = 12'h339; t[18] = 12'h324; t[19] = 12'h311; t[20] = 12'h2ff; t[21] = 12'h2ed; t[22] = 12'h2dc; t[23] = 12'h2cd;
    t[24] = 12'h2bd; t[25] = 12'h2af; t[26] = 12'h2a0; t[27] = 12'h293; t[28] = 12'h286; t[29] = 12'h279; t[30] = 12'h26d; t[31] = 12'h261;
    t[32] = 12'h256; t[33] = 12'h24b; t[34] = 12'h240; t[35] = 12'h236; t[36] = 12'h22c; t[37] = 12'h222; t[38] = 12'h218; t[39] = 12'h20f;
    t[40] = 12'h206; t[41] = 12'h1fd; t[42] = 12'h1f5; t[43] = 12'h1ec; t[44] = 12'h1e4; t[45] = 12'h1dc; t[46] = 12'h1d4; t[47] = 12'h1cd;
    t[48] = 12'h1c5; t[49] = 12'h1be; t[50] = 12'h1b7; t[51] = 12'h1b0; t[52] = 12'h1a9; t[53] = 12'h1a2; t[54] = 12'h19b; t[55] = 12'h195;
    t[56] = 12'h18f; t[57] = 12'h188; t[58] = 12'h182; t[59] = 12'h17c; t[60] = 12'h177; t[61] = 12'h171; t[62] = 12'h16b; t[63] = 12'h166;
    t[64] = 12'h160; t[65] = 12'h15b; t[66] = 12'h155; t[67] = 12'h150; t[68] = 12'h14b; t[69] = 12'h146; t[70] = 12'h141; t[71] = 12'h13c;
    t[72] = 12'h137; t[73] = 12'h133; t[74] = 12'h12e; t[75] = 12'h129; t[76] = 12'h125; t[77] = 12'h121; t[78] = 12'h11c; t[79] = 12'h118;
    t[80] = 12'h114; t[81] = 12'h10f; t[82] = 12'h10b; t[83] = 12'h107; t[84] = 12'h103; t[85] = 12'h0ff; t[86] = 12'h0fb; t[87] = 12'h0f8;
    t[88] = 12'h0f4; t[89] = 12'h0f0; t[90] = 12'h0ec; t[91] = 12'h0e9; t[92] = 12'h0e5; t[93] = 12'h0e2; t[94] = 12'h0de; t[95] = 12'h0db;
    t[96] = 12'h0d7; t[97] = 12'h0d4; t[98] = 12'h0d1; t[99] = 12'h0cd; t[100] = 12'h0ca; t[101] = 12'h0c7; t[102] = 12'h0c4; t[103] = 12'h0c1;
    t[104] = 12'h0be; t[105] = 12'h0bb; t[106] = 12'h0b8; t[107] = 12'h0b5; t[108] = 12'h0b2; t[109] = 12'h0af; t[110] = 12'h0ac; t[111] = 12'h0a9;
    t[112] = 12'h0a7; t[113] = 12'h0a4; t[114] = 12'h0a1; t[115] = 12'h09f; t[116] = 12'h09c; t[117] = 12'h099; t[118] = 12'h097; t[119] = 12'h094;
    t[120] = 12'h092; t[121] = 12'h08f; t[122] = 12'h08d; t[123] = 12'h08a; t[124] = 12'h088; t[125] = 12'h086; t[126] = 12'h083; t[127] = 12'h081;
    t[128] = 12'h07f; t[129] = 12'h07d; t[130] = 12'h07a; t[131] = 12'h078; t[132] = 12'h076; t[133] = 12'h074; t[134] = 12'h072; t[135] = 12'h070;
    t[136] = 12'h06e; t[137] = 12'h06c; t[138] = 12'h06a; t[139] = 12'h068; t[140] = 12'h066; t[141] = 12'h064; t[142] = 12'h062; t[143] = 12'h060;
    t[144] = 12'h05e; t[145] = 12'h05c; t[146] = 12'h05b; t[147] = 12'h059; t[148] = 12'h057; t[149] = 12'h055; t[150] = 12'h053; t[151] = 12'h052;
    t[152] = 12'h050; t[153] = 12'h04e; t[154] = 12'h04d; t[155] = 12'h04b; t[156] = 12'h04a; t[157] = 12'h048; t[158] = 12'h046; t[159] = 12'h045;
    t[160] = 12'h043; t[161] = 12'h042; t[162] = 12'h040; t[163] = 12'h03f; t[164] = 12'h03e; t[165] = 12'h03c; t[166] = 12'h03b; t[167] = 12'h039;
    t[168] = 12'h038; t[169] = 12'h037; t[170] = 12'h035; t[171] = 12'h034; t[172] = 12'h033; t[173] = 12'h031; t[174] = 12'h030; t[175] = 12'h02f;
    t[176] = 12'h02e; t[177] = 12'h02d; t[178] = 12'h02b; t[179] = 12'h02a; t[180] = 12'h029; t[181] = 12'h028; t[182] = 12'h027; t[183] = 12'h026;
    t[184] = 12'h025; t[185] = 12'h024; t[186] = 12'h023; t[187] = 12'h022; t[188] = 12'h021; t[189] = 12'h020; t[190] = 12'h01f; t[191] = 12'h01e;
    t[192] = 12'h01d; t[193] = 12'h01c; t[194] = 12'h01b; t[195] = 12'h01a; t[196] = 12'h019; t[197] = 12'h018; t[198] = 12'h017; t[199] = 12'h017;
    t[200] = 12'h016; t[201] = 12'h015; t[202] = 12'h014; t[203] = 12'h014; t[204] = 12'h013; t[205] = 12'h012; t[206] = 12'h011; t[207] = 12'h011;
    t[208] = 12'h010; t[209] = 12'h00f; t[210] = 12'h00f; t[211] = 12'h00e; t[212] = 12'h00d; t[213] = 12'h00d; t[214] = 12'h00c; t[215] = 12'h00c;
    t[216] = 12'h00b; t[217] = 12'h00a; t[218] = 12'h00a; t[219] = 12'h009; t[220] = 12'h009; t[221] = 12'h008; t[222] = 12'h008; t[223] = 12'h007;
    t[224] = 12'h007; t[225] = 12'h007; t[226] = 12'h006; t[227] = 12'h006; t[228] = 12'h005; t[229] = 12'h005; t[230] = 12'h005; t[231] = 12'h004;
    t[232] = 12'h004; t[233] = 12'h004; t[234] = 12'h003; t[235] = 12'h003; t[236] = 12'h003; t[237] = 12'h002; t[238] = 12'h002; t[239] = 12'h002;
    t[240] = 12'h002; t[241] = 12'h001; t[242] = 12'h001; t[243] = 12'h001; t[244] = 12'h001; t[245] = 12'h001; t[246] = 12'h001; t[247] = 12'h001;
    t[248] = 12'h000; t[249] = 12'h000; t[250] = 12'h000; t[251] = 12'h000; t[252] = 12'h000; t[253] = 12'h000; t[254] = 12'h000; t[255] = 12'h000;
    t[256] = 12'h7fa; t[257] = 12'h7f5; t[258] = 12'h7ef; t[259] = 12'h7ea; t[260] = 12'h7e4; t[261] = 12'h7df; t[262] = 12'h7da; t[263] = 12'h7d4;
    t[264] = 12'h7cf; t[265] = 12'h7c9; t[266] = 12'h7c4; t[267] = 12'h7bf; t[268] = 12'h7b9; t[269] = 12'h7b4; t[270] = 12'h7ae; t[271] = 12'h7a9;
    t[272] = 12'h7a4; t[273] = 12'h79f; t[274] = 12'h799; t[275] = 12'h794; t[276] = 12'h78f; t[277] = 12'h78a; t[278] = 12'h784; t[279] = 12'h77f;
    t[280] = 12'h77a; t[281] = 12'h775; t[282] = 12'h770; t[283] = 12'h76a; t[284] = 12'h765; t[285] = 12'h760; t[286] = 12'h75b; t[287] = 12'h756;
    t[288] = 12'h751; t[289] = 12'h74c; t[290] = 12'h747; t[291] = 12'h742; t[292] = 12'h73d; t[293] = 12'h738; t[294] = 12'h733; t[295] = 12'h72e;
    t[296] = 12'h729; t[297] = 12'h724; t[298] = 12'h71f; t[299] = 12'h71a; t[300] = 12'h715; t[301] = 12'h710; t[302] = 12'h70b; t[303] = 12'h706;
    t[304] = 12'h702; t[305] = 12'h6fd; t[306] = 12'h6f8; t[307] = 12'h6f3; t[308] = 12'h6ee; t[309] = 12'h6e9; t[310] = 12'h6e5; t[311] = 12'h6e0;
    t[312] = 12'h6db; t[313] = 12'h6d6; t[314] = 12'h6d2; t[315] = 12'h6cd; t[316] = 12'h6c8; t[317] = 12'h6c4; t[318] = 12'h6bf; t[319] = 12'h6ba;
    t[320] = 12'h6b5; t[321] = 12'h6b1; t[322] = 12'h6ac; t[323] = 12'h6a8; t[324] = 12'h6a3; t[325] = 12'h69e; t[326] = 12'h69a; t[327] = 12'h695;
    t[328] = 12'h691; t[329] = 12'h68c; t[330] = 12'h688; t[331] = 12'h683; t[332] = 12'h67f; t[333] = 12'h67a; t[334] = 12'h676; t[335] = 12'h671;
    t[336] = 12'h66d; t[337] = 12'h668; t[338] = 12'h664; t[339] = 12'h65f; t[340] = 12'h65b; t[341] = 12'h657; t[342] = 12'h652; t[343] = 12'h64e;
    t[344] = 12'h649; t[345] = 12'h645; t[346] = 12'h641; t[347] = 12'h63c; t[348] = 12'h638; t[349] = 12'h634; t[350] = 12'h630; t[351] = 12'h62b;
    t[352] = 12'h627; t[353] = 12'h623; t[354] = 12'h61e; t[355] = 12'h61a; t[356] = 12'h616; t[357] = 12'h612; t[358] = 12'h60e; t[359] = 12'h609;
    t[360] = 12'h605; t[361] = 12'h601; t[362] = 12'h5fd; t[363] = 12'h5f9; t[364] = 12'h5f5; t[365] = 12'h5f0; t[366] = 12'h5ec; t[367] = 12'h5e8;
    t[368] = 12'h5e4; t[369] = 12'h5e0; t[370] = 12'h5dc; t[371] = 12'h5d8; t[372] = 12'h5d4; t[373] = 12'h5d0; t[374] = 12'h5cc; t[375] = 12'h5c8;
    t[376] = 12'h5c4; t[377] = 12'h5c0; t[378] = 12'h5bc; t[379] = 12'h5b8; t[380] = 12'h5b4; t[381] = 12'h5b0; t[382] = 12'h5ac; t[383] = 12'h5a8;
    t[384] = 12'h5a4; t[385] = 12'h5a0; t[386] = 12'h59c; t[387] = 12'h599; t[388] = 12'h595; t[389] = 12'h591; t[390] = 12'h58d; t[391] = 12'h589;
    t[392] = 12'h585; t[393] = 12'h581; t[394] = 12'h57e; t[395] = 12'h57a; t[396] = 12'h576; t[397] = 12'h572; t[398] = 12'h56f; t[399] = 12'h56b;
    t[400] = 12'h567; t[401] = 12'h563; t[402] = 12'h560; t[403] = 12'h55c; t[404] = 12'h558; t[405] = 12'h554; t[406] = 12'h551; t[407] = 12'h54d;
    t[408] = 12'h549; t[409] = 12'h546; t[410] = 12'h542; t[411] = 12'h53e; t[412] = 12'h53b; t[413] = 12'h537; t[414] = 12'h534; t[415] = 12'h530;
    t[416] = 12'h52c; t[417] = 12'h529; t[418] = 12'h525; t[419] = 12'h522; t[420] = 12'h51e; t[421] = 12'h51b; t[422] = 12'h517; t[423] = 12'h514;
    t[424] = 12'h510; t[425] = 12'h50c; t[426] = 12'h509; t[427] = 12'h506; t[428] = 12'h502; t[429] = 12'h4ff; t[430] = 12'h4fb; t[431] = 12'h4f8;
    t[432] = 12'h4f4; t[433] = 12'h4f1; t[434] = 12'h4ed; t[435] = 12'h4ea; t[436] = 12'h4e7; t[437] = 12'h4e3; t[438] = 12'h4e0; t[439] = 12'h4dc;
    t[440] = 12'h4d9; t[441] = 12'h4d6; t[442] = 12'h4d2; t[443] = 12'h4cf; t[444] = 12'h4cc; t[445] = 12'h4c8; t[446] = 12'h4c5; t[447] = 12'h4c2;
    t[448] = 12'h4be; t[449] = 12'h4bb; t[450] = 12'h4b8; t[451] = 12'h4b5; t[452] = 12'h4b1; t[453] = 12'h4ae; t[454] = 12'h4ab; t[455] = 12'h4a8;
    t[456] = 12'h4a4; t[457] = 12'h4a1; t[458] = 12'h49e; t[459] = 12'h49b; t[460] = 12'h498; t[461] = 12'h494; t[462] = 12'h491; t[463] = 12'h48e;
    t[464] = 12'h48b; t[465] = 12'h488; t[466] = 12'h485; t[467] = 12'h482; t[468] = 12'h47e; t[469] = 12'h47b; t[470] = 12'h478; t[471] = 12'h475;
    t[472] = 12'h472; t[473] = 12'h46f; t[474] = 12'h46c; t[475] = 12'h469; t[476] = 12'h466; t[477] = 12'h463; t[478] = 12'h460; t[479] = 12'h45d;
    t[480] = 12'h45a; t[481] = 12'h457; t[482] = 12'h454; t[483] = 12'h451; t[484] = 12'h44e; t[485] = 12'h44b; t[486] = 12'h448; t[487] = 12'h445;
    t[488] = 12'h442; t[489] = 12'h43f; t[490] = 12'h43c; t[491] = 12'h439; t[492] = 12'h436; t[493] = 12'h433; t[494] = 12'h430; t[495] = 12'h42d;
    t[496] = 12'h42a; t[497] = 12'h428; t[498] = 12'h425; t[499] = 12'h422; t[500] = 12'h41f; t[501] = 12'h41c; t[502] = 12'h419; t[503] = 12'h416;
    t[504] = 12'h414; t[505] = 12'h411; t[506] = 12'h40e; t[507] = 12'h40b; t[508] = 12'h408; t[509] = 12'h406; t[510] = 12'h403; t[511] = 12'h400;
// END GENERATED
end
endmodule
/* verilator lint_on DECLFILENAME */
