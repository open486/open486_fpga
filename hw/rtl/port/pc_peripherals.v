// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's motherboard chips on the CPU's I/O bus (through io8_adapter: one byte port at a time).
//
//   port        device                          IRQ
//   0x00-0x0F   dma8237 (slave: channels 0-3)
//   0x20-0x21   pic8259 (master)
//   0x40-0x43   pit8254                         0
//   0x60, 0x64  kbc8042                         1 keyboard, 12 mouse
//   0x61        pit8254 (gate 2 / speaker, refresh toggle, OUT2)
//   0x70-0x71   rtc146818 (+ CMOS RAM)          8
//   0x80-0x8F   dma8237 (page registers; 0x80 is also the BIOS POST code port)
//   0x92        kbc8042 (fast A20 / reset)
//   0xA0-0xA1   pic8259 (slave)
//   0xC0-0xDF   dma8237 (master: channels 4-7)
//
// boot_config writes the CMOS image (dev 2) at power-up; later system resets keep the RTC's time and CMOS (warm).
// IRQs in: 3 NE2000, 5 Sound Blaster, 13 x87 (FERR#), 14 IDE. DMA: channel 1 / 5 to the Sound Blaster.
// The keyboard and the mouse (ps2_device) are on byte links to the 8042. A20 is not gated (always on).
module pc_peripherals #(
    parameter CLK_HZ = 50_000_000,
    parameter PIC    = 1                        // 0 (core 3, bus75): no PIC here - pc_soc has it on the CPU's clock, fed
                                                // from irq_lines; interrupt_do / interrupt_vector are 0, 20h-21h / A0h-A1h
                                                // read FFh
)(
    input               clk,
    input               rst_n,
    input               warm,                   // 1 after the first configuration: the RTC keeps its time and CMOS
                                                // (a PC's battery-backed clock is not reset; boot_config's RTC writes
                                                // apply only at power-up / bitstream load)

    // the CPU's I/O bus, already decoded to ports below 0x100
    input       [15:0]  io_address,
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    output              io_waitrequest,
    output              io_readdatavalid,
    output      [31:0]  io_readdata,

    // interrupts to the CPU
    output              interrupt_do,
    output      [7:0]   interrupt_vector,
    input               interrupt_done,
    output      [15:0]  irq_lines,              // the PIC's request lines (IRQ 0-15; 2 unused), as given to it

    // boot configuration
    input       [7:0]   cfg_dev,
    input       [15:0]  cfg_addr,
    input       [31:0]  cfg_data,
    input               cfg_write,

    // the keyboard and the mouse (ps2_device): byte links to the 8042
    output              kb_h_valid,
    output      [7:0]   kb_h_data,
    input               kb_d_valid,
    input       [7:0]   kb_d_data,
    output              kb_d_pop,
    output              ms_h_valid,
    output      [7:0]   ms_h_data,
    input               ms_d_valid,
    input       [7:0]   ms_d_data,
    output              ms_d_pop,

    input               irq_ide,                // IRQ 14 from the hdd
    input               irq_fpu,                // IRQ 13 from the x87 (FERR#)
    input               irq_net,                // IRQ 3 from the NE2000
    input               irq_sb,                 // IRQ 5 from the Sound Blaster

    // ISA DMA: the controller's memory master (one byte at a time) and channel 1 (SB16)
    output      [31:0]  dma_avm_address,
    output              dma_avm_read,
    output              dma_avm_write,
    output      [7:0]   dma_avm_writedata,
    input               dma_avm_waitrequest,
    input               dma_avm_readdatavalid,
    input       [7:0]   dma_avm_readdata,
    input               fd_dma_req,             // DMA channel 2 and IRQ 6: the floppy controller (fdc.v)
    output              fd_dma_ack,
    output              fd_dma_tc,
    input       [7:0]   fd_dma_writedata,
    input               irq_fdc,
    input               sb_dma_req,
    output              sb_dma_ack,
    output      [7:0]   sb_dma_readdata,
    input       [7:0]   sb_dma_writedata,
    // ISA 16-bit DMA channel 5 (dma16.v): its word memory master and the SB16 high DMA
    output      [31:0]  dw_avm_address,
    output              dw_avm_read,
    output              dw_avm_write,
    output      [15:0]  dw_avm_writedata,
    input               dw_avm_waitrequest,
    input               dw_avm_readdatavalid,
    input       [15:0]  dw_avm_readdata,
    input               sb_dma16_req,
    output              sb_dma16_ack,
    output      [15:0]  sb_dma16_readdata,
    input       [15:0]  sb_dma16_writedata,
    output              cpu_reset_req,          // 8042 / port 0x92 reset pulse (one cycle)
    output              speaker,
    // debug (PIC_DBG): { PIC master IMR ISR IRR, slave IMR ISR IRR, PIT IRQ 0 rising edges (running),
    //                    last byte written to 43h, last byte written to 20h }
    output      [71:0]  pic_dbg
);

// ---------------------------------------------------------------- 32 -> 8 bit
wire [15:0] p_address;
wire        p_read, p_write;
wire [7:0]  p_writedata;
reg  [7:0]  p_readdata;

io8_adapter adapter (
    .clk          (clk),
    .rst_n        (rst_n),
    .address      (io_address),
    .byteenable   (io_byteenable),
    .read         (io_read),
    .write        (io_write),
    .writedata    (io_writedata),
    .waitrequest  (io_waitrequest),
    .readdatavalid(io_readdatavalid),
    .readdata     (io_readdata),
    .p_address    (p_address),
    .p_read       (p_read),
    .p_write      (p_write),
    .p_writedata  (p_writedata),
    .p_readdata   (p_readdata)
);

// p_rd: the first cycle of a read (io8_adapter holds p_read two cycles and takes the data at the end of the second);
// our devices act on it and have their read data registered by the second
reg  p_read_q;
always @(posedge clk) p_read_q <= rst_n && p_read;
wire p_rd = p_read && !p_read_q;

wire sel_dma_slave  = p_address[15:4] == 12'h000;
wire sel_pic_master = p_address[15:1] == 15'h0010;     // 0x20-0x21
wire sel_pit        = p_address[15:2] == 14'h0010;     // 0x40-0x43
wire sel_ps2        = p_address[15:3] == 13'h000C;     // 0x60-0x67 (8042: 60h, 64h)
wire sel_61         = p_address == 16'h0061;           // timer 2 gate / speaker, refresh toggle
wire sel_rtc        = p_address[15:1] == 15'h0038;     // 0x70-0x71
wire sel_dma_page   = p_address[15:4] == 12'h008;
wire sel_sysctl     = p_address[15:4] == 12'h009;
wire sel_pic_slave  = p_address[15:1] == 15'h0050;     // 0xA0-0xA1
wire sel_dma_master = p_address[15:5] == 11'h006;      // 0xC0-0xDF

wire [7:0] rd_pic_master, rd_pit, rd_rtc, rd_pic_slave;

always @* begin
    p_readdata = 8'hFF;
    if      (sel_dma_slave)  p_readdata = rd_dma;
    else if (sel_pic_master) p_readdata = rd_pic_master;
    else if (sel_pit)        p_readdata = rd_pit;
    else if (sel_61)         p_readdata = rd_61;
    else if (sel_ps2)        p_readdata = rd_kbc;
    else if (sel_rtc)        p_readdata = rd_rtc;
    else if (sel_dma_page)   p_readdata = rd_dma;
    else if (sel_sysctl)     p_readdata = rd_kbc;
    else if (sel_pic_slave)  p_readdata = rd_pic_slave;
    else if (sel_dma_master) p_readdata = rd_dma;
end

// ---------------------------------------------------------------- devices
wire irq_pit, irq_rtc, irq_keyb, irq_mouse;

wire [47:0] pic_state;
assign irq_lines = { 1'b0, irq_ide, irq_fpu, irq_mouse, 3'd0, irq_rtc, 1'b0, irq_fdc, irq_sb, 1'b0, irq_net, 1'b0, irq_keyb, irq_pit };
generate if (PIC != 0) begin : g_pic
pic_pair pic_inst (
    .clk(clk), .rst_n(rst_n),
    .m_a0(p_address[0]), .m_wr(p_write && sel_pic_master), .m_rd(p_rd && sel_pic_master),
    .s_a0(p_address[0]), .s_wr(p_write && sel_pic_slave),  .s_rd(p_rd && sel_pic_slave),
    .wdata(p_writedata), .m_rdata(rd_pic_master), .s_rdata(rd_pic_slave),
    .irq(irq_lines),
    .interrupt_do(interrupt_do), .interrupt_vector(interrupt_vector), .interrupt_done(interrupt_done),
    .dbg_state(pic_state)
);
end else begin : g_nopic
assign interrupt_do = 1'b0;
assign interrupt_vector = 8'd0;
assign rd_pic_master = 8'hFF;
assign rd_pic_slave = 8'hFF;
assign pic_state = 48'd0;
end endgenerate
reg  [7:0]  pit_edges, last_43, last_20;
reg         irq_pit_d;
always @(posedge clk) begin
    if (!rst_n) begin pit_edges <= 8'd0; last_43 <= 8'd0; last_20 <= 8'd0; irq_pit_d <= 1'b0; end
    else begin
        irq_pit_d <= irq_pit;
        if (irq_pit && !irq_pit_d) pit_edges <= pit_edges + 8'd1;
        if (p_write && sel_pit && p_address[1:0] == 2'd3) last_43 <= p_writedata;
        if (p_write && sel_pic_master && !p_address[0]) last_20 <= p_writedata;
    end
end
assign pic_dbg = { pic_state, pit_edges, last_43, last_20 };

pit8254 #(.CLK_HZ(CLK_HZ)) pit_inst (
    .clk(clk), .rst_n(rst_n), .a(p_address[1:0]), .wr(p_write && sel_pit), .rd(p_rd && sel_pit), .wdata(p_writedata),
    .rdata(rd_pit), .p61_wr(p_write && sel_61), .p61_rdata(p61), .irq0(irq_pit), .speaker(speaker)
);
wire [7:0] p61;
reg  [7:0] rd_61;
always @(posedge clk) if (p_rd) rd_61 <= p61;

rtc146818 #(.CLK_HZ(CLK_HZ)) rtc_inst (
    .clk(clk), .rst_n(rst_n || warm), .a0(p_address[0]), .wr(p_write && sel_rtc), .rd(p_rd && sel_rtc),
    .wdata(p_writedata), .rdata(rd_rtc), .irq(irq_rtc),
    .mgmt_address(cfg_addr[7:0]), .mgmt_write(cfg_write && cfg_dev == 8'd2 && !warm), .mgmt_writedata(cfg_data)
);

// (PACE: 45000 clocks up to 60 MHz as before; SYS75: 0.9 ms = 67567 clocks, so the pace stays a PS/2 byte time)
kbc8042 #(.PACE(CLK_HZ > 60_000_000 ? CLK_HZ / 1111 : 45000)) kbc_inst (
    .clk(clk), .rst_n(rst_n), .a(p_address[7:0]), .wr(p_write && (sel_ps2 || sel_sysctl) && !sel_61),
    .rd(p_rd && (sel_ps2 || sel_sysctl) && !sel_61), .wdata(p_writedata), .rdata(rd_kbc),
    .irq1(irq_keyb), .irq12(irq_mouse), .reset_req(cpu_reset_req),
    .kb_h_valid(kb_h_valid), .kb_h_data(kb_h_data), .kb_d_valid(kb_d_valid), .kb_d_data(kb_d_data), .kb_d_pop(kb_d_pop),
    .ms_h_valid(ms_h_valid), .ms_h_data(ms_h_data), .ms_d_valid(ms_d_valid), .ms_d_data(ms_d_data), .ms_d_pop(ms_d_pop)
);
wire [7:0] rd_kbc;

dma8237 dma_inst (
    .clk(clk), .rst_n(rst_n), .a(p_address[4:0]), .s_sel(sel_dma_slave), .m_sel(sel_dma_master), .p_sel(sel_dma_page),
    .wr(p_write), .rd(p_rd && (sel_dma_slave || sel_dma_master || sel_dma_page)), .wdata(p_writedata), .rdata(rd_dma),
    .b_address(dma_avm_address), .b_read(dma_avm_read), .b_write(dma_avm_write), .b_writedata(dma_avm_writedata),
    .b_waitrequest(dma_avm_waitrequest), .b_readdatavalid(dma_avm_readdatavalid), .b_readdata(dma_avm_readdata),
    .w_address(dw_avm_address), .w_read(dw_avm_read), .w_write(dw_avm_write), .w_writedata(dw_avm_writedata),
    .w_waitrequest(dw_avm_waitrequest), .w_readdatavalid(dw_avm_readdatavalid), .w_readdata(dw_avm_readdata),
    .dreq2(fd_dma_req), .dack2(fd_dma_ack), .dtc2(fd_dma_tc), .dev_data2(fd_dma_writedata),
    .dreq1(sb_dma_req), .dack1(sb_dma_ack), .dack_data8(sb_dma_readdata), .dev_data8(sb_dma_writedata),
    .dreq5(sb_dma16_req), .dack5(sb_dma16_ack), .dack_data16(sb_dma16_readdata), .dev_data16(sb_dma16_writedata)
);
wire [7:0] rd_dma;

endmodule
