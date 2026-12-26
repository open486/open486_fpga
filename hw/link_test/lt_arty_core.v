// PCI link test, the Arty's side without its clocks and I/O cells (lt_arty_top.v): registers behind the USB-UART.
//
//   'R' a            -> 4 bytes, LSB first
//   'W' a d0 d1 d2 d3 -> 'K'
//
//   0 ID 4C540001h    1 link clock, kHz         2 control: 0 up run, 1 same, 2 wire mode, 20:3 wire word, 31 reset the up MMCM
//   3 status: 0 / 1 MMCM locked (down / up), 2 phase busy, 3 phase failed, 4 sideband busy
//   4 phase: 0 = up (else down), 1 = later (else earlier), 31:16 steps      5 phase steps per clock period
//   6 up error words  7 up words  8 up lanes in error  9 up raw word
//   10 sideband: write 15:0 = command, starts a frame; 11-14 = its answer, bits 31:0 first
module lt_arty_core #(
    parameter CLKS_PER_BIT = 100,               // 1 Mbaud at 100 MHz
    parameter SB_HALF      = 64,                // sideband half period, clocks
    parameter KHZ          = 50000,
    parameter STEPS        = 1120
)(
    input               clk,                    // 100 MHz
    input               rx,
    output              tx,

    input               tx_clk,                 // the link clock
    output     [17:0]   dn,
    input               up_ck,                  // the bridge's clock, phase-shifted
    input      [9:0]    up,

    input               lock_dn, lock_up,
    output              rst_up,
    output reg          ps_en_dn = 0, ps_en_up = 0,
    output reg          ps_inc = 0,
    input               ps_done_dn, ps_done_up,

    output reg          sb_clk = 0, sb_en = 0, sb_mosi = 0,
    input               sb_miso
);
reg  [31:0] ctl = 32'h8000_0000;
assign rst_up = ctl[31];

// ---- the link
(* ASYNC_REG = "TRUE" *) reg [1:0] same_s = 0, wire_s = 0;
always @(posedge tx_clk) begin same_s <= { same_s[0], ctl[1] }; wire_s <= { wire_s[0], ctl[2] }; end
lt_tx #(.N(18)) txp (.clk(tx_clk), .same(same_s[1]), .wire_mode(wire_s[1]), .wire_word(ctl[20:3]), .q(dn));

wire [9:0]  u_raw, u_lanes;
wire [31:0] u_err, u_words;                     // read while frozen (run = 0), so no crossing logic
lt_rx #(.N(10)) rxp (.clk(up_ck), .d(up), .run(ctl[0]), .raw(u_raw), .lanes(u_lanes), .err(u_err), .words(u_words));

// ---- UART and registers
reg  [7:0] por = 0;
wire       rst_n = &por;
always @(posedge clk) if (!rst_n) por <= por + 8'd1;

wire       rv, trdy;
wire [7:0] rd;
reg        tv = 0;
reg  [31:0] out = 0;
reg  [2:0] left = 0;                            // answer bytes to send
uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) urx (.clk(clk), .rst_n(rst_n), .rx(rx), .valid(rv), .data(rd));
uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) utx (.clk(clk), .rst_n(rst_n), .valid(tv), .data(out[7:0]), .ready(trdy), .tx(tx));

reg  [2:0]  st = 0;                             // 0 command, 1 address, 2-5 data
reg         wr = 0;
reg  [3:0]  adr = 0;
reg  [31:0] wd = 0;
reg         we = 0, re = 0;

reg  [15:0] ps_left = 0;
reg         ps_up = 0, ps_wait = 0, ps_fail = 0;
reg  [9:0]  ps_to = 0;
reg         sb_busy = 0;
reg  [127:0] sb_r = 0;
(* ASYNC_REG = "TRUE" *) reg [1:0] ld_s = 0, lu_s = 0;

always @(posedge clk) begin
    ld_s <= { ld_s[0], lock_dn }; lu_s <= { lu_s[0], lock_up };
    we <= 1'b0; re <= 1'b0;
    if (!rst_n) st <= 3'd0;
    else if (rv) case (st)
        3'd0: if (rd == "R" || rd == "W") begin wr <= rd == "W"; st <= 3'd1; end
        3'd1: begin adr <= rd[3:0]; st <= wr ? 3'd2 : 3'd0; re <= !wr; end
        default: begin
            wd <= { rd, wd[31:8] };
            st <= (st == 3'd5) ? 3'd0 : st + 3'd1;
            we <= st == 3'd5;
        end
    endcase

    if (we && adr == 4'd2) ctl <= wd;

    // answers
    tv <= 1'b0;
    if (we) begin out <= "K"; left <= 3'd1; end
    else if (re) begin
        left <= 3'd4;
        case (adr)
            4'd0:  out <= 32'h4C54_0001;
            4'd1:  out <= KHZ;
            4'd2:  out <= ctl;
            4'd3:  out <= { 27'd0, sb_busy, ps_fail, ps_left != 0 || ps_wait, lu_s[1], ld_s[1] };
            4'd5:  out <= STEPS;
            4'd6:  out <= u_err;
            4'd7:  out <= u_words;
            4'd8:  out <= { 22'd0, u_lanes };
            4'd9:  out <= { 22'd0, u_raw };
            4'd11: out <= sb_r[31:0];
            4'd12: out <= sb_r[63:32];
            4'd13: out <= sb_r[95:64];
            4'd14: out <= sb_r[127:96];
            default: out <= 32'd0;
        endcase
    end else if (left != 0 && trdy && !tv) tv <= 1'b1;
    else if (tv && trdy) begin out <= { 8'd0, out[31:8] }; left <= left - 3'd1; end
end

// ---- phase steps: one PSEN, wait for its PSDONE (12 clocks), up to the count. No answer (no clock): give up.
always @(posedge clk) begin
    ps_en_dn <= 1'b0; ps_en_up <= 1'b0;
    if (we && adr == 4'd4) begin
        ps_up <= wd[0]; ps_inc <= wd[1]; ps_left <= wd[31:16]; ps_fail <= 1'b0;
    end else if (ps_wait) begin
        ps_to <= ps_to + 10'd1;
        if (ps_up ? ps_done_up : ps_done_dn) ps_wait <= 1'b0;
        else if (&ps_to) begin ps_wait <= 1'b0; ps_left <= 16'd0; ps_fail <= 1'b1; end
    end else if (ps_left != 0) begin
        ps_en_dn <= !ps_up; ps_en_up <= ps_up;
        ps_wait <= 1'b1; ps_to <= 10'd0; ps_left <= ps_left - 16'd1;
    end
end

// ---- sideband frame: 128 bits, the command in the last 16
(* ASYNC_REG = "TRUE" *) reg [1:0] mi_s = 0;
reg [15:0]  sb_div = 0;
reg [8:0]   sb_n = 0;                           // half periods
reg [127:0] sb_o = 0;
always @(posedge clk) begin
    mi_s <= { mi_s[0], sb_miso };
    if (!sb_busy) begin
        sb_div <= 16'd0; sb_n <= 9'd0;
        if (we && adr == 4'd10) begin
            sb_busy <= 1'b1; sb_en <= 1'b1;
            sb_mosi <= 1'b0; sb_o <= { 112'd0, wd[15:0] };
        end
    end else if (sb_div != SB_HALF - 1) sb_div <= sb_div + 16'd1;
    else begin
        sb_div <= 16'd0;
        sb_n   <= sb_n + 9'd1;
        if (sb_n == 9'd257)      sb_busy <= 1'b0;                   // one period with enable low before the next
        else if (sb_n == 9'd256) begin sb_en <= 1'b0; sb_mosi <= 1'b0; end
        else if (!sb_n[0])       begin sb_clk <= 1'b1; sb_r <= { sb_r[126:0], mi_s[1] }; end
        else                     begin sb_clk <= 1'b0; sb_o <= sb_o << 1; sb_mosi <= sb_o[126]; end
    end
end
endmodule
