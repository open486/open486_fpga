// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's interrupt controllers: two 8259A (master at 20h, slave at A0h on the master's IR2) - pic_pair - and the
// CPU's side of INTA: interrupt_do / interrupt_vector / interrupt_done.
//
// pic8259: one 8259A. ICW1-ICW4 (edge / level triggered, single / cascade, AEOI), OCW1 mask, OCW2 EOI (non-specific,
// specific, the rotate forms, set priority, rotate in AEOI), OCW3 (read IRR / ISR, poll, special mask mode). Not
// modelled: special fully nested mode, buffered mode, 8080 mode - none of them is used on a PC.
// Requests are synchronous levels; edge mode latches a rising edge in IRR, and a request that falls again before the
// acknowledge is dropped (on a real 8259 that is the spurious IR7 case; here pic_pair delivers IR7 without setting it
// in service).
// Register reads: rd is the first cycle of a read; rdata is valid from the next cycle on (io8_adapter takes it at the
// end of the second).
module pic8259 #(
    parameter [4:0] BASE_RST = 5'h01                // vector base after reset (master 08h, slave 70h: as the BIOS sets)
)(
    input               clk,
    input               rst_n,
    input               a0,
    input               wr,
    input       [7:0]   wdata,
    input               rd,
    output reg  [7:0]   rdata,
    input       [7:0]   ir,                         // request lines
    output              int_o,                      // a request is to be delivered
    output      [2:0]   int_idx,                    // its IR number
    output reg  [4:0]   base,                       // ICW2[7:3]
    input               ack,                        // INTA: set ack_idx in service (or not: AEOI), drop its edge
    input       [2:0]   ack_idx,
    output      [23:0]  dbg                         // { IMR, ISR, IRR }
);

reg  [7:0] irr, isr, imr, ir_q;
reg  [2:0] lowp;                                    // the lowest-priority IR (rotation); 7 after initialization
reg        ltim, aeoi, rot_aeoi, smm, rr_isr, poll, single, ic4;
reg  [1:0] icw;                                     // initialization: the next ICW expected (0: none, 1: ICW2, 2: ICW3, 3: ICW4)

// priority: rotate so bit 0 is the highest-priority IR (lowp + 1), take the first set bit
function [7:0] rotr(input [7:0] v, input [2:0] n);
    rotr = (v >> n) | (v << (4'd8 - n));
endfunction
function [3:0] first(input [7:0] v);                // 0-7, 8 = none
    first = v[0] ? 4'd0 : v[1] ? 4'd1 : v[2] ? 4'd2 : v[3] ? 4'd3 :
            v[4] ? 4'd4 : v[5] ? 4'd5 : v[6] ? 4'd6 : v[7] ? 4'd7 : 4'd8;
endfunction
wire [2:0] top    = lowp + 3'd1;
wire [7:0] req    = irr & ~imr & ~isr;
wire [3:0] req_p  = first(rotr(req, top));
wire [3:0] isr_p  = first(rotr(isr, top));
assign int_o      = !req_p[3] && (smm || req_p < isr_p);
assign int_idx    = req_p[2:0] + top;
wire [2:0] isr_hi = isr_p[2:0] + top;              // the highest-priority IR in service (non-specific EOI)

// register writes
wire icw1 = wr && !a0 && wdata[4];
wire ocw2 = wr && !a0 && wdata[4:3] == 2'b00;
wire ocw3 = wr && !a0 && wdata[4:3] == 2'b01;
wire ocw1 = wr && a0 && icw == 2'd0;
wire eoi_ns = ocw2 && wdata[7:5] == 3'b001 || ocw2 && wdata[7:5] == 3'b101;   // 20h / A0h (rotate)
wire eoi_sp = ocw2 && wdata[6:5] == 2'b11;                                   // 60h+n / E0h+n (rotate)

// a poll read acknowledges like INTA
wire poll_rd = rd && poll;
wire do_ack  = ack || (poll_rd && int_o);
wire [2:0] a_idx = ack ? ack_idx : int_idx;
wire [7:0] a_bit = 8'd1 << a_idx;

always @(posedge clk) begin
    if (!rst_n) begin
        irr <= 8'h00; isr <= 8'h00; imr <= 8'hFF; ir_q <= 8'h00; lowp <= 3'd7; base <= BASE_RST;
        ltim <= 1'b0; aeoi <= 1'b0; rot_aeoi <= 1'b0; smm <= 1'b0; rr_isr <= 1'b0; poll <= 1'b0;
        single <= 1'b0; ic4 <= 1'b0; icw <= 2'd0; rdata <= 8'h00;
    end else begin
        ir_q <= ir;
        // IRR: level - follows the lines; edge - a rising edge sets it, a falling line clears it; INTA clears the
        // acknowledged one (edge mode: until the next edge)
        irr <= (irr & ir & ~(do_ack ? a_bit : 8'h00)) | (ltim ? ir : ir & ~ir_q);

        if (do_ack) begin
            if (!aeoi) isr <= isr | a_bit;
            else if (rot_aeoi) lowp <= a_idx;
        end

        if (rd) begin
            rdata <= poll ? { int_o, 4'd0, int_o ? int_idx : 3'd7 } : a0 ? imr : rr_isr ? isr : irr;
            poll  <= 1'b0;
        end

        if (icw1) begin
            ltim <= wdata[3]; single <= wdata[1]; ic4 <= wdata[0]; icw <= 2'd1;
            irr <= 8'h00; isr <= 8'h00; imr <= 8'h00; lowp <= 3'd7; aeoi <= 1'b0; rot_aeoi <= 1'b0; smm <= 1'b0;
            rr_isr <= 1'b0; poll <= 1'b0;
        end else if (wr && a0 && icw != 2'd0) begin
            case (icw)
            2'd1: begin base <= wdata[7:3]; icw <= !single ? 2'd2 : ic4 ? 2'd3 : 2'd0; end
            2'd2: icw <= ic4 ? 2'd3 : 2'd0;             // ICW3: the cascade wiring is fixed
            default: begin aeoi <= wdata[1]; icw <= 2'd0; end
            endcase
        end
        if (ocw1) imr <= wdata;
        if (ocw2) begin
            if (eoi_ns && isr != 8'h00) begin
                isr <= isr & ~(8'd1 << isr_hi);
                if (wdata[7]) lowp <= isr_hi;
            end
            if (eoi_sp) begin
                isr <= isr & ~(8'd1 << wdata[2:0]);
                if (wdata[7]) lowp <= wdata[2:0];
            end
            if (wdata[7:5] == 3'b110) lowp <= wdata[2:0];                 // C0h+n: set priority
            if (wdata[6:0] == 7'd0)   rot_aeoi <= wdata[7];               // 80h / 00h: rotate in AEOI on / off
        end
        if (ocw3) begin
            if (wdata[1]) rr_isr <= wdata[0];
            poll <= wdata[2];
            if (wdata[6]) smm <= wdata[5];
        end
    end
end

assign dbg = { imr, isr, irr };

endmodule

// The cascade and the CPU's interrupt handshake. interrupt_do rises with a request and interrupt_vector follows the
// best request until the CPU takes it; the CPU reads the vector when it takes the interrupt and pulses
// interrupt_done (INTA) the next cycle (cpu_core2: int_take -> int_ack). The acknowledge acts on the vector of the
// cycle before - the one the CPU read - so an IRQ arriving in between is not the one marked in service (the
// 19 Nov 2026 timer freeze, sim/pic_race). A request that went away gives the spurious IR7 (master, or slave
// through the master's IR2), which the acknowledge does not set in service.
module pic_pair (
    input               clk,
    input               rst_n,
    input               m_a0, m_wr, m_rd,           // master (20h-21h); *_rd: the first cycle of a read
    input               s_a0, s_wr, s_rd,           // slave (A0h-A1h)
    input       [7:0]   wdata,
    output      [7:0]   m_rdata,
    output      [7:0]   s_rdata,
    input       [15:0]  irq,                        // IRQ 0-15 (IRQ 2: the cascade, unused)
    output reg          interrupt_do,
    output reg  [7:0]   interrupt_vector,
    input               interrupt_done,
    output      [47:0]  dbg_state                   // { master IMR ISR IRR, slave IMR ISR IRR }
);

wire       m_int, s_int;
wire [2:0] m_idx, s_idx;
wire [4:0] m_base, s_base;
wire       done = interrupt_done;

// the vector (registered, like interrupt_do: both from the same cycle's requests), and as the CPU read it (the cycle
// before its acknowledge)
wire       casc  = m_idx == 3'd2;
reg        v_spur, v_vsl, v_sspur;                  // master spurious (IR7, nothing set in service) / from the slave /
                                                    // slave spurious (its IR7; the master's IR2 in service)
reg  [2:0] q_idx;
reg        q_spur, q_vsl, q_sspur;
always @(posedge clk) begin
    interrupt_vector <= (m_int && casc) ? { s_base, s_int ? s_idx : 3'd7 } : { m_base, m_int ? m_idx : 3'd7 };
    v_spur <= !m_int; v_vsl <= m_int && casc; v_sspur <= m_int && casc && !s_int;
    q_idx <= interrupt_vector[2:0]; q_spur <= v_spur; q_vsl <= v_vsl; q_sspur <= v_sspur;
end

// the slave's INT on the master's IR2 (registered), dropping for a cycle after the slave's acknowledge as it does
// during INTA on a real 8259: a further slave request then makes a new edge (the master's IR2 is edge triggered)
reg s_int_q;
always @(posedge clk) s_int_q <= rst_n && s_int && !(done && q_vsl);

pic8259 #(.BASE_RST(5'h01)) master (
    .clk(clk), .rst_n(rst_n), .a0(m_a0), .wr(m_wr), .wdata(wdata), .rd(m_rd), .rdata(m_rdata),
    .ir({ irq[7:3], s_int_q, irq[1:0] }), .int_o(m_int), .int_idx(m_idx), .base(m_base),
    .ack(done && !q_spur), .ack_idx(q_vsl ? 3'd2 : q_idx), .dbg(dbg_state[47:24])
);
pic8259 #(.BASE_RST(5'h0E)) slave (
    .clk(clk), .rst_n(rst_n), .a0(s_a0), .wr(s_wr), .wdata(wdata), .rd(s_rd), .rdata(s_rdata),
    .ir(irq[15:8]), .int_o(s_int), .int_idx(s_idx), .base(s_base),
    .ack(done && q_vsl && !q_sspur), .ack_idx(q_idx), .dbg(dbg_state[23:0])
);

// (the interrupt_hold input - c3_cross's clock-crossing sample of the vector - is gone: core 3's PIC is on its clock,
// bus75; core 2 always tied it 0)
always @(posedge clk) begin
    if (!rst_n)                                   interrupt_do <= 1'b0;
    else if (done || (m_wr && !m_a0 && wdata[4])) interrupt_do <= 1'b0;   // acknowledged / master ICW1
    else if (m_int)                               interrupt_do <= 1'b1;
end

endmodule
