// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's 8254 timer (ports 40h-43h) and port 61h's timer / speaker bits.
//   counter 0: IRQ 0 (gate high);  counter 1: the refresh counter (gate high, OUT unused);
//   counter 2: the speaker (gate = 61h bit 0; OUT -> 61h bit 5, and the speaker with 61h bit 1).
// All six modes, binary / BCD, LSB / MSB / both, the counter latch command and the read-back command (status and
// count). The 1.193182 MHz input clock is CLK_HZ divided by a fractional accumulator (exact on average).
// Port 61h reads { 0, 0, OUT2, refresh toggle (every 15 us), the written bits 3:0 }.
// Register reads: rd is the first cycle of a read; rdata is valid from the next cycle on.
module pit8254 #(
    parameter CLK_HZ = 50_000_000
)(
    input               clk,
    input               rst_n,
    input       [1:0]   a,                      // 40h-43h
    input               wr,
    input               rd,
    input       [7:0]   wdata,
    output reg  [7:0]   rdata,
    input               p61_wr,                 // port 61h
    output      [7:0]   p61_rdata,
    output              irq0,
    output              speaker
);

// ---------------------------------------------------------------- 1.193182 MHz
localparam [31:0] F = 1193182;
reg signed [28:0] acc;                          // (-CLK_HZ .. F: one adder; its sign says a tick is due)
reg        tick;                                // one clk per PIT clock
always @(posedge clk) begin
    if (!rst_n) begin acc <= 29'sd0; tick <= 1'b0; end
    else begin acc <= acc + (acc[28] ? $signed(F[28:0]) : $signed(F[28:0] - CLK_HZ[28:0])); tick <= !acc[28]; end
end

// ---------------------------------------------------------------- port 61h
reg [3:0] p61;                                  // { -, -, speaker data enable, gate 2 } as written
reg [4:0] rf_cnt;
reg       rf_tog;
always @(posedge clk) begin
    if (!rst_n) begin p61 <= 4'd0; rf_cnt <= 5'd0; rf_tog <= 1'b0; end
    else begin
        if (p61_wr) p61 <= wdata[3:0];
        if (tick) begin
            rf_cnt <= (rf_cnt == 5'd17) ? 5'd0 : rf_cnt + 5'd1;
            if (rf_cnt == 5'd17) rf_tog <= ~rf_tog;
        end
    end
end
wire [2:0] out;
assign p61_rdata = { 2'b00, out[2], rf_tog, p61 };
assign irq0      = out[0];
assign speaker   = out[2] && p61[1];

// ---------------------------------------------------------------- counters
wire       ctl    = wr && a == 2'd3;
wire       rback  = ctl && wdata[7:6] == 2'b11;
wire [7:0] cd [0:2];
genvar i;
generate for (i = 0; i < 3; i = i + 1) begin : g_cnt
    pit_ctr c (
        .clk(clk), .rst_n(rst_n), .tick(tick), .gate(i == 2 ? p61[0] : 1'b1),
        .ctl(ctl && wdata[7:6] == i),
        .rb_count(rback && !wdata[5] && wdata[i + 1]), .rb_status(rback && !wdata[4] && wdata[i + 1]),
        .wr(wr && a == i), .rd(rd && a == i), .wdata(wdata), .rdata(cd[i]), .out(out[i])
    );
end endgenerate

always @(posedge clk) if (rd) rdata <= (a == 2'd3) ? 8'hFF : cd[a];

endmodule

// One 8254 counter. tick: the PIT clock (the count changes on it, gate is sampled on it).
module pit_ctr (
    input               clk,
    input               rst_n,
    input               tick,
    input               gate,
    input               ctl,                    // control word for this counter (wdata)
    input               rb_count,               // read-back: latch the count
    input               rb_status,              // read-back: latch the status
    input               wr,
    input               rd,                     // the first cycle of a read (rdata: the byte it reads, pit8254 registers it)
    input       [7:0]   wdata,
    output      [7:0]   rdata,
    output reg          out
);

reg  [2:0]  mode;
reg         bcd;
reg  [1:0]  rw;                                 // 1 LSB, 2 MSB, 3 LSB then MSB
reg  [15:0] cr, ce, ol;                         // count register, counting element, output latch
reg         ol_full, ol_hi;                     // a count is latched; (rw 3) its LSB has been read
reg  [7:0]  st;                                 // latched status
reg         st_full;
reg         wr_hi;                              // (rw 3) the LSB has been written
reg         rd_hi;                              // (rw 3) unlatched reads: the LSB has been read
reg         nullc;                              // a count was written and is not in CE yet
reg         armed;                              // a new count is to be loaded on the next tick (modes 0, 2, 3, 4)
reg         trig;                               // a gate rising edge since the last tick
reg         gate_q;
reg         run;                                // CE holds a count (counting)
reg         odd_wait;                           // mode 3, odd count: the extra clock with OUT high; modes 4 / 5: strobed

wire        m0 = mode == 3'd0, m1 = mode == 3'd1, m2 = mode[1:0] == 2'd2, m3 = mode[1:0] == 2'd3,
            m4 = mode == 3'd4, m5 = mode == 3'd5;

// decrement by one, binary or BCD
function [15:0] dec(input [15:0] v, input b);
    reg [3:0] d0, d1, d2, d3;
    begin
        if (!b) dec = v - 16'd1;
        else begin
            d0 = v[3:0]; d1 = v[7:4]; d2 = v[11:8]; d3 = v[15:12];
            if (d0 != 0) d0 = d0 - 1; else begin d0 = 9;
            if (d1 != 0) d1 = d1 - 1; else begin d1 = 9;
            if (d2 != 0) d2 = d2 - 1; else begin d2 = 9;
            if (d3 != 0) d3 = d3 - 1; else d3 = 9; end end end
            dec = { d3, d2, d1, d0 };
        end
    end
endfunction
wire [15:0] ce1 = dec(ce, bcd);
wire [15:0] ce2 = dec(ce1, bcd);
wire [15:0] cr_even = { cr[15:1], 1'b0 };       // mode 3 counts in steps of two (binary; BCD: as the 8254, approx.)

// a count written completely (the byte now completes it)
wire w_done = wr && (rw != 2'd3 || wr_hi);

// reads: status first if latched, then the latched count, else the counting element
wire [15:0] rv     = ol_full ? ol : ce;
wire        rv_hi  = (rw == 2'd2) || (rw == 2'd3 && (ol_full ? ol_hi : rd_hi));
assign      rdata  = st_full ? st : rv_hi ? rv[15:8] : rv[7:0];

always @(posedge clk) begin
    if (!rst_n) begin
        mode <= 3'd0; bcd <= 1'b0; rw <= 2'd1; cr <= 16'd0; ce <= 16'd0; ol <= 16'd0; ol_full <= 1'b0; ol_hi <= 1'b0;
        st <= 8'd0; st_full <= 1'b0; wr_hi <= 1'b0; rd_hi <= 1'b0; nullc <= 1'b0; armed <= 1'b0; trig <= 1'b0;
        gate_q <= 1'b0; run <= 1'b0; odd_wait <= 1'b0; out <= 1'b0;
    end else begin
        gate_q <= gate;
        if (gate && !gate_q) trig <= 1'b1;

        // ---- reads
        if (rd) begin
            if (st_full) st_full <= 1'b0;
            else if (ol_full) begin
                if (rw == 2'd3 && !ol_hi) ol_hi <= 1'b1;
                else begin ol_full <= 1'b0; ol_hi <= 1'b0; end
            end else if (rw == 2'd3) rd_hi <= !rd_hi;
        end
        // ---- latches (a second latch before the first is read is ignored)
        if ((rb_count || (ctl && wdata[5:4] == 2'b00)) && !ol_full) begin ol <= ce; ol_full <= 1'b1; ol_hi <= 1'b0; end
        if (rb_status && !st_full) begin st <= { out, nullc, rw, mode, bcd }; st_full <= 1'b1; end

        // ---- PIT clock: load, count, OUT
        if (tick) begin
            trig <= gate && !gate_q;            // (an edge in this very clock counts for the next tick)
            if ((armed && (m0 || m4 || ((m2 || m3) && !run))) || ((m1 || m5) && trig && (armed || run)) ||
                ((m2 || m3) && trig && run)) begin
                // load CE: a new count (software modes), a gate trigger (1, 5; it restarts 2, 3)
                ce <= m3 ? cr_even : cr; run <= 1'b1; armed <= 1'b0; nullc <= 1'b0; odd_wait <= 1'b0;
                if (m1) out <= 1'b0;
                if (m2 || m3) out <= 1'b1;
            end else if (run) begin
                case (1'b1)
                m0: if (gate) begin ce <= ce1; if (ce == 16'd1) out <= 1'b1; end
                m1: begin ce <= ce1; if (ce == 16'd1) out <= 1'b1; end
                m2: if (gate) begin
                        if (ce == 16'd1) begin ce <= cr; out <= 1'b1; nullc <= 1'b0; end      // reload (the new count, if any)
                        else begin ce <= ce1; if (ce == 16'd2) out <= 1'b0; end
                    end
                m3: if (gate) begin
                        if (odd_wait) begin odd_wait <= 1'b0; out <= 1'b0; ce <= cr_even; nullc <= 1'b0; end
                        else if (ce == 16'd2) begin
                            if (out && cr[0]) odd_wait <= 1'b1;                                 // odd: one more clock high
                            else begin out <= !out; ce <= cr_even; nullc <= 1'b0; end
                        end else ce <= ce2;
                    end
                // modes 4 / 5: OUT low for the one clock at 0, once per count / trigger (the count then wraps on)
                m4: if (gate) begin ce <= ce1; out <= !(ce == 16'd1 && !odd_wait); if (ce == 16'd1) odd_wait <= 1'b1; end
                default: begin ce <= ce1; out <= !(ce == 16'd1 && !odd_wait); if (ce == 16'd1) odd_wait <= 1'b1; end
                endcase
            end
            if ((m2 || m3) && !gate) out <= 1'b1;
        end

        // ---- writes (after the tick: a control word or count written now takes effect from the next tick)
        if (ctl && wdata[5:4] != 2'b00) begin
            rw <= wdata[5:4]; mode <= wdata[3:1]; bcd <= wdata[0];
            out <= wdata[3:1] != 3'd0; nullc <= 1'b1; run <= 1'b0; armed <= 1'b0; wr_hi <= 1'b0; rd_hi <= 1'b0;
            ol_full <= 1'b0; ol_hi <= 1'b0; st_full <= 1'b0; odd_wait <= 1'b0;
        end
        if (wr) begin
            case (rw)
            2'd1: cr <= { 8'd0, wdata };
            2'd2: cr <= { wdata, 8'd0 };
            default: if (!wr_hi) cr[7:0] <= wdata; else cr[15:8] <= wdata;
            endcase
            if (rw == 2'd3) wr_hi <= !wr_hi;
            if (m0) begin
                out <= 1'b0;
                if (rw == 2'd3 && !wr_hi) run <= 1'b0;                  // mode 0: the LSB stops the count
            end
            if (w_done) begin
                nullc <= 1'b1;
                // modes 0 / 4: load on the next tick (restart); 2 / 3: the next period (or now, if not running);
                // 1 / 5: on the next gate trigger
                if (m0 || m4 || ((m2 || m3) && !run)) armed <= 1'b1;
                if (m1 || m5) armed <= 1'b1;
                if (m0 || m4) run <= 1'b0;
            end
        end
    end
end

endmodule
