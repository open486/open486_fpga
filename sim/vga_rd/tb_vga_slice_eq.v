// tb_vga_slice_eq (sys100 V4): vga_core behind pc_soc's two register slices (avm_slice2 on the memory window and
// on the DDR3 master: vslice / gslice) against vga_core alone - generated from tb_vga_rd_eq.v (same operation list,
// drivers, DDR models and checks; each driver issues its next operation, port accesses included, the clock after
// the previous one was taken). sim/vga_rd/run_slice.sh
// vga_core against its previous copy (vga_core_old: a one-line read cache, no prefetch): one list of random
// operations - mode switches (text odd/even, chain-4, planar), sequencer / graphics register writes (map mask,
// write / read mode, rotate / function, set/reset, compare, bit mask, read map, character maps -> font reloads),
// memory writes and reads in A0000-BFFFF (single and bursts; runs of sequential reads at the mode's stride, writes
// into the lines just read or about to be prefetched), port reads - run through each DUT by its own driver (each
// waits for its DUT), each DUT on its own DDR model (random waitrequest runs of 1-8 clocks, random read latency; a read returns memory as
// of its acceptance). Every memory / port read's data (the bytes asked for), the final VGA memory (DDR) and the final
// font copy (after both finished their reloads) must be equal. sim/vga_rd/run.sh
`timescale 1ns/1ps
module tb_vga_slice_eq;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
localparam N = `NOPS;
localparam [31:0] BASE = 32'h0900_0000;

// ---- the operation list: kind 0 mem write, 1 mem read, 2 port write (byte), 3 port read (byte)
reg [1:0]  ok [0:N-1];
reg [31:0] oa [0:N-1];
reg [31:0] od [0:N-1];
reg [3:0]  ob [0:N-1];
reg [2:0]  oc [0:N-1];
reg [5:0]  og [0:N-1];

`define DUT(K, MOD) \
reg [31:0] m_a``K; reg [3:0] m_be``K; reg m_rd``K = 0, m_wr``K = 0; reg [31:0] m_wd``K; reg [2:0] m_bc``K; \
wire m_wait``K, m_rv``K; wire [31:0] m_q``K; \
reg [15:0] i_a``K; reg [3:0] i_be``K; reg i_rd``K = 0, i_wr``K = 0; reg [31:0] i_wd``K; \
wire i_wait``K, i_rv``K; wire [31:0] i_q``K; \
wire [31:0] d_a``K, d_wd``K; wire [3:0] d_be``K; wire d_rd``K, d_wr``K; wire [2:0] d_bc``K; \
reg d_wait``K = 1; reg d_rv``K = 0; reg [31:0] d_q``K; \
reg [13:0] f_ra``K = 0; wire [7:0] f_q``K; \
MOD u``K (.clk(clk), .rst_n(rst_n), \
  .m_address(m_a``K), .m_byteenable(m_be``K), .m_read(m_rd``K), .m_write(m_wr``K), .m_writedata(m_wd``K), \
  .m_burstcount(m_bc``K), .m_waitrequest(m_wait``K), .m_readdatavalid(m_rv``K), .m_readdata(m_q``K), \
  .i_address(i_a``K), .i_byteenable(i_be``K), .i_read(i_rd``K), .i_write(i_wr``K), .i_writedata(i_wd``K), \
  .i_waitrequest(i_wait``K), .i_readdatavalid(i_rv``K), .i_readdata(i_q``K), \
  .d_address(d_a``K), .d_byteenable(d_be``K), .d_read(d_rd``K), .d_write(d_wr``K), .d_writedata(d_wd``K), \
  .d_burstcount(d_bc``K), .d_waitrequest(d_wait``K), .d_readdatavalid(d_rv``K), .d_readdata(d_q``K), \
  .at_pal_ra(4'd0), .clk_px(clk), .font_ra(f_ra``K), .font_q(f_q``K), .pal_ra(8'd0), \
  .st_vretrace(1'b0), .st_blank(1'b0)); \
reg [31:0] mem``K [0:65535]; reg [7:0] snap``K [0:16383]; \
reg [31:0] rq_d``K [0:15]; reg [4:0] rq_n``K = 0; integer rq_lat``K = 0; \
reg [31:0] log``K [0:8*N]; integer nlog``K = 0; \
integer dk``K, wl``K = 0; \
always @(posedge clk) begin \
  if (wl``K > 0) wl``K <= wl``K - 1; else begin d_wait``K <= ($urandom % 3) == 0; wl``K <= $urandom % 8; end \
  d_rv``K <= 1'b0; \
  if (d_wr``K && !d_wait``K) begin \
    for (dk``K = 0; dk``K < 4; dk``K = dk``K + 1) if (d_be``K[dk``K]) mem``K[(d_a``K - BASE) >> 2][dk``K*8 +: 8] <= d_wd``K[dk``K*8 +: 8]; \
  end \
  if (d_rd``K && !d_wait``K) begin \
    for (dk``K = 0; dk``K < 4; dk``K = dk``K + 1) rq_d``K[rq_n``K + dk``K] <= mem``K[((d_a``K - BASE) >> 2) + dk``K]; \
    rq_n``K <= rq_n``K + 4; if (rq_n``K == 0) rq_lat``K <= 4 + $urandom % 30; \
  end else if (rq_n``K != 0) begin \
    if (rq_lat``K > 0) rq_lat``K <= rq_lat``K - 1; \
    else if ($urandom % 5 != 0) begin \
      d_rv``K <= 1'b1; d_q``K <= rq_d``K[0]; \
      for (dk``K = 0; dk``K < 15; dk``K = dk``K + 1) rq_d``K[dk``K] <= rq_d``K[dk``K + 1]; \
      rq_n``K <= rq_n``K - 1; \
    end \
  end \
  if (m_rv``K && rst_n) begin log``K[nlog``K] <= m_q``K & { {8{ob[pi``K][3]}}, {8{ob[pi``K][2]}}, {8{ob[pi``K][1]}}, {8{ob[pi``K][0]}} }; nlog``K <= nlog``K + 1; end \
  if (i_rv``K && rst_n) begin log``K[nlog``K] <= { 24'h1A5A5A, i_q``K[8*oa[pi``K][1:0] +: 8] }; nlog``K <= nlog``K + 1; end \
end \
integer pi``K, pb``K, done``K = 0; \
initial begin \
  @(posedge rst_n); repeat (3) @(negedge clk); \
  for (pi``K = 0; pi``K < N; pi``K = pi``K + 1) begin \
    repeat (og[pi``K] + 1) @(negedge clk);   /* (a read ends on a rising edge: drive on a falling one) */ \
    case (ok[pi``K]) \
    2'd0, 2'd1: begin \
      m_a``K = oa[pi``K]; m_be``K = ob[pi``K]; m_bc``K = oc[pi``K]; m_wd``K = od[pi``K]; \
      if (ok[pi``K] == 2'd1) begin \
        m_rd``K = 1; @(posedge clk); while (m_wait``K) @(posedge clk); @(negedge clk) m_rd``K = 0; \
        pb``K = 0; while (pb``K < oc[pi``K]) begin @(posedge clk); if (m_rv``K) pb``K = pb``K + 1; end \
      end else begin \
        for (pb``K = 0; pb``K < oc[pi``K]; pb``K = pb``K + 1) begin \
          m_wd``K = od[pi``K] ^ (pb``K * 32'h01010101); m_wr``K = 1; \
          @(posedge clk); while (m_wait``K) @(posedge clk); @(negedge clk) m_wr``K = 0; \
        end \
      end \
    end \
    default: if (oa[pi``K][16]) begin   /* checkpoint: everything settled, then a copy of the font RAM */ \
      while (u``K.f_busy || u``K.need0 || u``K.need1) @(negedge clk); repeat (200) @(negedge clk);   /* (merge buffer: out after 8 idle clocks) */ \
      for (pb``K = 0; pb``K < 16384; pb``K = pb``K + 1) snap``K[pb``K] = u``K.font_ram[pb``K]; \
    end else begin \
      i_a``K = { oa[pi``K][15:2], 2'b00 }; i_be``K = 4'b0001 << oa[pi``K][1:0]; i_wd``K = od[pi``K] << (8 * oa[pi``K][1:0]); \
      if (ok[pi``K] == 2'd3) begin \
        i_rd``K = 1; @(posedge clk); while (i_wait``K) @(posedge clk); @(negedge clk) i_rd``K = 0; \
        @(posedge clk); while (!i_rv``K) @(posedge clk); \
      end else begin \
        i_wr``K = 1; @(posedge clk); while (i_wait``K) @(posedge clk); @(negedge clk) i_wr``K = 0; \
      end \
    end \
    endcase \
  end \
  repeat (3000) @(negedge clk); \
  while (u``K.f_busy || u``K.need0 || u``K.need1) @(negedge clk);   /* font reloads finished */ \
  done``K = 1; \
end

`define DUTS(K, MOD) \
reg [31:0] m_a``K; reg [3:0] m_be``K; reg m_rd``K = 0, m_wr``K = 0; reg [31:0] m_wd``K; reg [2:0] m_bc``K; \
wire m_wait``K, m_rv``K; wire [31:0] m_q``K; \
reg [15:0] i_a``K; reg [3:0] i_be``K; reg i_rd``K = 0, i_wr``K = 0; reg [31:0] i_wd``K; \
wire i_wait``K, i_rv``K; wire [31:0] i_q``K; \
wire [31:0] d_a``K, d_wd``K; wire [3:0] d_be``K; wire d_rd``K, d_wr``K; wire [2:0] d_bc``K; \
reg d_wait``K = 1; reg d_rv``K = 0; reg [31:0] d_q``K; \
reg [13:0] f_ra``K = 0; wire [7:0] f_q``K; \
wire [31:0] sm_a``K, sm_wd``K, sd_a``K, sd_wd``K; wire [3:0] sm_be``K, sd_be``K; wire [2:0] sm_bc``K, sd_bc``K; \
wire sm_rd``K, sm_wr``K, sm_wait``K, sd_rd``K, sd_wr``K, sd_wait``K; \
`SLICE vs``K (.clk(clk), .rst_n(rst_n), \
  .m_address(m_a``K), .m_byteenable(m_be``K), .m_burstcount(m_bc``K), .m_read(m_rd``K), .m_write(m_wr``K), \
  .m_writedata(m_wd``K), .m_waitrequest(m_wait``K), \
  .s_address(sm_a``K), .s_byteenable(sm_be``K), .s_burstcount(sm_bc``K), .s_read(sm_rd``K), .s_write(sm_wr``K), \
  .s_writedata(sm_wd``K), .s_waitrequest(sm_wait``K), .pend()); \
`SLICE gs``K (.clk(clk), .rst_n(rst_n), \
  .m_address(sd_a``K), .m_byteenable(sd_be``K), .m_burstcount(sd_bc``K), .m_read(sd_rd``K), .m_write(sd_wr``K), \
  .m_writedata(sd_wd``K), .m_waitrequest(sd_wait``K), \
  .s_address(d_a``K), .s_byteenable(d_be``K), .s_burstcount(d_bc``K), .s_read(d_rd``K), .s_write(d_wr``K), \
  .s_writedata(d_wd``K), .s_waitrequest(d_wait``K), .pend()); \
MOD u``K (.clk(clk), .rst_n(rst_n), \
  .m_address(sm_a``K), .m_byteenable(sm_be``K), .m_read(sm_rd``K), .m_write(sm_wr``K), .m_writedata(sm_wd``K), \
  .m_burstcount(sm_bc``K), .m_waitrequest(sm_wait``K), .m_readdatavalid(m_rv``K), .m_readdata(m_q``K), \
  .i_address(i_a``K), .i_byteenable(i_be``K), .i_read(i_rd``K), .i_write(i_wr``K), .i_writedata(i_wd``K), \
  .i_waitrequest(i_wait``K), .i_readdatavalid(i_rv``K), .i_readdata(i_q``K), \
  .d_address(sd_a``K), .d_byteenable(sd_be``K), .d_read(sd_rd``K), .d_write(sd_wr``K), .d_writedata(sd_wd``K), \
  .d_burstcount(sd_bc``K), .d_waitrequest(sd_wait``K), .d_readdatavalid(d_rv``K), .d_readdata(d_q``K), \
  .at_pal_ra(4'd0), .clk_px(clk), .font_ra(f_ra``K), .font_q(f_q``K), .pal_ra(8'd0), \
  .st_vretrace(1'b0), .st_blank(1'b0)); \
reg [31:0] mem``K [0:65535]; reg [7:0] snap``K [0:16383]; \
reg [31:0] rq_d``K [0:15]; reg [4:0] rq_n``K = 0; integer rq_lat``K = 0; \
reg [31:0] log``K [0:8*N]; integer nlog``K = 0; \
integer dk``K, wl``K = 0; \
always @(posedge clk) begin \
  if (wl``K > 0) wl``K <= wl``K - 1; else begin d_wait``K <= ($urandom % 3) == 0; wl``K <= $urandom % 8; end \
  d_rv``K <= 1'b0; \
  if (d_wr``K && !d_wait``K) begin \
    for (dk``K = 0; dk``K < 4; dk``K = dk``K + 1) if (d_be``K[dk``K]) mem``K[(d_a``K - BASE) >> 2][dk``K*8 +: 8] <= d_wd``K[dk``K*8 +: 8]; \
  end \
  if (d_rd``K && !d_wait``K) begin \
    for (dk``K = 0; dk``K < 4; dk``K = dk``K + 1) rq_d``K[rq_n``K + dk``K] <= mem``K[((d_a``K - BASE) >> 2) + dk``K]; \
    rq_n``K <= rq_n``K + 4; if (rq_n``K == 0) rq_lat``K <= 4 + $urandom % 30; \
  end else if (rq_n``K != 0) begin \
    if (rq_lat``K > 0) rq_lat``K <= rq_lat``K - 1; \
    else if ($urandom % 5 != 0) begin \
      d_rv``K <= 1'b1; d_q``K <= rq_d``K[0]; \
      for (dk``K = 0; dk``K < 15; dk``K = dk``K + 1) rq_d``K[dk``K] <= rq_d``K[dk``K + 1]; \
      rq_n``K <= rq_n``K - 1; \
    end \
  end \
  if (m_rv``K && rst_n) begin log``K[nlog``K] <= m_q``K & { {8{ob[pi``K][3]}}, {8{ob[pi``K][2]}}, {8{ob[pi``K][1]}}, {8{ob[pi``K][0]}} }; nlog``K <= nlog``K + 1; end \
  if (i_rv``K && rst_n) begin log``K[nlog``K] <= { 24'h1A5A5A, i_q``K[8*oa[pi``K][1:0] +: 8] }; nlog``K <= nlog``K + 1; end \
end \
integer pi``K, pb``K, done``K = 0; \
initial begin \
  @(posedge rst_n); repeat (3) @(negedge clk); \
  for (pi``K = 0; pi``K < N; pi``K = pi``K + 1) begin \
    repeat (og[pi``K] + 1) @(negedge clk);   /* (a read ends on a rising edge: drive on a falling one) */ \
    case (ok[pi``K]) \
    2'd0, 2'd1: begin \
      m_a``K = oa[pi``K]; m_be``K = ob[pi``K]; m_bc``K = oc[pi``K]; m_wd``K = od[pi``K]; \
      if (ok[pi``K] == 2'd1) begin \
        m_rd``K = 1; @(posedge clk); while (m_wait``K) @(posedge clk); @(negedge clk) m_rd``K = 0; \
        pb``K = 0; while (pb``K < oc[pi``K]) begin @(posedge clk); if (m_rv``K) pb``K = pb``K + 1; end \
      end else begin \
        for (pb``K = 0; pb``K < oc[pi``K]; pb``K = pb``K + 1) begin \
          m_wd``K = od[pi``K] ^ (pb``K * 32'h01010101); m_wr``K = 1; \
          @(posedge clk); while (m_wait``K) @(posedge clk); @(negedge clk) m_wr``K = 0; \
        end \
      end \
    end \
    default: if (oa[pi``K][16]) begin   /* checkpoint: everything settled, then a copy of the font RAM */ \
      while (u``K.f_busy || u``K.need0 || u``K.need1) @(negedge clk); repeat (200) @(negedge clk);   /* (merge buffer: out after 8 idle clocks) */ \
      for (pb``K = 0; pb``K < 16384; pb``K = pb``K + 1) snap``K[pb``K] = u``K.font_ram[pb``K]; \
    end else begin \
      i_a``K = { oa[pi``K][15:2], 2'b00 }; i_be``K = 4'b0001 << oa[pi``K][1:0]; i_wd``K = od[pi``K] << (8 * oa[pi``K][1:0]); \
      if (ok[pi``K] == 2'd3) begin \
        i_rd``K = 1; @(posedge clk); while (i_wait``K) @(posedge clk); @(negedge clk) i_rd``K = 0; \
        @(posedge clk); while (!i_rv``K) @(posedge clk); \
      end else begin \
        i_wr``K = 1; @(posedge clk); while (i_wait``K) @(posedge clk); @(negedge clk) i_wr``K = 0; \
      end \
    end \
    endcase \
  end \
  repeat (3000) @(negedge clk); \
  while (u``K.f_busy || u``K.need0 || u``K.need1) @(negedge clk);   /* font reloads finished */ \
  done``K = 1; \
end

`ifndef SLICE
`define SLICE avm_slice2
`endif
`DUT(0, vga_core)
`ifndef CORE1
`define CORE1 vga_core
`endif
`DUTS(1, `CORE1)

// i_rv byte placement: the port read returns its byte in the lane read
// ---- generation
integer n = 0, i, r, md = 0, seqs = 0, pfw = 0, hw = 0;
reg [31:0] a;
task put(input [1:0] k, input [31:0] ad, input [31:0] d, input [3:0] be, input [2:0] bc, input [5:0] gap);
  begin if (n < N) begin ok[n] = k; oa[n] = ad; od[n] = d; ob[n] = be; oc[n] = bc; og[n] = gap; n = n + 1; end end
endtask
task pw(input [15:0] port, input [7:0] v); put(2'd2, { 16'd0, port }, { 24'd0, v }, 4'd0, 3'd1, $urandom % 4); endtask
task reg2(input [15:0] port, input [7:0] idx, input [7:0] v); begin pw(port, idx); pw(port + 16'd1, v); end endtask
task mode(input integer m); begin
  md = m;
  case (m)
  0: begin reg2(16'h3C4, 8'h04, 8'h02); reg2(16'h3CE, 8'h05, 8'h10); reg2(16'h3CE, 8'h06, 8'h0E); reg2(16'h3C4, 8'h02, 8'h03); end
  1: begin reg2(16'h3C4, 8'h04, 8'h0E); reg2(16'h3CE, 8'h05, 8'h40); reg2(16'h3CE, 8'h06, 8'h05); reg2(16'h3C4, 8'h02, 8'h0F); end
  default: begin reg2(16'h3C4, 8'h04, 8'h06); reg2(16'h3CE, 8'h05, 8'h00); reg2(16'h3CE, 8'h06, 8'h05); reg2(16'h3C4, 8'h02, 8'h0F); end
  endcase
end endtask
function [31:0] maddr(input integer off); maddr = (md == 0) ? 32'hB8000 + (off & 32'h7FFC) : 32'hA0000 + (off & 32'hFFFC); endfunction
initial begin
  // VGA memory and DDR: the same random contents
  for (i = 0; i < 65536; i = i + 1) begin a = $urandom; u0_init(i, a); end
  mode(0);                                                  // (the window matches the addresses from the start)
  while (n < N - 4000) begin
    r = $urandom % 100;
    if (r < 3) mode($urandom % 3);
    else if (r < 10) begin                                  // a register that changes the data path
      case ($urandom % 10)
      0: reg2(16'h3C4, 8'h02, $urandom);                     // map mask
      1: reg2(16'h3CE, 8'h05, (md == 0 ? 8'h10 : md == 1 ? 8'h40 : 8'h00) | ($urandom % 4) | (($urandom % 2) << 3));
      2: reg2(16'h3CE, 8'h03, $urandom);                     // rotate / function
      3: reg2(16'h3CE, 8'h00, $urandom); 4: reg2(16'h3CE, 8'h01, $urandom);
      5: reg2(16'h3CE, 8'h02, $urandom); 6: reg2(16'h3CE, 8'h07, $urandom);
      7: reg2(16'h3CE, 8'h08, $urandom); 8: reg2(16'h3CE, 8'h04, $urandom % 4);
      default: if ($urandom % 10 == 0)                       // character maps: font reloads (2048 lines each); half
                 reg2(16'h3C4, 8'h03, ($urandom % 2) ? $urandom % 64 : { 2'b00, 1'b0, 1'b0, 1'b0, ($urandom % 2) ? 3'b100 : 3'b000 } | ($urandom % 2));   // the time maps 0 / 1 only (slots sharing a map, then diverging)
      endcase
    end else if (r < 12) put(2'd3, { 16'd0, 16'h3C5 }, 0, 0, 3'd1, $urandom % 8);
    else if (r < 40) begin                                  // a sequential read run (and writes into it)
      a = $urandom; seqs = seqs + 1;
      for (i = 0; i < 4 + $urandom % 40; i = i + 1) begin
        put(2'd1, maddr(a + i * 4), 0, ($urandom % 3 == 0) ? 4'hF : (md == 0) ? 4'h3 << (2 * ($urandom % 2)) : 4'h1 << ($urandom % 4),
            3'd1, $urandom % 24);
        if ($urandom % 10 == 0) begin                       // a write a little ahead (the line being prefetched)
          put(2'd0, maddr(a + (i + 1 + $urandom % 8) * 4), $urandom, $urandom, 3'd1, $urandom % 4); pfw = pfw + 1;
        end
        if ($urandom % 8 == 0) begin                        // a write into the line being prefetched (+1 / +2 lines)
          put(2'd0, maddr(a + i * 4 + ((md == 1) ? 16 : (md == 0) ? 8 : 4) * (1 + $urandom % 2)), $urandom, $urandom, 3'd1, 2 + $urandom % 6);   // (after the prefetch went out)
          pfw = pfw + 1;
        end
        if ($urandom % 10 == 0) begin                       // a write into a held line (just read), read again
          r = i - $urandom % 4;
          put(2'd0, maddr(a + r * 4), $urandom, $urandom, 3'd1, $urandom % 4);
          put(2'd1, maddr(a + r * 4), 0, 4'hF, 3'd1, $urandom % 4); hw = hw + 1;
        end
      end
    end else if (r < 70) put(2'd0, maddr($urandom), $urandom, $urandom, ($urandom % 6 == 0) ? 3'd4 : 3'd1, $urandom % 10);
    else put(2'd1, maddr($urandom), 0, $urandom, ($urandom % 8 == 0) ? 3'd4 : 3'd1, $urandom % 10);
  end
  // the end: both font slots following one map while plane 2 of it is written, then slot 1 used as it is (the snoop's
  // second slot): maps A 1 / B 0 (slot 1 loads map 0), A = B = 0 (both follow map 0), planar 4-plane dword writes
  // into map 0 (each dword 4 hand-overs in a row, all snooping), A 1 / B 0 again
  mode(2);
  reg2(16'h3CE, 8'h05, 8'h00); reg2(16'h3CE, 8'h03, 8'h00); reg2(16'h3CE, 8'h08, 8'hFF); reg2(16'h3CE, 8'h01, 8'h00);
  reg2(16'h3C4, 8'h03, 8'h04);
  for (i = 0; i < 1500; i = i + 1) put(2'd3, { 16'd0, 16'h3C5 }, 0, 0, 3'd1, 63);   // (time for the reloads)
  reg2(16'h3C4, 8'h03, 8'h00);
  for (i = 0; i < 1500; i = i + 1) put(2'd3, { 16'd0, 16'h3C5 }, 0, 0, 3'd1, 63);
  while (n < N - 5) put(2'd0, 32'hA0000 + ($urandom % 32'h2000 & 32'h1FFC), $urandom, 4'hF, ($urandom % 2) ? 3'd4 : 3'd1, 0);
  put(2'd3, 32'h0001_0000, 0, 0, 3'd1, 0);                 // checkpoint: both slots (map 0) as the snoops left them
  reg2(16'h3C4, 8'h03, 8'h04);
  $display("ops %0d, read runs %0d, writes ahead of runs %0d, into held lines %0d", n, seqs, pfw, hw);
  repeat (5) @(negedge clk); rst_n = 1;
end
task u0_init(input integer k, input [31:0] v); begin mem0[k] = v; mem1[k] = v; end endtask

integer e = 0, k;
initial begin
  wait (done0 && done1);
  if (nlog0 != nlog1) begin e = e + 1; $display("read counts %0d / %0d", nlog0, nlog1); end
  for (k = 0; k < nlog0 && k < nlog1; k = k + 1) if (log0[k] !== log1[k]) begin
    e = e + 1; if (e < 10) $display("read %0d: %h / %h", k, log0[k], log1[k]); end
  for (k = 0; k < 65536; k = k + 1) if (mem0[k] !== mem1[k]) begin
    e = e + 1; if (e < 20) $display("VGA memory %h: %h / %h", k, mem0[k], mem1[k]); end
  // slot 1 while in use (character maps A and B differ), or while both hold the same map in it: with A and B the same,
  // which map slot 1 last loaded depends on timing (a reload that one core started and the other did not), but what it
  // holds for that map must be equal (the snoop keeps it current: it is used as it is once the maps differ again)
  if (u0.font_same !== u1.font_same || u0.slot_base0 !== u1.slot_base0 || (!u0.font_same && u0.slot_base1 !== u1.slot_base1)) begin
    e = e + 1; $display("font slots: same %b/%b bases %h %h / %h %h", u0.font_same, u1.font_same, u0.slot_base0, u0.slot_base1, u1.slot_base0, u1.slot_base1); end
  for (k = 0; k < 16384; k = k + 1) if (snap0[k] !== snap1[k]) begin
    e = e + 1; if (e < 30) $display("checkpoint font %h: %h / %h", k, snap0[k], snap1[k]); end
  for (k = 0; k < ((u0.font_same && u0.slot_base1 !== u1.slot_base1) ? 8192 : 16384); k = k + 1) begin
    @(negedge clk) f_ra0 = k; f_ra1 = k; @(posedge clk); @(posedge clk); #1;
    if (f_q0 !== f_q1) begin e = e + 1; if (e < 30) $display("font %h: %h / %h", k, f_q0, f_q1); end
  end
  $display("new core: prefetches %0d (written meanwhile %0d), read lanes hit %0d / missed %0d, second-slot snoops %0d", npf, npk, nhit, nrd, nsn2);
  $display("reads %0d, errors %0d, DUT clocks: old %0d new %0d", nlog0, e, t0, t1);
  $display("RESULT: %s", (e == 0 && nlog0 > N / 4) ? "PASS" : "FAIL");
  $finish;
end
integer t0 = 0, t1 = 0, cyc = 0, npf = 0, npk = 0, nrd = 0, nhit = 0, nsn2 = 0;
`ifndef SELF
always @(posedge clk) if (rst_n) begin                    // coverage: the new core's prefetches and read hits
  if (u1.sn2_v) nsn2 <= nsn2 + 1;
  if (u1.pf_fill && u1.pf_beat == 2'd3) begin npf <= npf + 1; if (u1.pf_kill || u1.pf_hitw) npk <= npk + 1; end
  if (u1.state == 4'd1 && u1.cur_read && u1.lanes != 4'd0 && !u1.oob) begin
    if (u1.rc_hit) nhit <= nhit + 1; else if (!u1.pf_busy) nrd <= nrd + 1; end
end
`endif
always @(posedge clk) begin cyc <= cyc + 1; if (rst_n && !done0) t0 <= t0 + 1; if (rst_n && !done1) t1 <= t1 + 1; end
endmodule
