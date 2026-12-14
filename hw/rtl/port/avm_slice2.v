// Avalon-MM register slice for a master's commands (timing, C3p1: the DMA arbiter's grant reached the blitter's
// registers through 27 logic levels). A 2-entry FIFO of commands (read / write beats with their address, burst count,
// byte enables, data); the master's waitrequest is "FIFO full", a register. Each accepted beat is replayed to the
// slave in order; read data and readdatavalid are not buffered (they go straight back to the master, in order).
// Full throughput: with the slave accepting every cycle the FIFO stays at one entry. 'pend' = beats not yet accepted
// by the slave (the master's own "done" must wait for them, e.g. the blitter's busy bit).
module avm_slice2 #(
    parameter AW = 32, DW = 32, BW = 3
)(
    input               clk,
    input               rst_n,
    input  [AW-1:0]     m_address,
    input  [DW/8-1:0]   m_byteenable,
    input  [BW-1:0]     m_burstcount,
    input               m_read,
    input               m_write,
    input  [DW-1:0]     m_writedata,
    output              m_waitrequest,
    output [AW-1:0]     s_address,
    output [DW/8-1:0]   s_byteenable,
    output [BW-1:0]     s_burstcount,
    output              s_read,
    output              s_write,
    output [DW-1:0]     s_writedata,
    input               s_waitrequest,
    output              pend
);
localparam EW = AW + DW/8 + BW + 2 + DW;
reg [EW-1:0] e0, e1;
reg [1:0]    n;
wire push = (m_read || m_write) && n != 2'd2;
wire pop  = n != 2'd0 && !s_waitrequest;
wire [EW-1:0] in = { m_read, m_write, m_address, m_byteenable, m_burstcount, m_writedata };
assign m_waitrequest = n == 2'd2;
// (T59) only read / write are gated by n: the address and the rest straight from e0 (n was in front of the bus's
// slave select, the memory mux and the DDR3 bridge's address compares - -0.71 ns at 58.8 MHz). With n = 0 they hold
// the last command's values, which nothing reads without a read / write.
wire [EW-1:0] e0_g = n != 2'd0 ? e0 : {EW{1'b0}};
assign { s_read, s_write } = e0_g[EW-1:EW-2];
assign { s_address, s_byteenable, s_burstcount, s_writedata } = e0[EW-3:0];
assign pend = n != 2'd0;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin n <= 2'd0; e0 <= {EW{1'b0}}; e1 <= {EW{1'b0}}; end
    else begin
        case ({ push, pop })
            2'b10: begin if (n == 2'd0) e0 <= in; else e1 <= in; n <= n + 2'd1; end
            2'b01: begin e0 <= e1; n <= n - 2'd1; end
            2'b11: begin if (n == 2'd1) e0 <= in; else begin e0 <= e1; e1 <= in; end end
            default: ;
        endcase
    end
end
endmodule
