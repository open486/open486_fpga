// SD card host, 4-bit SD bus mode (ours; replaces ao486's driver_sd). docs/IDE_SD.md.
//
// sd_clk toggles every half+1 system clocks (HALF_INIT during card init, run_half after; with CLK3 the high half
// one clock longer after init; with CLK4 both halves). Outputs change on the falling edge; inputs are sampled at the NEXT falling edge
// (one SD clock for the card's output delay + wiring): the input pins are registered every clock (cin / din), and
// `samp` (the clock after a fall) is when they hold the bit the card drove after the previous fall.
//
// Requests (pulses, taken when `ready`): req_init; req_rd / req_wr open a multi-block read (CMD18) / write
// (CMD25) stream at req_lba; req_stop closes it (CMD12). Read stream: each block's words come out on rd_we / rd_wa
// / rd_wd, then rd_done with rd_ok (CRC good). Between blocks the clock stops while the next block would be at or
// past rd_limit (an absolute card block: the IDE side's buffer room and the end of the disk). A bad block is
// read again (CMD12, CMD18 at that block) up to 3 times; after that rd_done with rd_ok = 0 and the stream closes.
// Write stream: when wr_avail, a block is sent from wr_ra / wr_rd (1-clock read latency), then wr_done / wr_ok
// after the card's CRC status and busy; failures are retried the same way. Before a block's last try the card is
// initialised again (CMD0 ...). Every wait has a timeout.
// Init reads the CSD (CMD9, between CMD3 and CMD7) for the card's size: csd_ok (answered, CRC good), card_ccs (1:
// CSD version 2, C_SIZE = csd[22:1], (C_SIZE + 1) * 1024 blocks; 0: version 1, C_SIZE = csd[26:15], C_SIZE_MULT =
// csd[2:0], READ_BL_LEN = 8 + csd[28:27], (C_SIZE + 1) << (C_SIZE_MULT + READ_BL_LEN - 7) blocks). csd = CSD bits
// { 81:80, 73:47 }; the BIOS does the arithmetic (docs/IDE_SD.md "Card size"). A card that does not answer CMD9
// still initialises (csd_ok = 0).
module sd_host #(
    parameter [7:0]  HALF_INIT = 8'd63,          // 50 MHz / 128 = 390 kHz
    parameter        CLK3      = 0,              // 1: the high half lasts one clock more after init (clk / 3 at 0)
    parameter        CLK4      = 0,              // 1: both halves last one clock more after init (clk / 4 at 0; over CLK3)
    parameter [24:0] TO_RD     = 25'd12_500_000, // read data start: 250 ms (system clocks, while the clock runs)
    parameter [25:0] TO_BUSY   = 26'd25_000_000, // busy (write programming, R1b): 500 ms
    parameter [11:0] INIT_POLLS = 12'd2000,      // ACMD41 polls (~0.6 ms each at 390 kHz)
    parameter [6:0]  PWR_CLKS  = 7'd80           // clocks before CMD0
)(
    input               clk,
    input               rst_n,
    input       [7:0]   run_half,

    input               req_init,
    input               req_rd,
    input               req_wr,
    input               req_stop,
    input       [31:0]  req_lba,
    output              ready,
    output reg          card_ok,
    output reg          init_done,              // pulse: init finished (card_ok tells how)
    output              rd_open,
    output              wr_open,
    output              rd_parked,              // the read stream is stopped between blocks (rd_limit): req_stop is clean

    input       [31:0]  rd_limit,
    output reg          rd_we,
    output reg  [6:0]   rd_wa,
    output reg  [31:0]  rd_wd,
    output reg          rd_done,
    output reg          rd_ok,

    input               wr_avail,
    output      [6:0]   wr_ra,
    input       [31:0]  wr_rd,
    output reg          wr_done,
    output reg          wr_ok,

    output reg  [15:0]  stat_retries,           // blocks read / written again (CRC, timeouts)
    output reg          csd_ok,                 // the CSD was read (this init)
    output reg  [28:0]  csd,                    // CSD bits { 81:80, 73:47 }
    output              card_ccs,               // block addressed: SDHC / SDXC, CSD version 2

    output reg          sd_clk,
    inout               sd_cmd,
    inout       [3:0]   sd_dat
);

// ---------------------------------------------------------------- pins
reg       cmd_oe, cmd_o;
reg       dat_oe;
reg [3:0] dat_o;
assign sd_cmd = cmd_oe ? cmd_o : 1'bz;
assign sd_dat = dat_oe ? dat_o : 4'bzzzz;
(* IOB = "TRUE" *) reg       cin;
(* IOB = "TRUE" *) reg [3:0] din;
always @(posedge clk) begin cin <= sd_cmd; din <= sd_dat; end

// ---------------------------------------------------------------- main states
localparam [4:0] M_PWR = 5'd0, M_CMD0 = 5'd1, M_CMD8 = 5'd2, M_A55 = 5'd3, M_A41 = 5'd4, M_CMD2 = 5'd5,
                 M_CMD3 = 5'd6, M_CMD9 = 5'd7, M_CMD7 = 5'd8, M_B55 = 5'd9, M_ACMD6 = 5'd10, M_CMD16 = 5'd11,
                 M_IDLE = 5'd12, M_RDCMD = 5'd13, M_RDRUN = 5'd14, M_RDSTOP = 5'd15, M_WRCMD = 5'd16,
                 M_WRIDLE = 5'd17, M_WRBLK = 5'd18, M_WRSTOP = 5'd19, M_STOP = 5'd20, M_FAIL = 5'd21;
reg [4:0] m;
wire init_mode = m <= M_CMD16 || m == M_FAIL;
reg         issued;                              // this state's command is on its way
reg         ccs;                                 // block addressed (SDHC / SDXC)
assign      card_ccs = ccs;
reg         v2;                                  // answered CMD8
reg  [15:0] rca;
reg  [11:0] polls;
reg  [6:0]  pwr;
reg  [31:0] lba;                                 // read: the block arriving; write: the block being sent
reg  [1:0]  tries;
reg         recov, rec_wr;                       // before a block's last try the card is started again (CMD0 ...): it may have
                                                 // stopped sending; rec_wr: for a write. Then on with that try
reg         fail_after;                          // M_RDSTOP / M_WRSTOP: give up (report) instead of retrying

// ---------------------------------------------------------------- SD clock
reg  [7:0] div;
wire [7:0] half = init_mode ? HALF_INIT : run_half;
wire       tick = div >= half + { 7'd0, !init_mode && (CLK4 != 0 || (CLK3 != 0 && sd_clk)) };
wire       park;                                // read stream between blocks, no room: clock stopped
wire       run  = ~park;
wire       fall = run && tick && sd_clk;
reg        samp;                                // cin / din hold the bit driven after the previous fall
always @(posedge clk) begin
    if (!rst_n) begin sd_clk <= 1'b0; div <= 8'd0; samp <= 1'b0; end
    else begin
        samp <= fall;
        if (run) begin
            if (tick) begin div <= 8'd0; sd_clk <= ~sd_clk; end
            else div <= div + 8'd1;
        end
    end
end

// ---------------------------------------------------------------- long timeouts: one prescaler, ticks of 2^16 clocks
reg  [15:0] pre;
reg         tk;                                  // pulse every 65536 clocks (1.31 ms at 50 MHz)
always @(posedge clk) begin pre <= pre + 16'd1; tk <= pre == 16'hFFFF; end
localparam [9:0] TK_RD   = TO_RD[24:16] + 10'd1;  // read data start, busy: in ticks (+1: a partial first tick)
localparam [9:0] TK_BUSY = TO_BUSY[25:16] + 10'd1;   // (10 bits: 75 MHz)

// ---------------------------------------------------------------- CRCs
function [6:0] crc7s(input [6:0] c, input b);       // one bit (R2: the CID / CSD as it arrives)
    crc7s = { c[5:0], 1'b0 } ^ ((b ^ c[6]) ? 7'h09 : 7'h00);
endfunction
function [15:0] crc16(input [15:0] c, input b);
    crc16 = { c[14:0], 1'b0 } ^ ((b ^ c[15]) ? 16'h1021 : 16'h0000);
endfunction

// ---------------------------------------------------------------- command engine
reg          c_go;                              // pulse from the main FSM
reg  [5:0]   c_idx;
reg  [31:0]  c_arg;
reg  [1:0]   c_rt;                              // response: 0 none, 1 48 bits, 2 136 bits
reg          c_crc;                             // check the CRC7 (R1 / R6 / R7)
reg          c_bsy;                             // R1b: wait for DAT0 high afterwards
reg          c_fin, c_err;                      // pulse: done; error (timeout / CRC)
reg  [47:0]  c_rsp;                             // the last 48 bits of the response (R2: csd below)
reg  [6:0]   c_c7;                              // R2: CRC7 of bits 127-1 (0 when good)
localparam [2:0] C_IDLE = 3'd0, C_TX = 3'd1, C_WAIT = 3'd2, C_RX = 3'd3, C_BUSY = 3'd4, C_GAP = 3'd5;
reg  [2:0]   cs;
reg  [47:0]  c_sh;
reg  [7:0]   c_n;
reg  [7:0]   c_to;                              // samples (response wait)
reg  [9:0]   c_tk;                              // ticks (busy)
wire [39:0]  c_head = { 2'b01, c_idx, c_arg };
wire [6:0]   c_c7n = crc7s((c_n == 8'd48) ? 7'd0 : c_c7, c_sh[47]);
always @(posedge clk) begin
    c_fin <= 1'b0;
    if (!rst_n) begin cs <= C_IDLE; cmd_oe <= 1'b0; cmd_o <= 1'b1; c_err <= 1'b0; end
    else case (cs)
    C_IDLE: if (c_go) begin c_sh <= { c_head, 8'hFF }; c_n <= 8'd48; c_err <= 1'b0; cs <= C_TX; end
    C_TX: if (fall) begin
        if (c_n != 8'd0) begin cmd_oe <= 1'b1; cmd_o <= c_sh[47]; c_n <= c_n - 8'd1;
            // (the CRC7 a bit at a time; after the 40th bit it is the next to go)
            c_c7 <= c_c7n; c_sh <= (c_n == 8'd9) ? { c_c7n, 41'h1FFFFFFFFFF } : { c_sh[46:0], 1'b1 };
        end
        else begin
            cmd_oe <= 1'b0; cmd_o <= 1'b1; c_to <= 8'd0;
            if (c_rt == 2'd0) begin c_n <= 8'd8; cs <= C_GAP; end
            else cs <= C_WAIT;
        end
    end
    C_WAIT: if (samp) begin
        c_to <= c_to + 8'd1;
        if (!cin) begin c_rsp <= 48'd0; c_n <= (c_rt == 2'd2) ? 8'd135 : 8'd47; cs <= C_RX; end
        else if (c_to[7]) begin c_err <= 1'b1; c_n <= 8'd8; cs <= C_GAP; end          // > 128 clocks (N_CR 64)
    end
    C_RX: if (samp) begin
        c_rsp <= { c_rsp[46:0], cin };
        c_n <= c_n - 8'd1;
        if (c_n != 8'd1) c_c7 <= crc7s((c_n == ((c_rt == 2'd2) ? 8'd128 : 8'd47)) ? 7'd0 : c_c7, cin);     // (bit c_n - 1 arrives; the start bit is 0)
        if (c_rt == 2'd2 && c_n == 8'd47) csd <= { c_rsp[34:33], c_rsp[26:0] };  // c_rsp[i] = bit 47 + i
        if (c_n == 8'd1) begin cs <= C_BUSY; c_to <= 8'd0; c_tk <= 10'd0; end
    end
    C_BUSY: begin                                // the response is complete in c_rsp
        if (c_to == 8'd0 && c_crc && (c_c7 != 7'd0 || c_rsp[0] != 1'b1))
            c_err <= 1'b1;
        if (tk) c_tk <= c_tk + 10'd1;
        if (!c_bsy) begin c_n <= 8'd8; cs <= C_GAP; end
        else if (samp) begin
            if (c_to != 8'd2) c_to <= c_to + 8'd1;
            if (c_to == 8'd2 && din[0]) begin c_n <= 8'd8; cs <= C_GAP; end
            else if (c_tk >= TK_BUSY) begin c_err <= 1'b1; c_n <= 8'd8; cs <= C_GAP; end
        end else if (c_to == 8'd0) c_to <= 8'd1;     // (the CRC check above runs once)
    end
    C_GAP: if (fall) begin                       // N_RC: 8 clocks before the next command
        if (c_n == 8'd0) begin c_fin <= 1'b1; cs <= C_IDLE; end
        else c_n <= c_n - 8'd1;
    end
    default: cs <= C_IDLE;
    endcase
end

// ---------------------------------------------------------------- read data engine
reg         rx_arm;                              // main FSM: a read stream is open
localparam [2:0] R_WAIT = 3'd0, R_DATA = 3'd1, R_CRC = 3'd2, R_END = 3'd3;
reg  [2:0]  rs;
reg  [10:0] r_n;
reg  [31:0] r_sh;
reg  [15:0] r_c0, r_c1, r_c2, r_c3;
reg  [10:0] r_to;                                // ticks waiting for a block's start bit (while the clock runs)
reg         r_end, r_good, r_tmo;                // pulses: block end (r_good: CRC + end bit), start timeout
wire        rx_ending = samp && rs == R_END;
always @(posedge clk) begin
    rd_we <= 1'b0; r_end <= 1'b0; r_tmo <= 1'b0;
    if (!rst_n || !rx_arm) begin rs <= R_WAIT; r_to <= 11'd0; end
    else case (rs)
    R_WAIT: begin
        if (run && tk) r_to <= r_to + 11'd1;
        if (samp && din == 4'h0) begin
            rs <= R_DATA; r_n <= 11'd0; r_c0 <= 16'd0; r_c1 <= 16'd0; r_c2 <= 16'd0; r_c3 <= 16'd0;
        end else if (r_to >= (tries == 2'd3 ? { TK_RD[8:0], 2'b00 } : { 1'b0, TK_RD })) begin r_tmo <= 1'b1; r_to <= 11'd0; end   // (a block's last try: 4 times as long)
    end
    R_DATA, R_CRC: if (samp) begin
        r_c0 <= crc16(r_c0, din[0]); r_c1 <= crc16(r_c1, din[1]); r_c2 <= crc16(r_c2, din[2]); r_c3 <= crc16(r_c3, din[3]);
        r_n  <= r_n + 11'd1;
        if (rs == R_DATA) begin
            r_sh <= { r_sh[27:0], din };
            if (r_n[2:0] == 3'd7) begin
                rd_we <= 1'b1; rd_wa <= r_n[9:3];
                rd_wd <= { r_sh[3:0], din, r_sh[11:4], r_sh[19:12], r_sh[27:20] };   // byte 0 = first two nibbles
            end
            if (r_n == 11'd1023) rs <= R_CRC;
        end else if (r_n == 11'd1039) rs <= R_END;
    end
    R_END: if (samp) begin
        r_end  <= 1'b1;
        r_good <= din == 4'hF && r_c0 == 16'd0 && r_c1 == 16'd0 && r_c2 == 16'd0 && r_c3 == 16'd0;
        rs <= R_WAIT; r_to <= 11'd0;
    end
    default: rs <= R_WAIT;
    endcase
end
// stop the clock between blocks when the IDE side has no room (decided on the block's last sample, before the
// next rising edge; the card cannot start another block without clocks)
// (sys100 R2) lba + 1 in a register: a 32-bit carry was in front of the read limit's compare (-0.53 at 100 MHz). lba stands
// still for a whole block, so it has settled long before a block ends.
reg  [31:0] lba_1;
always @(posedge clk) lba_1 <= lba + 32'd1;
// synthesis translate_off
always @(posedge clk) if (rst_n && (rx_ending || r_end) && lba_1 !== lba + 32'd1) $display("[sd] ERROR %0t next block %h %h", $time, lba_1, lba);
// synthesis translate_on
wire [31:0] rx_next = (rx_ending || r_end) ? lba_1 : lba;     // (lba counts up at r_end)
assign park = m == M_RDRUN && cs == C_IDLE && (rs == R_WAIT || rx_ending) && !(rx_next < rd_limit);
// (no block arriving or just ended: its rd_done is out, a stop loses nothing)
assign rd_parked = park && rs == R_WAIT && !rx_ending && !r_end;

// ---------------------------------------------------------------- write data engine
reg         tx_go;                               // pulse from the main FSM
localparam [2:0] T_IDLE = 3'd0, T_START = 3'd1, T_DATA = 3'd2, T_CRC = 3'd3, T_END = 3'd4, T_REL = 3'd5,
                 T_STAT = 3'd6, T_BUSY = 3'd7;
reg  [2:0]  ts;
reg  [10:0] t_n;
reg  [15:0] t_c0, t_c1, t_c2, t_c3;
reg  [3:0]  t_st;
reg  [7:0]  t_to;                                // samples (CRC status wait)
reg  [9:0]  t_tk;                                // ticks (busy)
reg         t_fin, t_good;
wire [7:0]  t_byte = wr_rd[{ t_n[2:1], 3'b000 } +: 8];
wire [3:0]  t_nib  = t_n[0] ? t_byte[3:0] : t_byte[7:4];
assign wr_ra = t_n[9:3];
always @(posedge clk) begin
    t_fin <= 1'b0;
    if (!rst_n) begin ts <= T_IDLE; dat_oe <= 1'b0; dat_o <= 4'hF; end
    else case (ts)
    T_IDLE: if (tx_go) begin ts <= T_START; t_n <= 11'd0; end
    T_START: if (fall) begin
        dat_oe <= 1'b1; dat_o <= 4'h0; ts <= T_DATA;
        t_c0 <= 16'd0; t_c1 <= 16'd0; t_c2 <= 16'd0; t_c3 <= 16'd0;
    end
    T_DATA: if (fall) begin
        dat_o <= t_nib;
        t_c0 <= crc16(t_c0, t_nib[0]); t_c1 <= crc16(t_c1, t_nib[1]); t_c2 <= crc16(t_c2, t_nib[2]); t_c3 <= crc16(t_c3, t_nib[3]);
        t_n <= t_n + 11'd1;
        if (t_n == 11'd1023) begin ts <= T_CRC; t_n <= 11'd0; end
    end
    T_CRC: if (fall) begin
        dat_o <= { t_c3[15], t_c2[15], t_c1[15], t_c0[15] };
        t_c0 <= { t_c0[14:0], 1'b0 }; t_c1 <= { t_c1[14:0], 1'b0 }; t_c2 <= { t_c2[14:0], 1'b0 }; t_c3 <= { t_c3[14:0], 1'b0 };
        t_n <= t_n + 11'd1;
        if (t_n == 11'd15) ts <= T_END;
    end
    T_END: if (fall) begin dat_o <= 4'hF; ts <= T_REL; end                 // end bit
    T_REL: if (fall) begin dat_oe <= 1'b0; ts <= T_STAT; t_to <= 8'd0; t_st <= 4'd0; end
    T_STAT: if (samp) begin                      // CRC status: start 0, 3 bits (010 = accepted), end 1
        t_to <= t_to + 8'd1;
        if (t_st != 4'd0) begin
            t_st <= t_st + 4'd1;
            t_n  <= { t_n[9:0], din[0] };
            if (t_st == 4'd4) begin ts <= T_BUSY; t_to <= 8'd0; t_tk <= 10'd0; t_good <= { t_n[2:0], din[0] } == 4'b0101; end
        end else if (!din[0]) begin t_st <= 4'd1; t_n <= 11'd0; end
        else if (t_to[7]) begin t_good <= 1'b0; t_fin <= 1'b1; ts <= T_IDLE; end   // no status: failed
    end
    T_BUSY: begin
        if (tk) t_tk <= t_tk + 10'd1;
        if (samp) begin
            if (t_to != 8'd2) t_to <= t_to + 8'd1;
            if (t_to == 8'd2 && din[0]) begin t_fin <= 1'b1; ts <= T_IDLE; end
            else if (t_tk >= TK_BUSY) begin t_good <= 1'b0; t_fin <= 1'b1; ts <= T_IDLE; end
        end
    end
    default: ts <= T_IDLE;
    endcase
end

// ---------------------------------------------------------------- main FSM
wire [31:0] addr = ccs ? lba : { lba[22:0], 9'd0 };
// (status bits 23 and 22, COM_CRC_ERROR and ILLEGAL_COMMAND, are about the command before - the CMD12 of a read the card had
// already ended, say - not about this one: a card does not answer a command it could not read)
wire        r1_ok = c_rsp[45:40] == c_idx && c_rsp[39:32] == 8'd0 && c_rsp[29:27] == 3'd0 && c_rsp[24:21] == 4'd0;

// why the last block failed for good, for a register read over JTAG (docs/FLOPPY.md "A block the card does not send")
(* DONT_TOUCH = "TRUE" *) reg [31:0] why_lba, why_r1;
(* DONT_TOUCH = "TRUE" *) reg [3:0]  why;         // { set, no answer / bad CRC7, error status, no data (else: bad CRC16) }
always @(posedge clk)
    if (!rst_n) why <= 4'd0;
    else if (tries == 2'd3 && m == M_RDCMD && issued && c_fin && (c_err || !r1_ok)) begin
        why <= { 1'b1, c_err, !c_err, 1'b0 }; why_lba <= lba; why_r1 <= c_rsp[39:8];
    end else if (tries == 2'd3 && m == M_RDRUN && (r_tmo || (r_end && !r_good))) begin
        why <= { 3'b100, r_tmo }; why_lba <= lba; why_r1 <= c_rsp[39:8];
    end

assign ready   = (m == M_IDLE || m == M_FAIL || m == M_RDRUN || m == M_WRIDLE) && !recov && !issued && cs == C_IDLE;
assign rd_open = m == M_RDCMD || m == M_RDRUN || m == M_RDSTOP || (recov && !rec_wr);
assign wr_open = m == M_WRCMD || m == M_WRIDLE || m == M_WRBLK || m == M_WRSTOP || (recov && rec_wr);

task cmd(input [5:0] i, input [31:0] a, input [1:0] rt, input chk, input bsy);
    begin c_go <= 1'b1; c_idx <= i; c_arg <= a; c_rt <= rt; c_crc <= chk; c_bsy <= bsy; issued <= 1'b1; end
endtask

reg wr_done_d;
always @(posedge clk) wr_done_d <= wr_done;
always @(posedge clk) begin
    c_go <= 1'b0; tx_go <= 1'b0; init_done <= 1'b0; rd_done <= 1'b0; wr_done <= 1'b0;
    if (!rst_n) begin
        m <= M_PWR; pwr <= 7'd0; issued <= 1'b0; card_ok <= 1'b0; rx_arm <= 1'b0; stat_retries <= 16'd0;
        recov <= 1'b0; rec_wr <= 1'b0; ccs <= 1'b0; v2 <= 1'b0; rca <= 16'd0; csd_ok <= 1'b0;
    end else case (m)
    M_PWR: if (fall) begin pwr <= pwr + 7'd1; if (pwr == PWR_CLKS) begin m <= M_CMD0; if (!recov) card_ok <= 1'b0; end end
    M_CMD0: if (!issued) cmd(6'd0, 32'd0, 2'd0, 1'b0, 1'b0);
            else if (c_fin) begin issued <= 1'b0; m <= M_CMD8; end
    M_CMD8: if (!issued) cmd(6'd8, 32'h000001AA, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin
                issued <= 1'b0; polls <= 12'd0;
                v2 <= !c_err && c_rsp[19:8] == 12'h1AA;
                if (!c_err && c_rsp[19:8] != 12'h1AA) m <= M_FAIL; else m <= M_A55;
            end
    M_A55:  if (!issued) cmd(6'd55, 32'd0, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin issued <= 1'b0; m <= c_err ? M_FAIL : M_A41; end
    M_A41:  if (!issued) cmd(6'd41, v2 ? 32'h40FF8000 : 32'h00FF8000, 2'd1, 1'b0, 1'b0);
            else if (c_fin) begin
                issued <= 1'b0; polls <= polls + 12'd1;
                if (c_err || c_rsp[45:40] != 6'h3F) m <= M_FAIL;
                else if (c_rsp[39]) begin ccs <= c_rsp[38]; m <= M_CMD2; end          // powered up
                else if (polls == INIT_POLLS) m <= M_FAIL;
                else m <= M_A55;
            end
    M_CMD2: if (!issued) cmd(6'd2, 32'd0, 2'd2, 1'b0, 1'b0);
            else if (c_fin) begin issued <= 1'b0; m <= c_err ? M_FAIL : M_CMD3; end
    M_CMD3: if (!issued) cmd(6'd3, 32'd0, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin issued <= 1'b0; rca <= c_rsp[39:24]; m <= c_err ? M_FAIL : M_CMD9; end
    M_CMD9: if (!issued) cmd(6'd9, { rca, 16'd0 }, 2'd2, 1'b1, 1'b0);       // the CSD (no answer: on without it)
            else if (c_fin) begin issued <= 1'b0; csd_ok <= !c_err; m <= M_CMD7; end
    M_CMD7: if (!issued) cmd(6'd7, { rca, 16'd0 }, 2'd1, 1'b1, 1'b1);
            else if (c_fin) begin issued <= 1'b0; m <= (c_err || !r1_ok) ? M_FAIL : M_B55; end
    M_B55:  if (!issued) cmd(6'd55, { rca, 16'd0 }, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin issued <= 1'b0; m <= c_err ? M_FAIL : M_ACMD6; end
    M_ACMD6: if (!issued) cmd(6'd6, 32'd2, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin issued <= 1'b0; m <= (c_err || !r1_ok) ? M_FAIL : !ccs ? M_CMD16 : recov ? (rec_wr ? M_WRCMD : M_RDCMD) : M_IDLE;
                                  if (!c_err && r1_ok && ccs) begin card_ok <= 1'b1; init_done <= !recov; recov <= 1'b0; end end
    M_CMD16: if (!issued) cmd(6'd16, 32'd512, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin
                issued <= 1'b0; init_done <= !recov;
                if (c_err || !r1_ok) m <= M_FAIL;
                else begin card_ok <= 1'b1; recov <= 1'b0; m <= recov ? (rec_wr ? M_WRCMD : M_RDCMD) : M_IDLE; end
            end
    M_FAIL, M_IDLE: begin
        if (m == M_FAIL && recov) begin                          // (the card did not come back: the block failed)
            if (rec_wr) begin wr_done <= 1'b1; wr_ok <= 1'b0; end else begin rd_done <= 1'b1; rd_ok <= 1'b0; end
            recov <= 1'b0; m <= M_IDLE;
        end
        else if (m == M_FAIL && !issued) begin init_done <= 1'b1; card_ok <= 1'b0; m <= M_IDLE; end
        else if (req_init) begin m <= M_PWR; pwr <= 7'd0; card_ok <= 1'b0; csd_ok <= 1'b0; end
        else if (req_rd && card_ok) begin lba <= req_lba; tries <= 2'd0; m <= M_RDCMD; end
        else if (req_wr && card_ok) begin lba <= req_lba; tries <= 2'd0; m <= M_WRCMD; end
    end
    // ---- read stream
    M_RDCMD: if (!issued) begin cmd(6'd18, addr, 2'd1, 1'b1, 1'b0); rx_arm <= 1'b1; end
            else if (c_fin) begin
                issued <= 1'b0;
                if (c_err || !r1_ok) begin fail_after <= tries == 2'd3; m <= M_RDSTOP; end
                else m <= M_RDRUN;
            end
    M_RDRUN: begin
        if (r_end && r_good) begin rd_done <= 1'b1; rd_ok <= 1'b1; lba <= lba + 32'd1; tries <= 2'd0; end
        if (req_stop) begin rx_arm <= 1'b0; fail_after <= 1'b0; m <= M_STOP; end
        else if ((r_end && !r_good) || r_tmo) begin                  // bad block / no data: again from there
            rx_arm <= 1'b0; fail_after <= tries == 2'd3; m <= M_RDSTOP;
        end
    end
    M_RDSTOP, M_WRSTOP, M_STOP:                  // CMD12 (the R1b busy ends the stream)
        if (!issued) begin cmd(6'd12, 32'd0, 2'd1, 1'b0, 1'b1); rx_arm <= 1'b0; end
        else if (c_fin) begin
            issued <= 1'b0;
            if (m == M_STOP) m <= M_IDLE;
            else if (fail_after) begin
                m <= M_IDLE;
                if (m == M_RDSTOP) begin rd_done <= 1'b1; rd_ok <= 1'b0; end
                else begin wr_done <= 1'b1; wr_ok <= 1'b0; end
            end else begin
                tries <= tries + 2'd1; stat_retries <= stat_retries + 16'd1;
                if (tries == 2'd2) begin recov <= 1'b1; rec_wr <= m == M_WRSTOP; pwr <= 7'd0; m <= M_PWR; end
                else m <= (m == M_RDSTOP) ? M_RDCMD : M_WRCMD;
            end
        end
    // ---- write stream
    M_WRCMD: if (!issued) cmd(6'd25, addr, 2'd1, 1'b1, 1'b0);
            else if (c_fin) begin
                issued <= 1'b0;
                if (c_err || !r1_ok) begin fail_after <= tries == 2'd3; m <= M_WRSTOP; end
                else m <= M_WRIDLE;
            end
    M_WRIDLE: if (req_stop) begin fail_after <= 1'b0; m <= M_STOP; end
              else if (wr_avail && !wr_done && !wr_done_d) begin tx_go <= 1'b1; m <= M_WRBLK; end   // (wr_avail
              // may still count the block just finished for two clocks)
    M_WRBLK: if (t_fin) begin
                if (t_good) begin wr_done <= 1'b1; wr_ok <= 1'b1; lba <= lba + 32'd1; tries <= 2'd0; m <= M_WRIDLE; end
                else begin fail_after <= tries == 2'd3; m <= M_WRSTOP; end
            end
    default: m <= M_IDLE;
    endcase
end

endmodule
