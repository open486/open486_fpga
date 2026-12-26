// Sound Blaster 16 compatible digital audio (DSP version 4.05 + mixer), our own
// implementation, with a sigma-delta output per channel for an RC low-pass filter, and the same mix as 16-bit
// samples (pcm_l / pcm_r, for an I2S DAC: i2s_tx.v). Whichever output is left unconnected is swept away.
//
// Ports BASE..BASE+0xF (0x220): 4 mixer index, 5 mixer data, 6 DSP reset, A DSP read data,
// C DSP write (read: bit 7 = busy - it alternates from read to read, as on QEMU's SB16: a real
// DSP shows busy now and then, and drivers wait for it - Broderbund's (Prince of Persia) waits
// for busy, then ready, before D0; never busy hung it), E read status (bit 7 = data available;
// acknowledges the 8-bit IRQ), F acknowledges the 16-bit IRQ.
// IRQ 5, DMA 1 (8-bit transfers) and DMA 5 (16-bit transfers, a word per request):
// mixer 0x80 = 0x02, 0x81 = 0x22, 0x82 = pending IRQs.
// DSP commands: 10 direct DAC, 14 / 1C / 91 / 90 8-bit single / auto-init (unsigned mono),
// 48 block size, 40 time constant, 41 / 42 rate, Bx / Cx 16 / 8-bit DMA with mode byte
// (signed, stereo, auto-init, input), D0 D4 D5 D6 pause / continue, D9 DA exit auto-init,
// D1 D3 speaker, D8 speaker status, E0 invert, E1 version, E4 E8 test register, F2 F3 forced
// IRQs, 20 direct ADC (silence), E2 DMA identification (the drivers' DMA test: a byte
// derived from the argument, written to memory by DMA). Recording delivers silence.
// 80 silence (then the 8-bit IRQ), 45 / 47 continue auto-init, 98 / 99 high-speed input,
// 04 05 08 0E 0F F8 F9 (ASP / CSP: no chip, but the registers answer).
// Mixer: the SB16 registers 0x30-0x47 (read back, reset by 0x00) and the SB Pro ones
// mapped onto them (0x04 0x0A 0x22 0x26 0x28 0x2E), 0x0C / 0x0E (0x0E bit 1: SB Pro
// stereo for the 8-bit commands); master x voice volume on the output.
// MPU-401 at MPU_BASE (0x330 data, 0x331 status / command): UART mode, reset and the
// other commands acknowledged with 0xFE, MIDI bytes accepted and dropped (no synth).
// FM: an OPL3 (opl3.v) at 0x388-0x38B, BASE+0..3 and BASE+8 / 9 (index / data, the
// second register array at +2 / +3), its output mixed in with the mixer's FM volume
// (0x34 / 0x35, SB Pro 0x26). Its timers and status register also make the AdLib
// detection (start timer 1, check the status flags) find a chip - games look for the
// Sound Blaster only after that.
// Not implemented: ADPCM (the commands are taken, nothing plays), MIDI synthesis.
module sb16 #(
    parameter [15:0] BASE   = 16'h0220,
    parameter [15:0] MPU_BASE = 16'h0330,
    parameter        CLK_HZ = 50_000_000
) (
    input               clk,
    input               rst_n,

    input       [15:0]  io_address,
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    output              sel,
    output reg          io_readdatavalid,
    output reg  [31:0]  io_readdata,
    output              irq,

    // ISA DMA (dma8237 channel 1): one byte per request
    output reg          dma_req,
    input               dma_ack,
    input       [7:0]   dma_readdata,
    output      [7:0]   dma_writedata,
    // ISA 16-bit DMA (channel 5, dma16.v): one word per request
    output reg          dma16_req,
    input               dma16_ack,
    input       [15:0]  dma16_readdata,
    output      [15:0]  dma16_writedata,

    output reg          audio_l,                // sigma-delta bit streams
    output reg          audio_r,
    output      [15:0]  pcm_l,                  // the mix as samples (signed, changes any clock; for i2s_tx.v)
    output      [15:0]  pcm_r,
    input       [15:0]  cd_l,                   // CD audio (CD_AUDIO: ide_sd's, signed; else unused)
    input       [15:0]  cd_r,

    // diagnostics: a 1 kHz test tone instead of the card's output (SW3), and status for an LED
    input               test_tone,
    output              led_active,             // a transfer is running (stretched)
    output              led_signal              // the output is not near silence (stretched)
);

wire   sel_sb  = io_address[15:4] == BASE[15:4];
wire   sel_mpu = io_address[15:2] == MPU_BASE[15:2];
wire   sel_opl = io_address[15:2] == 14'h00E2;  // 0x388-0x38B (the CPU passes 0x388 / 0x389)
assign sel = sel_sb || sel_mpu || sel_opl;

// ---------------------------------------------------------------- FM (OPL3)
wire [7:0]  opl_status;
wire signed [15:0] fm_l, fm_r;
reg         opl_wr;
reg  [1:0]  opl_a;                              // { A1: second register array, A0: data }
reg  [7:0]  opl_d;
reg         fm_tick;                            // the chip's sample rate, 14.318 MHz / 288
reg  [26:0] fm_acc;                             // (< CLK_HZ: 27 bits for 75 MHz)
opl3 #(.CLK_HZ(CLK_HZ), .ADLIB_RESET(1)) fm (.clk(clk), .rst_n(rst_n), .wr(opl_wr), .a(opl_a), .din(opl_d),
    .status(opl_status), .tick(fm_tick), .out_l(fm_l), .out_r(fm_r), .out_valid());

// ---------------------------------------------------------------- DSP state
reg  [7:0]  rd_q [0:3];                         // response bytes
reg  [1:0]  rd_h, rd_t;
reg  [2:0]  rd_n;
// E3: the copyright string, read through port 0x22A (longer than the response FIFO)
localparam [8*45-1:0] COPYRIGHT = "COPYRIGHT (C) CREATIVE TECHNOLOGY LTD, 1992.";
reg         e3_act;
reg  [5:0]  e3_i;                               // 0..44 (44 = the terminating zero)
wire [7:0]  e3_byte = (e3_i >= 6'd44) ? 8'h00 : COPYRIGHT[8*(44 - e3_i) - 1 -: 8];
wire        rd_avail = rd_n != 3'd0 || e3_act;

reg  [7:0]  cmd;                                // command being collected
reg  [1:0]  argn;                               // argument bytes still expected
reg  [7:0]  arg0, arg1, arg2;
reg  [1:0]  argi;
reg  [7:0]  test_reg;
reg         speaker;
reg  [1:0]  reset_st;                           // 1: reset bit set

reg  [15:0] rate;                               // output sample rate (Hz)
reg  [15:0] blk8;                               // DSP 48h block size (bytes - 1)

// transfer
reg         act, paused, autoinit, bits16, stereo, signd, input_dir;
reg         wbusy;                              // 0x22C bit 7 (see the header)
reg  [17:0] tlen, tcnt;                         // bytes per block, bytes left in this block (up to 131072: 16-bit, 65536 frames)
reg         irq8, irq16;
assign irq = irq8 | irq16;

// mixer: SB16 registers 0x30-0x47 (mx[i - 0x30]), SB Pro 0x0C / 0x0E
reg  [7:0]  mix_idx;
reg  [7:0]  mx [0:23];
reg  [7:0]  mx0c, mx0e;
// (area, 5 Dec 2026) the mixer data write decoded once - the byte lane at offset 5 (at most one) - not once per lane
reg         mw_en;
reg  [7:0]  mw_d;
integer     mwl;
always @(*) begin
    mw_en = 1'b0; mw_d = 8'h00;
    for (mwl = 0; mwl < 4; mwl = mwl + 1)
        if (io_write && sel_sb && io_byteenable[mwl] && io_address[3:0] + mwl[3:0] == 4'h5) begin
            mw_en = 1'b1; mw_d = io_writedata[mwl*8 +: 8];
        end
end
function [7:0] mx_def(input [4:0] i);           // SB16 reset values
    case (i)
        5'h00, 5'h01, 5'h02, 5'h03, 5'h04, 5'h05: mx_def = 8'hC0;   // master, voice, MIDI
`ifdef CD_AUDIO
        5'h06, 5'h07: mx_def = 8'hC0;           // CD (Creative's card: 0 - a game that never sets it plays no music)
`endif
        5'h0C: mx_def = 8'h1F;                  // output switches
        5'h0D: mx_def = 8'h15;                  // input switches L
        5'h0E: mx_def = 8'h0B;                  // input switches R
        5'h14, 5'h15, 5'h16, 5'h17: mx_def = 8'h80;   // treble / bass
        default: mx_def = 8'h00;
    endcase
endfunction
// MPU-401
reg  [7:0]  mpu_q;
reg         mpu_has, mpu_uart;
// 80h silence, SB Pro stereo rate halving
reg         sil;
reg  [15:0] sil_cnt;
reg         sbpro_st, tick_half;

// ---------------------------------------------------------------- sample FIFO (bytes from DMA)
// (area, 5 Dec 2026) two LUT-RAM banks, even and odd byte addresses: a 16-bit DMA word (ft, ft + 1) writes one byte
// to each, a frame (fh .. fh + 3) reads two from each - one write and two reads per bank (was 128 flip-flops with
// four 16-to-1 read muxes and two write decoders)
reg  [7:0]  fqe [0:7];
reg  [7:0]  fqo [0:7];
reg  [3:0]  fh, ft;
reg  [4:0]  fn;
reg         dma_out;                            // a request is outstanding

// bytes a sample frame takes
wire [2:0]  frame = (bits16 ? 3'd2 : 3'd1) << stereo;

// sample clock: accumulate the rate, one tick per sample
reg  [26:0] acc;
reg         tick;

reg  signed [15:0] out_l, out_r;

// E2 DMA identification: a running value, updated from the argument bits by a table
// row chosen by a running count, then written to memory by one DMA cycle (no IRQ)
reg  [7:0]  e2_val;
reg  [1:0]  e2_cnt;
reg         e2_pend;
function [7:0] e2_next(input [7:0] v, input [1:0] n, input [7:0] a);
    reg [7:0] t [0:8];
    integer i;
    begin
        case (n)
            2'd0: begin t[0]=8'h01; t[1]=8'hFE; t[2]=8'hFC; t[3]=8'h08; t[4]=8'hF0; t[5]=8'h20; t[6]=8'h40; t[7]=8'h80; t[8]=8'h96; end
            2'd1: begin t[0]=8'hFF; t[1]=8'h02; t[2]=8'hFC; t[3]=8'h08; t[4]=8'h10; t[5]=8'hE0; t[6]=8'h40; t[7]=8'h80; t[8]=8'hA5; end
            2'd2: begin t[0]=8'hFF; t[1]=8'h02; t[2]=8'h04; t[3]=8'hF8; t[4]=8'h10; t[5]=8'hE0; t[6]=8'hC0; t[7]=8'h80; t[8]=8'h69; end
            default: begin t[0]=8'h01; t[1]=8'hFE; t[2]=8'h04; t[3]=8'hF8; t[4]=8'hF0; t[5]=8'h20; t[6]=8'hC0; t[7]=8'h80; t[8]=8'h5A; end
        endcase
        e2_next = v + t[8];
        for (i = 0; i < 8; i = i + 1) if (a[i]) e2_next = e2_next + t[i];
    end
endfunction

assign dma_writedata = e2_pend ? e2_val : (signd ? 8'h00 : 8'h80);   // recording: silence
assign dma16_writedata = signd ? 16'h0000 : 16'h8000;

// mixer register read
// (an always block, not a function behind a wire: a wire's function call follows only its argument)
reg [7:0] mix_now;
always @(*) begin
    case (mix_idx)
        8'h80: mix_now = 8'h02;                  // IRQ 5
        8'h81: mix_now = 8'h22;                  // DMA 1, DMA 5
        8'h82: mix_now = { 6'b001000, irq16, irq8 };    // [1] 16-bit, [0] 8-bit pending; 0x20: SB16
        8'h04: mix_now = { mx[2][7:4], mx[3][7:4] };    // SB Pro voice
        8'h0A: mix_now = { 5'd0, mx[10][7:5] };          // mic
        8'h0C: mix_now = mx0c;
        8'h0E: mix_now = mx0e;
        8'h22: mix_now = { mx[0][7:4], mx[1][7:4] };    // SB Pro master
        8'h26: mix_now = { mx[4][7:4], mx[5][7:4] };    // MIDI
        8'h28: mix_now = { mx[6][7:4], mx[7][7:4] };    // CD
        8'h2E: mix_now = { mx[8][7:4], mx[9][7:4] };    // line
        default: mix_now = (mix_idx >= 8'h30 && mix_idx <= 8'h47) ? mx[mix_idx - 8'h30] : 8'h00;
    endcase
end

// port read lanes
wire [3:0]  pofs = io_address[3:0];
// (area, 5 Dec 2026) the mixer read and the response byte once, not once per byte lane (port_rd runs for 4 lanes)
wire [7:0]  rsp_now = e3_act ? e3_byte : rd_q[rd_h];
function [7:0] port_rd(input [3:0] o);
    case (o)
        4'h0, 4'h2, 4'h8: port_rd = opl_status;
        4'h4: port_rd = mix_idx;
        4'h5: port_rd = mix_now;
        4'hA: port_rd = rsp_now;
        4'hC: port_rd = { wbusy, 7'h7F };       // write buffer: busy on every other read
        4'hE: port_rd = { rd_avail, 7'h7F };
        4'hF: port_rd = 8'hFF;
        default: port_rd = 8'hFF;
    endcase
endfunction

task push_rd(input [7:0] v);
    begin
        if (rd_n != 3'd4) begin rd_q[rd_t] <= v; rd_t <= rd_t + 2'd1; end
    end
endtask

// arguments each command takes (the SB16 command-length table: a wrong length would
// make the next bytes parse as commands)
function [1:0] nargs(input [7:0] c);
    casez (c)
        8'h04, 8'h08, 8'h0F, 8'h10, 8'h38, 8'h40, 8'hE0, 8'hE2, 8'hE4, 8'hF9: nargs = 2'd1;
        8'h05, 8'h0E, 8'h14, 8'h15, 8'h16, 8'h17, 8'h24, 8'h41, 8'h42, 8'h48,
        8'h74, 8'h75, 8'h76, 8'h77, 8'h80, 8'h91: nargs = 2'd2;
        8'hB?, 8'hC?: nargs = 2'd3;
        default: nargs = 2'd0;
    endcase
endfunction

// ASP / CSP (commands 04 0E 0F): no CSP chip. Only register 0x83 is kept (the drivers'
// probe: it reads inverted during their ASP init sequence); the others read 0.
reg  [7:0]  asp83;
reg         asp_init;

// FIFO writes (as the main block's DMA branches: a word from channel 5, else a byte from channel 1 that is not E2's)
wire        fq_w16 = rst_n && dma16_ack && !input_dir;
wire        fq_w8  = rst_n && !dma16_ack && dma_ack && !e2_pend && !input_dir;
wire [3:0]  ft1    = ft + 4'd1;
always @(posedge clk) begin
    if (fq_w16) begin
        if (!ft[0]) begin fqe[ft[3:1]] <= dma16_readdata[7:0];  fqo[ft[3:1]]  <= dma16_readdata[15:8]; end
        else        begin fqo[ft[3:1]] <= dma16_readdata[7:0];  fqe[ft1[3:1]] <= dma16_readdata[15:8]; end
    end else if (fq_w8) begin
        if (!ft[0]) fqe[ft[3:1]] <= dma_readdata; else fqo[ft[3:1]] <= dma_readdata;
    end
end

integer l;
reg [4:0] fn_n;                                 // FIFO count this cycle (start() empties it)
reg       fifo_clr;                             // a transfer started: drop what the FIFO holds
reg [2:0] rd_inc;                               // response bytes pushed this cycle
reg       rd_pop;
reg       dsp_rst;                              // DSP reset completed this cycle
reg       use_tc;                               // rate from a time constant (40h): tick every tc_us us
reg [7:0] tc_us;
reg [6:0] us_div;                               // (counts to CLK_HZ / 1 MHz - 1: 74 at 75 MHz)
reg [7:0] us_cnt;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        io_readdatavalid <= 1'b0;
        rd_h <= 2'd0; rd_t <= 2'd0; rd_n <= 3'd0;
        argn <= 2'd0; argi <= 2'd0; reset_st <= 2'd0; speaker <= 1'b0; test_reg <= 8'h00;
        rate <= 16'd11025; blk8 <= 16'd2047; use_tc <= 1'b0; tc_us <= 8'd91; us_div <= 7'd0; us_cnt <= 8'd0;
        wbusy <= 1'b0; act <= 1'b0; paused <= 1'b0; autoinit <= 1'b0; bits16 <= 1'b0; stereo <= 1'b0; signd <= 1'b0;
        input_dir <= 1'b0; irq8 <= 1'b0; irq16 <= 1'b0;
        e2_val <= 8'hAA; e2_cnt <= 2'd0; e2_pend <= 1'b0; e3_act <= 1'b0; e3_i <= 6'd0; asp_init <= 1'b0; asp83 <= 8'h00;
        mix_idx <= 8'h00; mx0c <= 8'h00; mx0e <= 8'h00;
        for (l = 0; l < 24; l = l + 1) mx[l] <= mx_def(l[4:0]);
        mpu_has <= 1'b0; mpu_uart <= 1'b0; mpu_q <= 8'h00;
        sil <= 1'b0; sil_cnt <= 16'd0; sbpro_st <= 1'b0; tick_half <= 1'b0;
        fh <= 4'd0; ft <= 4'd0; fn <= 5'd0; dma_req <= 1'b0; dma16_req <= 1'b0; dma_out <= 1'b0; dsp_rst = 1'b0;
        acc <= 27'd0; tick <= 1'b0; out_l <= 16'sd0; out_r <= 16'sd0;
    end else begin : main
        reg [1:0] fh_n;
        io_readdatavalid <= 1'b0;
        rd_inc = 3'd0; rd_pop = 1'b0; dsp_rst = 1'b0;
        fn_n = fn; fifo_clr = 1'b0;

        // ---- I/O reads
        if (io_read && sel_mpu) begin           // MPU-401: lane 0 data, lane 1 status
            io_readdatavalid <= 1'b1;
            io_readdata <= { 16'hFFFF, ~mpu_has, 1'b0, 6'h3F, mpu_q };
            if (io_byteenable[0]) mpu_has <= 1'b0;
        end
        if (io_write && sel_mpu && io_byteenable[1]) begin : mpuc   // 0x331: command
            reg [7:0] c;
            c = io_writedata[15:8];
            if (c == 8'hFF) begin
                if (mpu_uart) mpu_uart <= 1'b0;                     // leaves UART mode, no ACK
                else begin mpu_q <= 8'hFE; mpu_has <= 1'b1; end
            end else if (!mpu_uart) begin
                if (c == 8'h3F) mpu_uart <= 1'b1;
                mpu_q <= 8'hFE; mpu_has <= 1'b1;                    // ACK
            end
        end
        if (io_read && sel_opl) begin
            io_readdatavalid <= 1'b1;
            io_readdata <= { 24'hFFFFFF, opl_status };
        end
        if (io_read && sel_sb) begin
            io_readdatavalid <= 1'b1;
            for (l = 0; l < 4; l = l + 1) io_readdata[l*8 +: 8] <= port_rd(pofs + l[3:0]);
            if (io_byteenable[2] && pofs == 4'h8 && e3_act) begin             // 0x22A: string
                if (e3_i == 6'd44) e3_act <= 1'b0;
                e3_i <= e3_i + 6'd1;
            end else if (io_byteenable[2] && pofs == 4'h8 && rd_avail) rd_pop = 1'b1;     // 0x22A
            if (io_byteenable[0] && pofs == 4'hC) wbusy <= ~wbusy;                // 0x22C
            if (io_byteenable[2] && pofs == 4'hC) irq8 <= 1'b0;                   // 0x22E
            if (io_byteenable[3] && pofs == 4'hC) irq16 <= 1'b0;                  // 0x22F
        end

        // ---- I/O writes
        if (mw_en) begin : mixw
            integer k;
            case (mix_idx)
            8'h00: begin for (k = 0; k < 24; k = k + 1) mx[k] <= mx_def(k[4:0]); mx0c <= 8'h00; mx0e <= 8'h00; end
            8'h04: begin mx[2] <= { mw_d[7:4], 4'h8 }; mx[3] <= { mw_d[3:0], 4'h8 }; end
            8'h0A: mx[10] <= { mw_d[2:0], 5'h10 };
            8'h0C: mx0c <= mw_d;
            8'h0E: mx0e <= mw_d;
            8'h22: begin mx[0] <= { mw_d[7:4], 4'h8 }; mx[1] <= { mw_d[3:0], 4'h8 }; end
            8'h26: begin mx[4] <= { mw_d[7:4], 4'h8 }; mx[5] <= { mw_d[3:0], 4'h8 }; end
            8'h28: begin mx[6] <= { mw_d[7:4], 4'h8 }; mx[7] <= { mw_d[3:0], 4'h8 }; end
            8'h2E: begin mx[8] <= { mw_d[7:4], 4'h8 }; mx[9] <= { mw_d[3:0], 4'h8 }; end
            default: if (mix_idx >= 8'h30 && mix_idx <= 8'h47) mx[mix_idx[4:0] - 5'h10] <= mw_d;
            endcase
        end
        if (io_write && sel_sb) begin
            for (l = 0; l < 4; l = l + 1) if (io_byteenable[l]) begin : wl
                reg [3:0] o;
                reg [7:0] d;
                o = pofs + l[3:0];
                d = io_writedata[l*8 +: 8];
                case (o)
                4'h4: mix_idx <= d;
                4'h5: ;                         // mixer data: the one write port above (mw_en / mw_d)
                4'h6: begin                     // DSP reset: 1 then 0
                    if (d[0]) reset_st <= 2'd1;
                    else if (reset_st == 2'd1) begin
                        reset_st <= 2'd0; dsp_rst = 1'b1;
                        act <= 1'b0; paused <= 1'b0; argn <= 2'd0; irq8 <= 1'b0; irq16 <= 1'b0;
                        fh <= 4'd0; ft <= 4'd0; fn_n = 5'd0;
                        speaker <= 1'b0;
                    end
                end
                4'hC: begin                     // DSP command / argument
                    if (argn != 2'd0) begin
                        case (argi)
                            2'd0: arg0 <= d;
                            2'd1: arg1 <= d;
                            default: arg2 <= d;
                        endcase
                        argi <= argi + 2'd1;
                        argn <= argn - 2'd1;
                        if (argn == 2'd1) exec(cmd, (argi == 2'd0) ? d : arg0, (argi == 2'd1) ? d : arg1, d);
                    end else begin
                        cmd <= d; argi <= 2'd0;
                        argn <= nargs(d);
                        if (nargs(d) == 2'd0) exec(d, 8'd0, 8'd0, 8'd0);
                    end
                end
                default: ;
                endcase
            end
        end

        // ---- response FIFO bookkeeping (a DSP reset leaves just its AAh)
        if (dsp_rst) begin
            rd_q[0] <= 8'hAA; rd_h <= 2'd0; rd_t <= 2'd1; rd_n <= 3'd1;
        end else begin
            if (rd_pop) rd_h <= rd_h + 2'd1;
            rd_n <= rd_n + rd_inc - (rd_pop ? 3'd1 : 3'd0);
        end

        // ---- sample clock
        tick <= 1'b0;
        // 80h: count silent samples, then the 8-bit IRQ
        if (sil && tick) begin
            if (sil_cnt == 16'd0) begin sil <= 1'b0; act <= 1'b0; irq8 <= 1'b1; end
            else sil_cnt <= sil_cnt - 16'd1;
        end
        // the clock runs while a transfer is active and until its last bytes have played
        // (SB Pro stereo: the time constant gives the per-channel rate x 2, one frame per two)
        if ((act || (fn != 5'd0 && !input_dir)) && !paused) begin
            if (use_tc) begin                   // every tc_us microseconds
                if (us_div == CLK_HZ / 1000000 - 1) begin
                    us_div <= 7'd0;
                    if (us_cnt + 8'd1 >= tc_us) begin
                        us_cnt <= 8'd0;
                        tick_half <= ~tick_half;
                        if (!sbpro_st || tick_half) tick <= 1'b1;
                    end
                    else us_cnt <= us_cnt + 8'd1;
                end else us_div <= us_div + 7'd1;
            end else if (acc + rate >= CLK_HZ) begin acc <= acc + rate - CLK_HZ; tick <= 1'b1; end
            else acc <= acc + rate;
        end

        // ---- DMA: keep the FIFO filled (playback), one byte per tick (recording)
        if (dma16_ack) begin                    // a word from channel 5
            dma_out <= 1'b0; dma16_req <= 1'b0;
            if (!input_dir) begin
                ft <= ft + 4'd2; fn_n = fn_n + 5'd2;
            end
            if (tcnt <= 18'd2) begin
                irq16 <= 1'b1;
                if (autoinit) tcnt <= tlen;
                else begin act <= 1'b0; tcnt <= 18'd0; end
            end else tcnt <= tcnt - 18'd2;
        end else if (dma_ack && e2_pend) begin  // the E2 byte has been written
            dma_out <= 1'b0; dma_req <= 1'b0; e2_pend <= 1'b0;
        end else if (dma_ack) begin
            dma_out <= 1'b0; dma_req <= 1'b0;
            if (!input_dir) begin ft <= ft + 4'd1; fn_n = fn_n + 5'd1; end
            // block accounting: an IRQ when the block's last byte has moved
            if (tcnt <= 18'd1) begin
                if (bits16) irq16 <= 1'b1; else irq8 <= 1'b1;
                if (autoinit) tcnt <= tlen;
                else begin act <= 1'b0; tcnt <= 18'd0; end
            end else tcnt <= tcnt - 18'd1;
        end
        // (DRQ is held until the DMA controller's acknowledge)
        if (e2_pend && !dma_out && !dma_ack) begin
            dma_req <= 1'b1; dma_out <= 1'b1;
        end else if (act && !paused && !dma_out && !dma_ack && !dma16_ack && tcnt != 18'd0) begin
            // 16-bit transfers on channel 5 (a word each), 8-bit on channel 1
            if (input_dir) begin
                if (tick) begin if (bits16) dma16_req <= 1'b1; else dma_req <= 1'b1; dma_out <= 1'b1; end
            end else if (fn_n + 5'd2 < 5'd16) begin
                if (bits16) dma16_req <= 1'b1; else dma_req <= 1'b1;
                dma_out <= 1'b1;
            end
        end

        // ---- play a frame per tick (if it is all there)
        if (tick && !input_dir && fn_n >= { 2'd0, frame }) begin : play
            reg [3:0] h;
            reg [2:0] ea, oa;
            reg [7:0] b0, b1, b2, b3;               // bytes h .. h + 3
            reg signed [15:0] l0, r0;
            h = fh;
            ea = h[3:1] + { 2'd0, h[0] };           // the first even address at or after h
            oa = h[3:1];                            // the first odd one
            if (!h[0]) begin b0 = fqe[ea]; b1 = fqo[oa]; b2 = fqe[ea + 3'd1]; b3 = fqo[oa + 3'd1]; end
            else       begin b0 = fqo[oa]; b1 = fqe[ea]; b2 = fqo[oa + 3'd1]; b3 = fqe[ea + 3'd1]; end
            if (bits16) begin
                l0 = { b1, b0 };
                if (stereo) r0 = { b3, b2 }; else r0 = l0;
            end else begin
                l0 = { b0, 8'h00 };
                if (stereo) r0 = { b1, 8'h00 }; else r0 = l0;
            end
            if (!signd) begin l0 = l0 ^ 16'h8000; r0 = r0 ^ 16'h8000; end
            out_l <= l0; out_r <= r0;
            fh <= fh + { 1'b0, frame };
            fn_n = fn_n - { 2'd0, frame };
        end
        if (fifo_clr) begin fh <= 4'd0; ft <= 4'd0; fn <= 5'd0; dma_req <= 1'b0; dma16_req <= 1'b0; dma_out <= 1'b0; end
        else fn <= fn_n;
    end
end

// execute a complete DSP command
task exec(input [7:0] c, input [7:0] a0, input [7:0] a1, input [7:0] a2);
    begin
        casez (c)
        8'h10: begin out_l <= { a0 ^ 8'h80, 8'h00 }; out_r <= { a0 ^ 8'h80, 8'h00 }; end   // direct DAC
        8'h14: begin start(1'b0, mx0e[1], 1'b0, 1'b0, 1'b0, { a1, a0 }); sbpro_st <= mx0e[1]; end   // 8-bit single
        8'h91: begin start(1'b0, mx0e[1], 1'b0, 1'b0, 1'b0, blk8); sbpro_st <= mx0e[1]; end        // high-speed single
        8'h1C, 8'h90: begin start(1'b0, mx0e[1], 1'b0, 1'b1, 1'b0, blk8); sbpro_st <= mx0e[1]; end   // 8-bit auto-init
        8'h24: start(1'b0, 1'b0, 1'b0, 1'b0, 1'b1, { a1, a0 });         // 8-bit input (silence)
        8'h2C, 8'h98: start(1'b0, 1'b0, 1'b0, 1'b1, 1'b1, blk8);
        8'h99: start(1'b0, 1'b0, 1'b0, 1'b0, 1'b1, blk8);
        8'h80: begin                                                 // silence, then IRQ
            sil <= 1'b1; sil_cnt <= { a1, a0 }; act <= 1'b1; paused <= 1'b0;
            tcnt <= 18'd0; input_dir <= 1'b0; out_l <= 16'sd0; out_r <= 16'sd0;
        end
        8'h45, 8'h47: autoinit <= 1'b1;                              // continue auto-init
        8'h20: push(8'h80);                                          // direct ADC
        8'h40: begin use_tc <= 1'b1; tc_us <= 8'd0 - a0; end         // time constant: 256 - tc us
        8'h41, 8'h42: begin use_tc <= 1'b0; rate <= { a0, a1 }; end  // rate, high byte first
        8'h48: blk8 <= { a1, a0 };
        8'hB?, 8'hC?: start(c[4], a0[5], a0[4], c[2], c[3], { a2, a1 });   // Bx: 16-bit
        8'hD0, 8'hD5: paused <= 1'b1;
        8'hD4, 8'hD6: paused <= 1'b0;
        8'hD1: speaker <= 1'b1;
        8'hD3: speaker <= 1'b0;
        8'hD8: push(speaker ? 8'hFF : 8'h00);
        8'hD9, 8'hDA: autoinit <= 1'b0;
        8'hE0: push(~a0);
        8'hE1: begin push(8'h04); push2(8'h05); end
        8'hE3: begin e3_act <= 1'b1; e3_i <= 6'd0; end
        8'hE4: test_reg <= a0;
        8'hE8: push(test_reg);
        8'h04: asp_init <= (a0 & 8'hF1) == 8'hF1;                    // ASP set mode
        8'h0E: if (a0 == 8'h83) asp83 <= a1;                         // ASP set register
        8'h0F: begin                                                 // ASP get register
            // (register 09 reads F8 on a real DSP 4.xx: Windows 98's SB16.VXD requires it in its genuine-DSP check -
            //  0F 09 -> F8 with the F9 replies below - or fails the device's start: Device Manager code 10)
            if (a0 == 8'h09) push(8'hF8);
            else if (a0 != 8'h83) push(8'h00);
            else if (asp_init) begin asp83 <= ~asp83; push(~asp83); end
            else push(asp83);
        end
        8'h08: if (a0 == 8'h03) push(8'h18);                         // ASP get version
        8'hF8: push(8'h00);
        8'hF9: push((a0 == 8'h0E) ? 8'hFF : (a0 == 8'h0F) ? 8'h07 : (a0 == 8'h37) ? 8'h38 : 8'h00);
        8'hE2: begin e2_val <= e2_next(e2_val, e2_cnt, a0); e2_cnt <= e2_cnt + 2'd1; e2_pend <= 1'b1; end
        8'hF2: irq8 <= 1'b1;
        8'hF3: irq16 <= 1'b1;
        default: ;
        endcase
    end
endtask

// response bytes (one or two per command)
task push(input [7:0] v);  begin rd_q[rd_t] <= v; rd_t <= rd_t + 2'd1; rd_inc = rd_inc + 3'd1; end endtask
task push2(input [7:0] v); begin rd_q[rd_t + 2'd1] <= v; rd_t <= rd_t + 2'd2; rd_inc = rd_inc + 3'd1; end endtask

// start a DMA transfer; len: samples - 1 for the 16-bit commands (Bx), bytes - 1 otherwise
task start(input b16, input st, input sg, input ai, input in_, input [15:0] len);
    reg [17:0] bytes;                       // (18 bits: B6 xx FF FF is 65536 frames = 131072 bytes - Windows XP's block)
    begin
        bytes = { 2'b0, len } + 18'd1;
        if (b16) bytes = bytes << 1;
        bits16 <= b16; stereo <= st; signd <= sg; sil <= 1'b0;
        sbpro_st <= 1'b0; tick_half <= 1'b0;   // (set by the 8-bit legacy commands)
        autoinit <= ai; input_dir <= in_;
        tlen <= bytes; tcnt <= bytes;
        act <= 1'b1; paused <= 1'b0;
        fifo_clr = 1'b1; acc <= 27'd0;     // (applied after this cycle's FIFO updates)
    end
endtask

// ---------------------------------------------------------------- output: volume + sigma-delta
// 1st-order sigma-delta at the system clock (always stable; an oversampling ratio of over
// 1000 gives ~90 dB in the audio band). Volume: master x voice (5 bits each) / 1024 for
// the DSP, master x FM / 1024 for the OPL3; the sum clipped to 16 bits.
// (the products are divided rounding toward zero, so silence stays exactly 0 - an arithmetic
// shift turned small negative values into -1, a constant the sigma-delta made an idle tone of)
function signed [27:0] div1024(input signed [27:0] p);
    div1024 = (p + (p[27] ? 28'sd1023 : 28'sd0)) >>> 10;          // (round toward zero, one adder)
endfunction
reg signed [27:0] vl, vr, fl, fr;
// (two register stages, for 85 MHz: the gains (master x voice, 5 x 5 bits) and the products are registered
// before the rounding divide; one multiply + one adder per stage. A volume change shows one clock later.)
(* use_dsp = "yes" *) reg signed [10:0] gvl, gvr, gfl, gfr;           // 0..961
reg signed [27:0] pvl, pvr, pfl, pfr;
always @(posedge clk) begin
    gvl <= $signed({ 1'b0, { 5'd0, mx[0][7:3] } * { 5'd0, mx[2][7:3] } });
    gvr <= $signed({ 1'b0, { 5'd0, mx[1][7:3] } * { 5'd0, mx[3][7:3] } });
    gfl <= $signed({ 1'b0, { 5'd0, mx[0][7:3] } * { 5'd0, mx[4][7:3] } });
    gfr <= $signed({ 1'b0, { 5'd0, mx[1][7:3] } * { 5'd0, mx[5][7:3] } });
    pvl <= out_l * gvl;  pvr <= out_r * gvr;
    pfl <= fm_l * gfl;   pfr <= fm_r * gfr;
    vl <= div1024(pvl);  vr <= div1024(pvr);
    fl <= div1024(pfl);  fr <= div1024(pfr);
end
`ifdef CD_AUDIO
// CD audio: master x CD volume (36h / 37h), the output switches (3Ch bit 2 left, bit 1 right), as the FM's stages
(* use_dsp = "yes" *) reg signed [10:0] gcl, gcr;
reg signed [27:0] pcl, pcr, ccl, ccr;
always @(posedge clk) begin
    gcl <= mx[12][2] ? $signed({ 1'b0, { 5'd0, mx[0][7:3] } * { 5'd0, mx[6][7:3] } }) : 11'sd0;
    gcr <= mx[12][1] ? $signed({ 1'b0, { 5'd0, mx[1][7:3] } * { 5'd0, mx[7][7:3] } }) : 11'sd0;
    pcl <= $signed(cd_l) * gcl;  pcr <= $signed(cd_r) * gcr;
    ccl <= div1024(pcl);  ccr <= div1024(pcr);
end
wire signed [17:0] ml = vl[17:0] + fl[17:0] + ccl[17:0];   // each |.| < 2^15
wire signed [17:0] mr = vr[17:0] + fr[17:0] + ccr[17:0];
`else
wire signed [17:0] ml = vl[17:0] + fl[17:0];   // each |.| < 2^15
wire signed [17:0] mr = vr[17:0] + fr[17:0];
`endif
wire signed [17:0] cl = (ml > 18'sd32767) ? 18'sd32767 : (ml < -18'sd32767) ? -18'sd32767 : ml;
wire signed [17:0] cr = (mr > 18'sd32767) ? 18'sd32767 : (mr < -18'sd32767) ? -18'sd32767 : mr;
// test tone: 1 kHz square wave, +-12000, both channels, volume bypassed
reg  [15:0] tone_div;
reg         tone_ph;
always @(posedge clk) begin
    if (tone_div == CLK_HZ / 2000 - 1) begin tone_div <= 16'd0; tone_ph <= ~tone_ph; end
    else tone_div <= tone_div + 16'd1;
end
wire signed [17:0] tone_v = tone_ph ? 18'sd12000 : -18'sd12000;
wire signed [17:0] sl = test_tone ? tone_v : cl;
wire signed [17:0] sr = test_tone ? tone_v : cr;
assign pcm_l = sl[15:0];                        // (|sl| <= 32767)
assign pcm_r = sr[15:0];

// status LEDs, held ~0.1 s so short events show
// (the signal level compared one clock late: the mixer output is combinational, 14 levels at 90 MHz)
reg  [21:0] led_div;                            // (one divider; the LEDs hold for 2-3 of its 42 ms)
reg         led_tk;
reg  [1:0]  led_a, led_s;
reg         loud;
always @(posedge clk) begin
    loud  <= sl > 18'sd512 || sl < -18'sd512;
    { led_tk, led_div } <= led_div + 23'd1;
    if (act)  led_a <= 2'd3; else if (led_tk && led_a != 2'd0) led_a <= led_a - 2'd1;
    if (loud) led_s <= 2'd3; else if (led_tk && led_s != 2'd0) led_s <= led_s - 2'd1;
end
assign led_active = led_a != 0;
assign led_signal = led_s != 0;
// dither: a 1st-order sigma-delta fed a constant just off zero (silence after the volume
// shifts rounds to -1, FM residue) settles into a period of 65536/|x| clocks - an audible idle
// tone (0.8-20 kHz for |x| = 1..26). +-2 LSB of LFSR noise (-84 dB) breaks those cycles up
// (+-8 was heard as hiss).
reg  [15:0] lfsr = 16'hACE1;
always @(posedge clk) lfsr <= { lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10] };
wire signed [19:0] dl = $signed({ 18'd0, lfsr[1:0] }) - 20'sd2;
wire signed [19:0] dr = $signed({ 18'd0, lfsr[9:8] }) - 20'sd2;
reg  signed [19:0] el, er;                      // integrated error
wire signed [19:0] nl = el + sl + dl - (audio_l ? 20'sd32768 : -20'sd32768);
wire signed [19:0] nr = er + sr + dr - (audio_r ? 20'sd32768 : -20'sd32768);
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        el <= 20'sd0; er <= 20'sd0; audio_l <= 1'b0; audio_r <= 1'b0;
    end else begin
        el <= nl; audio_l <= !nl[19];
        er <= nr; audio_r <= !nr[19];
    end
end

// OPL port writes (one per cycle): 0x388 / BASE+0 / BASE+8 index, 0x38A / BASE+2 index
// of the second register array, the next port data
wire [3:0]  pofs_w = io_address[3:0];
always @(*) begin
    opl_wr = 1'b0; opl_a = 2'd0; opl_d = 8'd0;
    if (io_write && (sel_opl || (sel_sb && (pofs_w == 4'h0 || pofs_w == 4'h8)))) begin
        if (io_byteenable[0]) begin opl_wr = 1'b1; opl_a = 2'b00; opl_d = io_writedata[7:0]; end
        else if (io_byteenable[1]) begin opl_wr = 1'b1; opl_a = 2'b01; opl_d = io_writedata[15:8]; end
        else if (io_byteenable[2] && pofs_w != 4'h8) begin opl_wr = 1'b1; opl_a = 2'b10; opl_d = io_writedata[23:16]; end
        else if (io_byteenable[3] && pofs_w != 4'h8) begin opl_wr = 1'b1; opl_a = 2'b11; opl_d = io_writedata[31:24]; end
    end
end
// 49,716 samples per second (one tick each)
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        fm_acc <= 27'd0; fm_tick <= 1'b0;
    end else begin
        fm_tick <= 1'b0;
        if (fm_acc + 27'd49716 >= CLK_HZ) begin fm_acc <= fm_acc + 27'd49716 - CLK_HZ; fm_tick <= 1'b1; end
        else fm_acc <= fm_acc + 27'd49716;
    end
end

endmodule
