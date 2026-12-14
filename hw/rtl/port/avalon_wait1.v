// Connects an Avalon-MM master (read/write held while waitrequest is high, read data
// returned with readdatavalid) to a slave that expects Qsys's readWaitTime 1 /
// writeWaitTime 0: a read is held for exactly two cycles and the data is taken at the end
// of the second, a write takes one cycle. This is what the Qsys interconnect did between
// the hdd, driver_sd and the CPU's I/O bus.
//
// Writes pass straight through (no wait). Reads: waitrequest is high in the first cycle
// and low in the second; the data sampled at the end of the second cycle comes back with
// readdatavalid in the next cycle.
module avalon_wait1 #(
    parameter DW = 32
)(
    input               clk,
    input               rst_n,

    input               m_read,
    input               m_write,
    output              m_waitrequest,
    output reg          m_readdatavalid,
    output reg [DW-1:0] m_readdata,

    output              s_read,
    output              s_write,
    input      [DW-1:0] s_readdata
);

reg second;                                     // second cycle of a read

assign s_read        = m_read;
assign s_write       = m_write;
assign m_waitrequest = m_read && !second;

always @(posedge clk) begin
    if (!rst_n) begin
        second          <= 1'b0;
        m_readdatavalid <= 1'b0;
    end else begin
        m_readdatavalid <= m_read && second;
        if (m_read && second) m_readdata <= s_readdata;
        second <= m_read && !second;
    end
end

endmodule

// avalon_wait1r (sys100 V3): avalon_wait1 with the slave's inputs registered - read / write, address, byte enables,
// write data reach the slave one clock later, so the CPU's I/O bus decode no longer runs into the slave's logic in
// the same clock (ide_sd: byte enables -> data pointer -> reply ROM, -0.90 at 100 MHz). The slave still sees a read
// for exactly two clocks and a write for one; a read takes one clock more (waitrequest high for two), a write none.
module avalon_wait1r #(
    parameter DW = 32, AW = 1
)(
    input               clk,
    input               rst_n,

    input               m_read,
    input               m_write,
    input      [AW-1:0] m_address,
    input      [3:0]    m_byteenable,
    input      [DW-1:0] m_writedata,
    output              m_waitrequest,
    output reg          m_readdatavalid,
    output reg [DW-1:0] m_readdata,

    output reg          s_read,
    output reg          s_write,
    output reg [AW-1:0] s_address,
    output reg [3:0]    s_byteenable,
    output reg [DW-1:0] s_writedata,
    input      [DW-1:0] s_readdata
);

reg [1:0] rph;                                  // clock of the read: 0, 1 (slave's first), 2 (its second, taken)
assign m_waitrequest = m_read && rph != 2'd2;

always @(posedge clk) begin
    if (!rst_n) begin
        rph <= 2'd0; s_read <= 1'b0; s_write <= 1'b0; m_readdatavalid <= 1'b0;
    end else begin
        rph             <= (m_read && rph != 2'd2) ? rph + 2'd1 : 2'd0;
        s_read          <= m_read && rph != 2'd2;
        s_write         <= m_write;
        m_readdatavalid <= m_read && rph == 2'd2;
    end
    if (m_read && rph == 2'd2) m_readdata <= s_readdata;
    s_address <= m_address; s_byteenable <= m_byteenable; s_writedata <= m_writedata;
end

endmodule
