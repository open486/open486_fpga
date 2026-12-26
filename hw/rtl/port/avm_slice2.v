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
localparam EW = AW + DW/8 + BW + DW;
// (sys100 G3) two entries used in turn (wp / rp) instead of a shifting pair: the slave's waitrequest - the late signal
// here - now moves only n, rp and the head's read / write bits; it was the enable and the data select of both entries
// (~140 flip-flops, -0.49 at 100 MHz). Same commands in the same cycles.
reg [EW-1:0] e0, e1;
reg [1:0]    n;
reg          wp, rp;                            // the entry the next command goes to / the head
reg [1:0]    h_rw, t_rw;                        // { read, write } of the head (0 when empty) and of the second command
wire push = (m_read || m_write) && n != 2'd2;
wire pop  = n != 2'd0 && !s_waitrequest;
wire [EW-1:0] in = { m_address, m_byteenable, m_burstcount, m_writedata };
assign m_waitrequest = n == 2'd2;
// (T59) only read / write are 0 without a command; the address and the rest are then whatever the entry holds, which
// nothing reads without a read / write.
assign { s_read, s_write } = h_rw;
assign { s_address, s_byteenable, s_burstcount, s_writedata } = rp ? e1 : e0;
assign pend = n != 2'd0;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin n <= 2'd0; wp <= 1'b0; rp <= 1'b0; h_rw <= 2'd0; t_rw <= 2'd0; e0 <= {EW{1'b0}}; e1 <= {EW{1'b0}}; end
    else begin
        // the free entry follows the input; it counts once push moves wp on
        if (n != 2'd2 && !wp) e0 <= in;
        if (n != 2'd2 &&  wp) e1 <= in;
        if (n != 2'd2) t_rw <= { m_read, m_write };
        if (push) wp <= !wp;
        if (pop)  rp <= !rp;
        if (n == 2'd0 || pop) h_rw <= (n == 2'd2) ? t_rw : { m_read, m_write };
        case ({ push, pop })
            2'b10:   n <= n + 2'd1;
            2'b01:   n <= n - 2'd1;
            default: ;
        endcase
    end
end
endmodule
