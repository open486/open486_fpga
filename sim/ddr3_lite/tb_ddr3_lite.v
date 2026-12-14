`timescale 1ns / 100ps
// tb_ddr3_lite: ddr3_lite_app + ddr3_lite_init + LiteDRAM (third_party/litedram: A7DDRPHY, DDR3-800) against Micron's
// DDR3 model (DLL on: fully modelled), driven the way ddr3_bridge drives the MIG's app interface, every read
// checked against a reference memory (random traffic: data before / with / after its
// command, preempting reads, partial and fully-masked writes, lines over banks and rows).
// Run: sim/ddr3_lite/run.sh MODEL_DIR [+seed=N] [+n=N] [+model_data+DIR]
module tb_ddr3_lite;
reg osc = 0; always #5 osc = ~osc;                  // the board's 100 MHz
wire clk, user_rst, pll_locked, init_done_csr, init_error_csr;
wire rst = user_rst;

// ---------------------------------------------------------------- DUT
reg  [27:0]  app_addr; reg [2:0] app_cmd; reg app_en;
reg  [127:0] app_wdf_data; reg [15:0] app_wdf_mask; reg app_wdf_wren;
wire app_rdy, app_wdf_rdy, app_rd_data_valid; wire [127:0] app_rd_data;
wire        a_cmd_valid, a_cmd_ready, a_cmd_we, a_wdata_valid, a_wdata_ready, a_rdata_valid, a_rdata_ready;
wire [23:0] a_cmd_addr; wire [127:0] a_wdata_data; wire [15:0] a_wdata_we;
wire        n_cmd_valid, n_cmd_ready, n_cmd_we, n_wdata_valid, n_wdata_ready, n_rdata_valid, n_rdata_ready;
wire [23:0] n_cmd_addr; wire [127:0] n_wdata_data, n_rdata_data; wire [15:0] n_wdata_we;
wire [29:0] wb_adr; wire [31:0] wb_dat_w, wb_dat_r; wire wb_cyc, wb_stb, wb_we, wb_ack; wire [3:0] wb_sel;
wire        init_ok, init_fin, u_tx, u_busy;
ddr3_lite_app app (.clk(clk), .rst(rst),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
    .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data),
    .app_rd_data_valid(app_rd_data_valid),
    .cmd_valid(a_cmd_valid), .cmd_ready(a_cmd_ready), .cmd_we(a_cmd_we), .cmd_addr(a_cmd_addr),
    .wdata_valid(a_wdata_valid), .wdata_ready(a_wdata_ready), .wdata_data(a_wdata_data), .wdata_we(a_wdata_we),
    .rdata_valid(a_rdata_valid), .rdata_ready(a_rdata_ready), .rdata_data(n_rdata_data));
ddr3_lite_init #(.CLKS_PER_BIT(4)) init (.clk(clk), .rst(rst),
    .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_cyc(wb_cyc), .wb_stb(wb_stb), .wb_we(wb_we), .wb_sel(wb_sel), .wb_ack(wb_ack),
    .a_cmd_valid(a_cmd_valid), .a_cmd_ready(a_cmd_ready), .a_cmd_we(a_cmd_we), .a_cmd_addr(a_cmd_addr),
    .a_wdata_valid(a_wdata_valid), .a_wdata_ready(a_wdata_ready), .a_wdata_data(a_wdata_data), .a_wdata_we(a_wdata_we),
    .a_rdata_valid(a_rdata_valid), .a_rdata_ready(a_rdata_ready),
    .n_cmd_valid(n_cmd_valid), .n_cmd_ready(n_cmd_ready), .n_cmd_we(n_cmd_we), .n_cmd_addr(n_cmd_addr),
    .n_wdata_valid(n_wdata_valid), .n_wdata_ready(n_wdata_ready), .n_wdata_data(n_wdata_data), .n_wdata_we(n_wdata_we),
    .n_rdata_valid(n_rdata_valid), .n_rdata_ready(n_rdata_ready), .n_rdata_data(n_rdata_data),
    .done(init_fin), .ok(init_ok), .uart_tx(u_tx), .uart_busy(u_busy));
wire [13:0] addr; wire [2:0] ba; wire ras_n, cas_n, we_n, cs_n, cke, odt, reset_n, ck_p, ck_n; wire [1:0] dm, dqs_p, dqs_n; wire [15:0] dq;
litedram_core ddr (.clk(osc), .rst(1'b0), .pll_locked(pll_locked), .user_clk(clk), .user_rst(user_rst),
    .init_done(init_done_csr), .init_error(init_error_csr),
    .ddram_a(addr), .ddram_ba(ba), .ddram_ras_n(ras_n), .ddram_cas_n(cas_n), .ddram_we_n(we_n), .ddram_cs_n(cs_n),
    .ddram_dm(dm), .ddram_dq(dq), .ddram_dqs_p(dqs_p), .ddram_dqs_n(dqs_n), .ddram_clk_p(ck_p), .ddram_clk_n(ck_n),
    .ddram_cke(cke), .ddram_odt(odt), .ddram_reset_n(reset_n),
    .user_port_native_0_cmd_valid(n_cmd_valid), .user_port_native_0_cmd_ready(n_cmd_ready), .user_port_native_0_cmd_we(n_cmd_we),
    .user_port_native_0_cmd_addr(n_cmd_addr), .user_port_native_0_wdata_valid(n_wdata_valid),
    .user_port_native_0_wdata_ready(n_wdata_ready), .user_port_native_0_wdata_data(n_wdata_data),
    .user_port_native_0_wdata_we(n_wdata_we), .user_port_native_0_rdata_valid(n_rdata_valid),
    .user_port_native_0_rdata_ready(n_rdata_ready), .user_port_native_0_rdata_data(n_rdata_data),
    .wb_ctrl_adr(wb_adr), .wb_ctrl_dat_w(wb_dat_w), .wb_ctrl_dat_r(wb_dat_r), .wb_ctrl_sel(wb_sel), .wb_ctrl_cyc(wb_cyc),
    .wb_ctrl_stb(wb_stb), .wb_ctrl_ack(wb_ack), .wb_ctrl_we(wb_we), .wb_ctrl_cti(3'd0), .wb_ctrl_bte(2'd0), .wb_ctrl_err());
defparam mem.DEBUG = 0;
ddr3 mem (.rst_n(reset_n), .ck(ck_p), .ck_n(ck_n), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
    .dm_tdqs(dm), .ba(ba), .addr(addr), .dq(dq), .dqs(dqs_p), .dqs_n(dqs_n), .tdqs_n(), .odt(odt));
reg init_seen = 0;
always @(posedge clk) if(init_fin && !init_seen) begin init_seen = 1; $display("INIT %s at %0d ns", init_ok ? "OK" : "FAIL", $time); end
// ---------------------------------------------------------------- traffic and reference
integer seed = 1, nops = 2000, amask = 63;   // +amask=N: line index bits used (1:0 column, 3:2 bank, 5:4 row)
reg nomask = 0, noalt = 0, noskew = 0, seq = 0, rdonly_ovl = 0;   // +seq: one operation at a time; +rdovl: reads overlap, writes wait for them     // +nomask: full-line writes only; +noalt: no preempting reads; +noskew: data with its command
initial begin void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", nops)); void'($value$plusargs("amask=%d", amask));
    nomask = $test$plusargs("nomask"); noalt = $test$plusargs("noalt"); noskew = $test$plusargs("noskew"); seq = $test$plusargs("seq"); rdonly_ovl = $test$plusargs("rdovl"); end
// 64 lines: column line 0-3, bank 0-3, row 0-3 (the core's row / bank / column mapping: bank 13:11, row 28:14)
function [27:0] line_addr(input [5:0] i);
    reg [31:0] b; begin b = { 16'd0, i[5:4], 14'd0 } | { 18'd0, i[3:2], 11'd0 } | { 26'd0, i[1:0], 4'd0 }; line_addr = b[28:1]; end
endfunction
reg  [127:0] ref_mem [0:63];
reg  [127:0] exp_q [0:255]; reg [7:0] exp_wr = 0, exp_rd = 0;
integer i, done_ops = 0, reads = 0, writes = 0, preempts = 0, errors = 0, cyc = 0;
reg have, is_wr, cmd_taken, data_taken, alt_now; reg [5:0] cur, alt; reg [127:0] wdata; reg [15:0] wmask;
integer cmd_wait, data_wait;
function [127:0] merge(input [127:0] old, input [127:0] d, input [15:0] m);
    integer k; begin merge = old; for(k = 0; k < 16; k = k + 1) if(!m[k]) merge[8*k +: 8] = d[8*k +: 8]; end
endfunction
initial for(i = 0; i < 64; i = i + 1) ref_mem[i] = 128'd0;
// (the DRAM model starts unknown: the first pass writes every line in full)
integer init_line = 0;
// (the request lines change at the falling edge only: driven combinationally from the state the rising-edge block
//  updates with blocking assignments, they raced the DUT's own sampling at that edge)
always @(negedge clk) begin
    alt_now  = have && ~cmd_taken && ~data_taken && ~is_wr && cmd_wait == 0 && ($random(seed) % 6 == 0) && init_line >= 64 && ~noalt;
    app_en   = have && ~cmd_taken && cmd_wait == 0;
    app_cmd  = (alt_now || ~is_wr) ? 3'b001 : 3'b000;
    app_addr = line_addr(alt_now ? alt : cur);
    app_wdf_wren = have && is_wr && ~data_taken && data_wait == 0;
    app_wdf_data = wdata; app_wdf_mask = wmask;
end
always @(posedge clk) if(~rst) begin
    cyc = cyc + 1;
    if(app_rd_data_valid) begin
        if(exp_rd == exp_wr) begin $display("ERROR: read data with no read outstanding"); errors = errors + 1; end
        else begin
            if(app_rd_data !== exp_q[exp_rd]) begin
                if(errors < 10) $display("ERROR %0d: read got %h expected %h", cyc, app_rd_data, exp_q[exp_rd]);
                errors = errors + 1;
            end
            exp_rd = exp_rd + 1;
        end
    end
    if(have) begin
        if(app_en && app_rdy) begin
            if(alt_now) begin exp_q[exp_wr] = ref_mem[alt]; exp_wr = exp_wr + 1; preempts = preempts + 1; end
            else begin cmd_taken = 1; if(~is_wr) begin exp_q[exp_wr] = ref_mem[cur]; exp_wr = exp_wr + 1; end end
        end
        if(app_wdf_wren && app_wdf_rdy) data_taken = 1;
        if(cmd_wait > 0) cmd_wait = cmd_wait - 1;
        if(data_wait > 0) data_wait = data_wait - 1;
        if(cmd_taken && (~is_wr || data_taken)) begin
            if(is_wr) begin ref_mem[cur] = merge(ref_mem[cur], wdata, wmask); writes = writes + 1; end else reads = reads + 1;
            have = 0; done_ops = done_ops + 1;
        end
    end
    if(~have && done_ops < nops + 64 && (exp_wr - exp_rd) < 8'd4 && ~(seq && exp_wr != exp_rd)) begin
        have = 1; cmd_taken = 0; data_taken = 0;
        if(init_line < 64) begin cur = init_line; is_wr = 1; wmask = 16'h0000; init_line = init_line + 1; cmd_wait = 0; data_wait = 0; end
        else begin
            cur = $random(seed) & amask; alt = $random(seed) & amask; is_wr = ($random(seed) % 5) < 2;
            if(rdonly_ovl && is_wr && exp_wr != exp_rd) begin have = 0; init_line = init_line; end
            case($random(seed) & 3) 0: wmask = 16'h0000; 1: wmask = $random(seed); 2: wmask = 16'hFFFF; default: wmask = 16'h00FF; endcase
            // the data before, with or after the command
            case($random(seed) & 3) 0: begin cmd_wait = 2; data_wait = 0; end 1: begin cmd_wait = 0; data_wait = 3; end
                                    default: begin cmd_wait = 0; data_wait = 0; end endcase
            if(nomask) wmask = 16'h0000;
            if(noskew) begin cmd_wait = 0; data_wait = 0; end
        end
        wdata = { $random(seed), $random(seed), $random(seed), $random(seed) };
    end
    if(done_ops >= nops + 64 && exp_rd == exp_wr && ~have) begin
        $display("%s: %0d reads, %0d writes, %0d preempting reads, %0d errors, %0d cycles", errors ? "FAIL" : "PASS",
                 reads, writes, preempts, errors, cyc);
        $finish;
    end
end
initial begin have = 0; cmd_wait = 0; data_wait = 0; end
// the leveling report (the init engine's UART text, decoded)
always @(posedge clk) if(init.u_valid && init.u_ready) $write("%c", init.u_data);
initial begin #60000000; $display("FAIL: TIMEOUT (%0d ops, %0d reads outstanding)", done_ops, exp_wr - exp_rd); $finish; end
endmodule
