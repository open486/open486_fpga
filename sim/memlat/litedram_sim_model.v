// litedram_sim_model (memlat, simulation only): the board's DDR3 path below ddr3_bridge as it is built (DDR3_LITE):
// ddr3_lite_app -> ddr3_lite_init -> litedram_core (LiteDRAM's real controller: crossbar, bank machines, refresher,
// multiplexer, the PHY's DFI timing), with the Xilinx primitives stubbed (xil_stubs.v). No DRAM is attached: the
// controller's timing (tRCD / tRP / tRAS / CL / CWL / refresh / read-write turnaround, the PHY's read latency) is
// LiteDRAM's own logic and exact; the data comes from a shadow memory at the native port (`mem`, 16-byte lines, as
// mig_app_model's): a read takes its line when the controller accepts the command (ddr3_lite_app sends no command
// before the last write's data has gone), a write's bytes go in when the controller takes its data.
// The MIG app interface and `mem` / `init_calib_complete` match mig_app_model, so tb_pc_soc swaps one for the other.
module litedram_sim_model #(
    parameter APP_ADDR_WIDTH = 28,
    parameter LINE_BITS      = 24
)(
    input                       clk100,         // the board's 100 MHz (LiteDRAM's PLL input)
    output                      ui_clk,
    output                      ui_rst,
    output                      init_calib_complete,
    input  [APP_ADDR_WIDTH-1:0] app_addr,
    input  [2:0]                app_cmd,
    input                       app_en,
    output                      app_rdy,
    input  [127:0]              app_wdf_data,
    input  [15:0]               app_wdf_mask,
    input                       app_wdf_wren,
    input                       app_wdf_end,
    output                      app_wdf_rdy,
    output [127:0]              app_rd_data,
    output                      app_rd_data_end,
    output                      app_rd_data_valid
);

reg [127:0] mem [0:(1 << LINE_BITS) - 1];
integer i;
initial for (i = 0; i < (1 << LINE_BITS); i = i + 1) mem[i] = 128'd0;

wire        l_cmd_valid, l_cmd_ready, l_cmd_we, l_wdata_valid, l_wdata_ready, l_rdata_valid, l_rdata_ready;
wire [23:0] l_cmd_addr; wire [127:0] l_wdata_data; wire [15:0] l_wdata_we;
wire        n_cmd_valid, n_cmd_ready, n_cmd_we, n_wdata_valid, n_wdata_ready, n_rdata_valid, n_rdata_ready;
wire [23:0] n_cmd_addr; wire [127:0] n_wdata_data, n_rdata_raw; wire [15:0] n_wdata_we;
reg  [127:0] n_rdata_data;
wire [29:0] lwb_adr; wire [31:0] lwb_dat_w, lwb_dat_r; wire lwb_cyc, lwb_stb, lwb_we, lwb_ack; wire [3:0] lwb_sel;
wire        lite_done, lite_ok, init_done_c, init_error_c, pll_locked;

assign init_calib_complete = lite_done;
assign app_rd_data_end = app_rd_data_valid;

ddr3_lite_app ddr_app (.clk(ui_clk), .rst(ui_rst),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
    .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data),
    .app_rd_data_valid(app_rd_data_valid),
    .cmd_valid(l_cmd_valid), .cmd_ready(l_cmd_ready), .cmd_we(l_cmd_we), .cmd_addr(l_cmd_addr),
    .wdata_valid(l_wdata_valid), .wdata_ready(l_wdata_ready), .wdata_data(l_wdata_data), .wdata_we(l_wdata_we),
    .rdata_valid(l_rdata_valid), .rdata_ready(l_rdata_ready), .rdata_data(n_rdata_data));
ddr3_lite_init #(.CLKS_PER_BIT(4), .WAIT_SCALE(1)) ddr_init (.clk(ui_clk), .rst(ui_rst),
    .wb_adr(lwb_adr), .wb_dat_w(lwb_dat_w), .wb_cyc(lwb_cyc), .wb_stb(lwb_stb), .wb_we(lwb_we), .wb_sel(lwb_sel), .wb_ack(lwb_ack),
    .a_cmd_valid(l_cmd_valid), .a_cmd_ready(l_cmd_ready), .a_cmd_we(l_cmd_we), .a_cmd_addr(l_cmd_addr),
    .a_wdata_valid(l_wdata_valid), .a_wdata_ready(l_wdata_ready), .a_wdata_data(l_wdata_data), .a_wdata_we(l_wdata_we),
    .a_rdata_valid(l_rdata_valid), .a_rdata_ready(l_rdata_ready),
    .n_cmd_valid(n_cmd_valid), .n_cmd_ready(n_cmd_ready), .n_cmd_we(n_cmd_we), .n_cmd_addr(n_cmd_addr),
    .n_wdata_valid(n_wdata_valid), .n_wdata_ready(n_wdata_ready), .n_wdata_data(n_wdata_data), .n_wdata_we(n_wdata_we),
    .n_rdata_valid(n_rdata_valid), .n_rdata_ready(n_rdata_ready), .n_rdata_data(n_rdata_data),
    .done(lite_done), .ok(lite_ok), .uart_tx(), .uart_busy());
wire [13:0] d_a; wire [2:0] d_ba; wire [1:0] d_dm; wire [15:0] d_dq; wire [1:0] d_dqs_p, d_dqs_n;
litedram_core core (.clk(clk100), .rst(1'b0), .pll_locked(pll_locked), .user_clk(ui_clk), .user_rst(ui_rst),
    .init_done(init_done_c), .init_error(init_error_c),
    .ddram_a(d_a), .ddram_ba(d_ba), .ddram_ras_n(), .ddram_cas_n(), .ddram_we_n(),
    .ddram_cs_n(), .ddram_dm(d_dm), .ddram_dq(d_dq), .ddram_dqs_p(d_dqs_p), .ddram_dqs_n(d_dqs_n),
    .ddram_clk_p(), .ddram_clk_n(), .ddram_cke(), .ddram_odt(), .ddram_reset_n(),
    .user_port_native_0_cmd_valid(n_cmd_valid), .user_port_native_0_cmd_ready(n_cmd_ready), .user_port_native_0_cmd_we(n_cmd_we),
    .user_port_native_0_cmd_addr(n_cmd_addr), .user_port_native_0_wdata_valid(n_wdata_valid),
    .user_port_native_0_wdata_ready(n_wdata_ready), .user_port_native_0_wdata_data(n_wdata_data),
    .user_port_native_0_wdata_we(n_wdata_we), .user_port_native_0_rdata_valid(n_rdata_valid),
    .user_port_native_0_rdata_ready(n_rdata_ready), .user_port_native_0_rdata_data(n_rdata_raw),
    .wb_ctrl_adr(lwb_adr), .wb_ctrl_dat_w(lwb_dat_w), .wb_ctrl_dat_r(lwb_dat_r), .wb_ctrl_sel(lwb_sel), .wb_ctrl_cyc(lwb_cyc),
    .wb_ctrl_stb(lwb_stb), .wb_ctrl_ack(lwb_ack), .wb_ctrl_we(lwb_we), .wb_ctrl_cti(3'd0), .wb_ctrl_bte(2'd0), .wb_ctrl_err());

// ---- shadow memory at the native port
localparam QD = 64;
reg [LINE_BITS-1:0] wq [0:QD-1];
reg [127:0]         rq [0:QD-1];
integer wq_w = 0, wq_r = 0, rq_w = 0, b;
integer rq_r = 0;                              // (nonblocking: the read data is sampled at the same edge)
always @* n_rdata_data = rq[rq_r % QD];
always @(posedge ui_clk) begin
    if (n_cmd_valid && n_cmd_ready) begin
        if (n_cmd_we) begin wq[wq_w % QD] = n_cmd_addr[LINE_BITS-1:0]; wq_w = wq_w + 1; end
        else begin
            if (wq_w != wq_r) $display("[lite] WARNING: read accepted while a write's data is outstanding");
            rq[rq_w % QD] = mem[n_cmd_addr[LINE_BITS-1:0]]; rq_w = rq_w + 1;
        end
    end
    if (n_wdata_valid && n_wdata_ready) begin
        for (b = 0; b < 16; b = b + 1)
            if (n_wdata_we[b]) mem[wq[wq_r % QD]][b*8 +: 8] = n_wdata_data[b*8 +: 8];
        wq_r = wq_r + 1;
    end
end
always @(posedge ui_clk) if (n_rdata_valid) rq_r <= rq_r + 1;

endmodule
