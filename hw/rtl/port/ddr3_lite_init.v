// ddr3_lite_init: what LiteX's sdram_init() does in software, for a LiteDRAM core built without a CPU
// (third_party/litedram, DDR3_LITE): the DRAM's power-up and mode-register sequence through the core's control port
// (Wishbone, the CSRs of csr.csv), then read leveling through the native port, then the PC is let go (done).
//
//   1. software control; PHY reset; RESET# low 500 us, high with CKE low 500 us, CKE high; MR2 / MR3 / MR1 / MR0
//      (CL 6, BL 8) / ZQCL - the generated init_sequence() of sdram_phy.h; hardware control; init_done (the native
//      port is enabled by it)
//   2. a test line at TEST_LINE (above the 128 MB the PC uses; every beat different)
//   3. per byte lane (module 0 = DQ 7:0, the even bytes; 1 = DQ 15:8): for every read bitslip (0-7) the DQ input
//      delay from tap 0 to 31, the line read back at each - a 32-bit pass map; the bitslip with the widest window
//      wins, the delay goes to its middle (the maps were printed, "Mm Bb mmmmmmmm", until 5 Dec 2026: -LUTs)
//   4. "DDR3 M0 B b C cc W ww M1 B b C cc W ww OK\r\n" (or FAIL: a lane without a window of 4 taps), then done
// The UART is ours until done (uart_busy): the PC is held in reset until then.
module ddr3_lite_init #(
    parameter [23:0] TEST_LINE    = 24'hFF_FFF0,     // (16-byte lines: the last 256 bytes of 256 MB)
    parameter        CLKS_PER_BIT = 868,             // 100 MHz / 115200
    parameter        WAIT_SCALE   = 16               // cycles per WAIT unit (a simulation may shorten the waits)
)(
    input               clk,
    input               rst,
    // control port (Wishbone)
    output reg  [29:0]  wb_adr,
    output reg  [31:0]  wb_dat_w,
    output reg          wb_cyc,
    output              wb_stb,
    output              wb_we,
    output      [3:0]   wb_sel,
    input               wb_ack,
    // native port: the adapter's until done, ours before
    input               a_cmd_valid,
    output              a_cmd_ready,
    input               a_cmd_we,
    input       [23:0]  a_cmd_addr,
    input               a_wdata_valid,
    output              a_wdata_ready,
    input      [127:0]  a_wdata_data,
    input       [15:0]  a_wdata_we,
    output              a_rdata_valid,
    input               a_rdata_ready,
    output              n_cmd_valid,
    input               n_cmd_ready,
    output              n_cmd_we,
    output      [23:0]  n_cmd_addr,
    output              n_wdata_valid,
    input               n_wdata_ready,
    output     [127:0]  n_wdata_data,
    output      [15:0]  n_wdata_we,
    input               n_rdata_valid,
    output              n_rdata_ready,
    input      [127:0]  n_rdata_data,
    // status
    output reg          done,
    output reg          ok,
    output              uart_tx,
    output              uart_busy
);

function [127:0] pattern(input dummy);
    integer n; reg [7:0] b;
    begin
        for (n = 0; n < 8; n = n + 1) begin
            b = { n[2:0], ~n[2:0], 2'b10 } ^ (n[0] ? 8'h5A : 8'hA5);
            pattern[16*n +: 16] = { ~b, b };
        end
    end
endfunction
localparam [127:0] PAT = pattern(1'b0);

//------------------------------------------------------------------ the init program: { op, CSR byte address, data }
// op 0: write the CSR; 1: wait data * WAIT_SCALE cycles; 2: end
localparam [13:0] INIT_DONE = 14'h0000, INIT_ERROR = 14'h0004, PHY_RST = 14'h0800, DLY_SEL = 14'h0804,
                  RDLY_RST = 14'h0814, RDLY_INC = 14'h0818, BSLIP_RST = 14'h081C, BSLIP = 14'h0820,
                  RDPHASE = 14'h082C, WRPHASE = 14'h0830, DFII_CTL = 14'h1000, P0_CMD = 14'h1004, P0_ISSUE = 14'h1008,
                  P0_ADDR = 14'h100C, P0_BADDR = 14'h1010;
function [31:0] prog(input [5:0] i);
    case (i)
        0:  prog = { 2'd0, INIT_DONE, 16'h0000 };
        1:  prog = { 2'd0, INIT_ERROR, 16'h0000 };
        2:  prog = { 2'd0, RDPHASE, 16'd3 };
        3:  prog = { 2'd0, WRPHASE, 16'd3 };
        4:  prog = { 2'd0, DFII_CTL, 16'h0000 };            // software control, RESET# low, CKE low
        5:  prog = { 2'd0, PHY_RST, 16'd1 };
        6:  prog = { 2'd1, 14'd0, 16'd100 };
        7:  prog = { 2'd0, PHY_RST, 16'd0 };
        8:  prog = { 2'd1, 14'd0, 16'd3200 };               // RESET# low: 500 us (at 16 cycles per unit)
        9:  prog = { 2'd0, P0_ADDR, 16'h0000 };
        10: prog = { 2'd0, P0_BADDR, 16'h0000 };
        11: prog = { 2'd0, DFII_CTL, 16'h000C };            // ODT, RESET# high
        12: prog = { 2'd1, 14'd0, 16'd3200 };               // CKE low: 500 us
        13: prog = { 2'd0, DFII_CTL, 16'h000E };            // CKE, ODT, RESET#
        14: prog = { 2'd1, 14'd0, 16'd700 };
        15: prog = { 2'd0, P0_ADDR, 16'h0200 };  16: prog = { 2'd0, P0_BADDR, 16'd2 };   // MR2
        17: prog = { 2'd0, P0_CMD, 16'h000F };   18: prog = { 2'd0, P0_ISSUE, 16'd1 };
        19: prog = { 2'd0, P0_ADDR, 16'h0000 };  20: prog = { 2'd0, P0_BADDR, 16'd3 };   // MR3
        21: prog = { 2'd0, P0_CMD, 16'h000F };   22: prog = { 2'd0, P0_ISSUE, 16'd1 };
        23: prog = { 2'd0, P0_ADDR, 16'h0006 };  24: prog = { 2'd0, P0_BADDR, 16'd1 };   // MR1: DLL on, RZQ/6 drive, RTT 60
        25: prog = { 2'd0, P0_CMD, 16'h000F };   26: prog = { 2'd0, P0_ISSUE, 16'd1 };
        27: prog = { 2'd0, P0_ADDR, 16'h0520 };  28: prog = { 2'd0, P0_BADDR, 16'd0 };   // MR0: CL 6, BL 8, DLL reset
        29: prog = { 2'd0, P0_CMD, 16'h000F };   30: prog = { 2'd0, P0_ISSUE, 16'd1 };
        31: prog = { 2'd1, 14'd0, 16'd200 };
        32: prog = { 2'd0, P0_ADDR, 16'h0400 };  33: prog = { 2'd0, P0_BADDR, 16'd0 };   // ZQCL
        34: prog = { 2'd0, P0_CMD, 16'h0003 };   35: prog = { 2'd0, P0_ISSUE, 16'd1 };
        36: prog = { 2'd1, 14'd0, 16'd200 };
        37: prog = { 2'd0, DFII_CTL, 16'h0001 };            // hardware control
        38: prog = { 2'd0, INIT_DONE, 16'd1 };              // (enables the native port)
        39: prog = { 2'd1, 14'd0, 16'd20 };
        default: prog = { 2'd2, 30'd0 };
    endcase
endfunction

//------------------------------------------------------------------ native port mux
reg        lv;                                      // leveling owns the native port
reg        lv_cmd, lv_we, lv_wd;
assign n_cmd_valid   = done ? a_cmd_valid   : lv_cmd;
assign n_cmd_we      = done ? a_cmd_we      : lv_we;
assign n_cmd_addr    = done ? a_cmd_addr    : TEST_LINE;
assign n_wdata_valid = done ? a_wdata_valid : lv_wd;
assign n_wdata_data  = done ? a_wdata_data  : PAT;
assign n_wdata_we    = done ? a_wdata_we    : 16'hFFFF;
assign n_rdata_ready = done ? a_rdata_ready : 1'b1;
assign a_cmd_ready   = done && n_cmd_ready;
assign a_wdata_ready = done && n_wdata_ready;
assign a_rdata_valid = done && n_rdata_valid;

assign wb_stb = wb_cyc; assign wb_we = 1'b1; assign wb_sel = 4'hF;

reg        m_i;                                     // the lane being leveled
reg  [2:0] b_i;                                     // its bitslip
reg  [4:0] tap;
reg [31:0] map;
reg  [2:0] bb0, bb1;                                // best bitslip per lane
reg  [5:0] bw0, bw1, bc0, bc1;                      // its window width / centre

// a lane's bytes against the pattern
reg lane_ok;
integer k;
always @(*) begin
    lane_ok = 1'b1;
    for (k = 0; k < 8; k = k + 1)
        if (n_rdata_data[16*k + 8*m_i +: 8] != PAT[16*k + 8*m_i +: 8]) lane_ok = 1'b0;
end

//------------------------------------------------------------------ printing
reg  [5:0]  pr_i, pr_len;
reg         u_valid;
reg  [7:0]  u_data;
wire        u_ready;
uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (.clk(clk), .rst_n(~rst), .valid(u_valid), .data(u_data), .ready(u_ready), .tx(uart_tx));
assign uart_busy = ~done || ~u_ready;
function [7:0] hx(input [3:0] v); hx = v < 4'd10 ? 8'h30 + v : 8'h57 + v; endfunction

reg  [7:0] pc;
always @(*) begin
    pc = 8'h20;
    case (pr_i)
        0: pc = "D"; 1: pc = "D"; 2: pc = "R"; 3: pc = "3";
        5: pc = "M"; 6: pc = "0"; 8: pc = "B"; 9: pc = hx({ 1'b0, bb0 }); 11: pc = "C"; 12: pc = hx({ 2'd0, bc0[5:4] });
        13: pc = hx(bc0[3:0]); 15: pc = "W"; 16: pc = hx({ 2'd0, bw0[5:4] }); 17: pc = hx(bw0[3:0]);
        19: pc = "M"; 20: pc = "1"; 22: pc = "B"; 23: pc = hx({ 1'b0, bb1 }); 25: pc = "C"; 26: pc = hx({ 2'd0, bc1[5:4] });
        27: pc = hx(bc1[3:0]); 29: pc = "W"; 30: pc = hx({ 2'd0, bw1[5:4] }); 31: pc = hx(bw1[3:0]);
        33: pc = ok ? "O" : "F"; 34: pc = ok ? "K" : "A"; 35: pc = ok ? 8'h0D : "I"; 36: pc = ok ? 8'h0A : "L";
        37: pc = 8'h0D; 38: pc = 8'h0A;
        default: pc = 8'h20;
    endcase
end

//------------------------------------------------------------------ the sequence
localparam [4:0] S_PROG = 5'd0, S_CSR = 5'd1, S_WAIT = 5'd2, S_WCMD = 5'd3, S_WDATA = 5'd4, S_LANE = 5'd5,
                 S_SLIP = 5'd6, S_READ = 5'd7, S_RWAIT = 5'd8, S_INC = 5'd9, S_EVAL = 5'd10, S_PICK = 5'd11,
                 S_PRINT = 5'd12, S_NEXTB = 5'd13, S_APPLY = 5'd14, S_FINAL = 5'd15, S_DONE = 5'd16, S_GAP = 5'd17;
reg  [4:0]  st, ret;                                // ret: where a CSR write (S_CSR) returns to
reg  [5:0]  pi;
reg  [19:0] wcnt;
reg  [3:0]  rep;                                    // strobes still to write (bitslips / taps)
reg  [5:0]  ev_i, run, w, e;
reg  [2:0]  ap;                                     // apply step
reg  [5:0]  ap_n;
wire [31:0] pw = prog(pi);

task csr(input [13:0] a, input [15:0] d, input [4:0] r);
    begin wb_adr <= { 18'd0, a[13:2] }; wb_dat_w <= { 16'd0, d }; wb_cyc <= 1'b1; ret <= r; st <= S_CSR; end
endtask

always @(posedge clk) begin
    if (rst) begin
        st <= S_PROG; pi <= 6'd0; wb_cyc <= 1'b0; done <= 1'b0; ok <= 1'b0; lv_cmd <= 1'b0; lv_we <= 1'b0; lv_wd <= 1'b0;
        u_valid <= 1'b0; m_i <= 1'b0; b_i <= 3'd0; tap <= 5'd0; map <= 32'd0; ev_i <= 6'd0;
        bw0 <= 6'd0; bw1 <= 6'd0; bc0 <= 6'd0; bc1 <= 6'd0; bb0 <= 3'd0; bb1 <= 3'd0;
    end
    else begin
        if (u_valid && u_ready) u_valid <= 1'b0;
        case (st)
        S_PROG:  case (pw[31:30])
                     2'd0: begin csr(pw[29:16], pw[15:0], S_PROG); pi <= pi + 6'd1; end
                     2'd1: begin wcnt <= pw[15:0] * WAIT_SCALE; pi <= pi + 6'd1; st <= S_WAIT; end
                     default: begin lv_cmd <= 1'b1; lv_we <= 1'b1; st <= S_WCMD; end
                 endcase
        S_CSR:   if (wb_ack) begin wb_cyc <= 1'b0; st <= S_GAP; end
        S_GAP:   st <= ret;
        S_WAIT:  if (wcnt != 20'd0) wcnt <= wcnt - 20'd1; else st <= S_PROG;
        // the test line
        S_WCMD:  if (n_cmd_ready) begin lv_cmd <= 1'b0; lv_wd <= 1'b1; st <= S_WDATA; end
        S_WDATA: if (n_wdata_ready) begin lv_wd <= 1'b0; lv_we <= 1'b0; m_i <= 1'b0; st <= S_LANE; end
        // a lane: select it (its bitslip then counts up from b_i = 0)
        S_LANE:  begin b_i <= 3'd0; csr(DLY_SEL, m_i ? 16'd2 : 16'd1, S_SLIP); rep <= 4'd0; end
        // a bitslip: reset, b_i strobes, delay reset; then the tap scan
        S_SLIP:  begin
                     if (rep == 4'd0) begin rep <= 4'd1; csr(BSLIP_RST, 16'd1, S_SLIP); end
                     else if (rep <= { 1'b0, b_i }) begin rep <= rep + 4'd1; csr(BSLIP, 16'd1, S_SLIP); end
                     else begin rep <= 4'd0; tap <= 5'd0; map <= 32'd0; csr(RDLY_RST, 16'd1, S_READ); end
                 end
        S_READ:  begin lv_cmd <= 1'b1; if (lv_cmd && n_cmd_ready) begin lv_cmd <= 1'b0; st <= S_RWAIT; end end
        S_RWAIT: if (n_rdata_valid) begin
                     map[tap] <= lane_ok;
                     if (tap == 5'd31) begin ev_i <= 6'd0; st <= S_EVAL; end
                     else begin tap <= tap + 5'd1; csr(RDLY_INC, 16'd1, S_READ); end
                 end
        // the longest run of passing taps
        S_EVAL:  begin
                     if (ev_i == 6'd0) begin run <= map[0] ? 6'd1 : 6'd0; w <= 6'd0; e <= 6'd0; ev_i <= 6'd1; end
                     else if (ev_i < 6'd32) begin
                         if (map[ev_i[4:0]]) run <= run + 6'd1;
                         else begin run <= 6'd0; if (run > w) begin w <= run; e <= ev_i; end end
                         ev_i <= ev_i + 6'd1;
                     end
                     else begin if (run > w) begin w <= run; e <= 6'd32; end st <= S_PICK; end
                 end
        S_PICK:  begin
                     if (!m_i && w > bw0) begin bw0 <= w; bb0 <= b_i; bc0 <= e - w + (w >> 1); end
                     if ( m_i && w > bw1) begin bw1 <= w; bb1 <= b_i; bc1 <= e - w + (w >> 1); end
                     st <= S_NEXTB;
                 end
        S_PRINT: if (!u_valid) begin
                     if (pr_i > pr_len) st <= S_DONE;
                     else begin u_data <= pc; u_valid <= 1'b1; pr_i <= pr_i + 6'd1; end
                 end
        S_NEXTB: begin
                     if (b_i != 3'd7) begin b_i <= b_i + 3'd1; rep <= 4'd0; st <= S_SLIP; end
                     else begin ap <= 3'd0; st <= S_APPLY; end
                 end
        // this lane: its best bitslip and the middle of that window
        S_APPLY: case (ap)
                     3'd0: begin ap <= 3'd1; csr(BSLIP_RST, 16'd1, S_APPLY); ap_n <= { 3'd0, m_i ? bb1 : bb0 }; end
                     3'd1: if (ap_n != 6'd0) begin ap_n <= ap_n - 6'd1; csr(BSLIP, 16'd1, S_APPLY); end
                           else begin ap <= 3'd2; csr(RDLY_RST, 16'd1, S_APPLY); ap_n <= m_i ? bc1 : bc0; end
                     3'd2: if (ap_n != 6'd0) begin ap_n <= ap_n - 6'd1; csr(RDLY_INC, 16'd1, S_APPLY); end
                           else if (!m_i) begin m_i <= 1'b1; st <= S_LANE; end
                           else begin ok <= bw0 >= 6'd4 && bw1 >= 6'd4; st <= S_FINAL; end
                     default: st <= S_FINAL;
                 endcase
        S_FINAL: begin pr_len <= ok ? 6'd36 : 6'd38; pr_i <= 6'd0; st <= S_PRINT; end
        S_DONE:  if (u_ready && !u_valid) done <= 1'b1;
        default: st <= S_PROG;
        endcase
    end
end

endmodule
