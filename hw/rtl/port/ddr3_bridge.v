// ddr3_bridge (avalon_mig_bridge.v until 5 Dec 2026): Avalon-MM burst slave (mem_map's DDR3 port) -> the DDR3
// controller, through the Xilinx MIG 7-series native app interface: LiteDRAM behind ddr3_lite_app (DDR3_LITE, the
// board build), or the MIG itself. "MIG" below means that interface.
//
// System side (clk): one Avalon transaction at a time.
//   - A burst of 1..4 dwords touches one or two 16-byte lines. Each line becomes one MIG
//     command: the MIG's app word is 128 bits (16-bit DDR3, BL8, 4:1), i.e. exactly a line.
//   - Writes are posted: the beats are collected, pushed as masked line writes, and the
//     slave is ready again.
//   - Write combining (wc_en): a single-beat write goes into a line buffer of its own
//     instead of being pushed; later single-beat writes to the same 16-byte line merge
//     into it (byte by byte) and are accepted at once. It is pushed as one masked line
//     write when a write elsewhere arrives (pushed and replaced in the same cycle), before
//     a burst write or a read of that line (order is kept: every command goes through the
//     one FIFO), after WC_IDLE cycles without a merge, or when wc_en drops. Reads of other
//     lines pass it.
//   - L2 cache (L2 = 1): 2**L2_IDX_BITS lines of 16 bytes (128 KB), direct mapped, over
//     PC RAM only (not the framebuffer). Write-through, no write-allocate: every write
//     still goes to DDR3, and a write to a cached line also updates it, through a 2-stage
//     side pipeline (tag read, then compare + byte-masked data write) that never holds
//     the write up; reads wait until that pipeline is empty. A read inside one line looks
//     the line up (2 cycles) and on a hit returns it from block RAM; on a miss the DDR3
//     line it fetches is also written into the cache. Reads spanning two lines bypass
//     it (DDR3 is always current). After reset the tags are cleared (2**L2_IDX_BITS
//     cycles) before the first request is taken. Reads hold waitrequest until their data has been returned.
//     Every command goes through one in-order FIFO and the MIG runs with strict ordering,
//     so a read always sees earlier writes.
// MIG side (ui_clk): pops commands, drives app_en / app_wdf_*, pushes read lines back.
//
// DDR1CLK (build define): clk and ui_clk are one clock (the CPU runs on the DDR3 controller's) - both FIFOs are one-clock
// ones (sync_fifo), a DDR3 read is ~6 clocks shorter.
//
// Addresses: byte address bits [27:0]. PC RAM is DDR3 0..128 MB; mem_map sends the ASVGA framebuffer window
// (physical 0xE0000000) to 0x08000000+ (DDR3 128 MB+), our VGA's memory is at 0x09000000.
//
// A second, read-only requester (sc_*, ui_clk domain: the SVGA scanout) shares the MIG.
// It is granted whenever the system-side head command is not half issued; read data
// returns in order and a tag FIFO routes each line to its requester.
// Byte i of a line is app data bits [8i+7:8i].
module ddr3_bridge #(
    parameter APP_ADDR_WIDTH = 28,
    parameter LW             = 24,              // line number: byte address [27:4]
    parameter WC_IDLE        = 15,              // write combining: push an idle open line after this many cycles
    parameter L2             = 1,               // L2 cache on
    parameter L2_IDX_BITS    = 13,              // 8192 lines x 16 bytes = 128 KB
    parameter PF             = 1                // fetch the next line into the L2 ahead of its use ("fetch ahead" below)
)(
    // ---- system side
    input               clk,
    input               rst_n,                  // synchronous to clk
    input               wc_en,                  // write combining on

    input       [31:0]  address,
    input       [3:0]   byteenable,
    input               read,
    input               write,
    input       [31:0]  writedata,
    input       [2:0]   burstcount,
    output              waitrequest,
    output reg          readdatavalid,
    output reg  [31:0]  readdata,
    // (line) a 4-dword read of one line: the whole line, in the cycle before its first beat (the beats follow as always)
    output              line_v,
    output      [127:0] line_d,

    // ---- MIG side
    input               ui_clk,
    input               ui_rst,                 // ui_clk_sync_rst (active high)

    output      [APP_ADDR_WIDTH-1:0] app_addr,
    output      [2:0]   app_cmd,
    output              app_en,
    input               app_rdy,
    output      [127:0] app_wdf_data,
    output      [15:0]  app_wdf_mask,           // 1 = byte not written
    output              app_wdf_wren,
    output              app_wdf_end,
    input               app_wdf_rdy,
    input       [127:0] app_rd_data,
    input               app_rd_data_valid,

    // ---- scanout read port (ui_clk)
    input               sc_req,                 // hold until sc_ack
    input       [LW-1:0] sc_line,
    output              sc_ack,
    output              sc_data_valid,
    output      [127:0] sc_data,

    // ---- statistics (clk): one pulse per cacheable single-line read, by outcome
    output reg          l2_hit,
    output reg          l2_miss
);

localparam CW = 1 + LW + 128 + 16;              // command: { we, line, data, mask }

// ================================================================ system side
localparam S_IDLE   = 4'd0,
           S_WBEAT  = 4'd1,
           S_WPUSH0 = 4'd2,
           S_WPUSH1 = 4'd3,
           S_RCMD0  = 4'd4,
           S_RCMD1  = 4'd5,
           S_RWAIT  = 4'd6,
           S_RDATA  = 4'd7,
           S_L2RD   = 4'd8,                     // tag + data block RAM read
           S_L2CHK  = 4'd9,                     // compare: hit -> S_RDATA, miss -> S_RCMD0
           S_CLEAR  = 4'd10;                    // clearing the tags after reset

reg [3:0]    state;
reg [LW-1:0] line0;
reg          two;                               // burst spans two lines
reg [2:0]    pos;                               // dword slot 0..7 in the two-line buffer
reg [2:0]    left;                              // beats still to accept / return
reg [255:0]  buf_data;
reg [31:0]   buf_be;
reg          got;                               // first read line received
// ---- write combining buffer (separate from the burst / read buffer above)
reg          wc_open;                           // wc_line / wc_data hold writes not yet pushed
reg [LW-1:0] wc_line;
reg [LW-1:0] wc_prev;                           // wc_line - 1 (the overlap check without an adder: timing)
reg [127:0]  wc_data;
reg [15:0]   wc_be;
reg [3:0]    idle_cnt;                          // cycles since the last write merged

// ---- L2 cache
localparam IB = L2_IDX_BITS;
localparam TB = LW - 1 - IB;                    // tag: line bits [LW-2:IB] (bit LW-1 = framebuffer)
// (85 MHz timing) the data array as four 32-bit quarters, each addressed by its own copy of line0's index bits
// (l0x, loaded with line0): one line0 register drove all 32 block RAMs' addresses over ~10 ns of wire
localparam NQ = 4;
(* dont_touch = "true" *) reg [NQ*IB-1:0] l0x;     // { copy NQ-1 .. copy 0 }
(* ram_style = "block" *) reg [TB:0]  l2_tag  [0:(1 << IB) - 1];   // { valid, tag }
reg [127:0]  l2_q;
reg [TB:0]   l2_tq;
reg          fill;                              // this read is a cacheable miss: write the line
reg [IB:0]   clr;                               // tag clear counter
// write update pipeline: w1 = tag being read, w2 = compare and write
reg          w1_v, w2_v;
reg [LW-1:0] w1_line, w2_line;
reg [127:0]  w1_data, w2_data;
reg [15:0]   w1_be, w2_be;
reg          w2_fill;                           // stage 2 holds a line fetched ahead (its data: the response FIFO's head)
reg          w2_conf, w2_force;                 // stage 2's write read its tag while a fill replaced it (the old tag): it hits only
                                                // if it is to the line just filled (w2_force)
// ---- fetch ahead (PF): after an L2 miss, and after the first use of the line fetched ahead last, the next line (in the
// same 4 KB page, not in the L2, not in the open combining line) is read as well, one at a time, behind the read that
// asked for it. Its data goes into the L2 through stage 2 of the write pipeline. A write to the line while it is on its
// way drops it (pf_bad). A read of the line on its way takes it over (S_L2CHK, pf_same) instead of asking again.
localparam P_IDLE = 3'd0, P_LOOK = 3'd1, P_CHK = 3'd2, P_CMD = 3'd3,
           P_OUT  = 3'd4,                       // asked for; the read before it is still to come
           P_NEXT = 3'd5;                       // the response FIFO's next line
reg [2:0]    p_st;
reg [LW-1:0] pf_line;
reg          pf_want, pf_bad, pf_fresh, pf_rdy, pf_same;
wire         wpend = w1_v || w2_v || pf_rdy;

wire        cmd_full, resp_empty;
wire [127:0] resp_data;
reg          cmd_push;
reg [CW-1:0] cmd_word;
wire         rw_take  = (state == S_RWAIT) && !resp_empty && p_st != P_NEXT && !w2_fill;    // the read's own line
wire         resp_pop = rw_take || w2_fill;
wire         pf_inj   = pf_rdy && !w1_v && state != S_L2RD && state != S_L2CHK;     // -> stage 2 (pf_rdy holds new reads)
wire         pf_push  = p_st == P_CMD && (state == S_RWAIT || state == S_RDATA) && !cmd_full;

wire [2:0]    n_beats = (burstcount == 3'd0) ? 3'd1 : burstcount;
wire [2:0]    s_slot  = { 1'b0, address[3:2] };
wire          spans   = ({ 1'b0, address[3:2] } + n_beats) > 3'd4;
wire [LW-1:0] a_line  = address[27:4];

wire single_w = write && n_beats == 3'd1;
wire wc_hit   = wc_open && single_w && a_line == wc_line;
wire r_ovl    = read && (a_line == wc_line || (spans && a_line == wc_prev));
// the open line has to go now: before a read of it, a burst write or a single write
// elsewhere (which then opens a new line), when idle too long or when switched off
wire wc_go    = wc_open && !wc_hit && (!wc_en || r_ovl || write || idle_cnt == WC_IDLE[3:0]);
wire wc_push  = state == S_IDLE && wc_go && !cmd_full;
wire wc_open_new = state == S_IDLE && single_w && wc_en && (!wc_open || wc_push);
// S_IDLE takes the request this cycle when it merges, opens a new line, or nothing is in its way
wire idle_take = wc_hit || wc_open_new || (!wc_go && !(read && wpend));
wire l2_able   = L2 && !a_line[LW-1] && !spans;  // a read the cache can serve

assign line_v = state == S_RDATA && left == 3'd4 && !two;
assign line_d = buf_data[127:0];
assign waitrequest = !((state == S_IDLE && idle_take) || state == S_WBEAT);

always @* begin
    cmd_push = 1'b0;
    cmd_word = { 1'b1, wc_line, wc_data, ~wc_be };
    case (state)
        S_IDLE:   cmd_push = wc_push;
        S_WPUSH0: begin cmd_push = !cmd_full; cmd_word = { 1'b1, line0,        buf_data[127:0],   ~buf_be[15:0]  }; end
        S_WPUSH1: begin cmd_push = !cmd_full; cmd_word = { 1'b1, line0 + 1'b1, buf_data[255:128], ~buf_be[31:16] }; end
        S_RCMD0:  begin cmd_push = !cmd_full; cmd_word = { 1'b0, line0,        128'd0,            16'hFFFF       }; end
        S_RCMD1:  begin cmd_push = !cmd_full; cmd_word = { 1'b0, line0 + 1'b1, 128'd0,            16'hFFFF       }; end
        S_RWAIT, S_RDATA: begin cmd_push = pf_push; cmd_word = { 1'b0, pf_line, 128'd0,       16'hFFFF       }; end
        default: ;
    endcase
end

task put_beat(input [2:0] slot);
    begin
        buf_data[slot*32 +: 32] <= writedata;
        buf_be  [slot*4  +: 4]  <= byteenable;
    end
endtask

integer k;

// write combining
always @(posedge clk) begin
    if (!rst_n) begin
        wc_open  <= 1'b0;
        idle_cnt <= 4'd0;
    end else if (wc_hit && state == S_IDLE) begin
        for (k = 0; k < 4; k = k + 1)
            if (byteenable[k]) wc_data[s_slot*32 + k*8 +: 8] <= writedata[k*8 +: 8];
        wc_be[s_slot*4 +: 4] <= wc_be[s_slot*4 +: 4] | byteenable;
        idle_cnt <= 4'd0;
    end else if (wc_open_new) begin
        wc_open  <= 1'b1;
        wc_line  <= a_line;
        wc_prev  <= a_line - 1'b1;
        wc_data[s_slot*32 +: 32] <= writedata;
        wc_be    <= { 12'd0, byteenable } << (s_slot * 4);
        idle_cnt <= 4'd0;
    end else begin
        if (wc_push) wc_open <= 1'b0;
        if (idle_cnt != WC_IDLE[3:0]) idle_cnt <= idle_cnt + 4'd1;
    end
end

always @(posedge clk) begin
    if (!rst_n) begin
        state         <= L2 ? S_CLEAR : S_IDLE;
        readdatavalid <= 1'b0;
        got           <= 1'b0;
        fill          <= 1'b0;
    end else begin
        readdatavalid <= 1'b0;
        case (state)
            S_IDLE: begin
            // (sys100 G4) the line buffer takes the bus's data in every idle cycle, taken or not, in all four places of the
            // first line (buf_be picks): the address compares were its enable (-0.45 at 100 MHz). Nothing reads it in S_IDLE
            buf_data[127:0] <= { 4{ writedata } };
            buf_be <= { 28'd0, byteenable } << (s_slot * 4);          // clears the other slots
            if (idle_take && !wc_hit && !wc_open_new) begin
                line0 <= a_line;
                l0x   <= {NQ{a_line[IB-1:0]}};
                two   <= spans;
                pos   <= s_slot + 3'd1;
                left  <= n_beats - 3'd1;
                if (read) begin
                    pos   <= s_slot;
                    left  <= n_beats;
                    got   <= 1'b0;
                    fill  <= 1'b0;
                    state <= l2_able ? S_L2RD : S_RCMD0;
                end else if (write) begin
                    state  <= (n_beats == 3'd1) ? S_WPUSH0 : S_WBEAT;
                end
            end
            end
            S_WBEAT: if (write) begin
                put_beat(pos);
                pos  <= pos + 3'd1;
                left <= left - 3'd1;
                if (left == 3'd1) state <= S_WPUSH0;
            end
            S_WPUSH0: if (!cmd_full) state <= two ? S_WPUSH1 : S_IDLE;
            S_WPUSH1: if (!cmd_full) state <= S_IDLE;
            S_RCMD0:  if (!cmd_full) state <= two ? S_RCMD1 : S_RWAIT;
            S_RCMD1:  if (!cmd_full) state <= S_RWAIT;
            S_CLEAR: if (clr[IB]) state <= S_IDLE;
            S_L2RD:  state <= S_L2CHK;
            // (sys100 B1) the cached line is loaded whether or not the tag matches: the compare only picks the next
            // state (it was the enable of 128 flip-flops, -0.79 at 100 MHz). On a miss (a single-line read: l2_able
            // excludes two-line ones) S_RWAIT writes buf_data[127:0] again before S_RDATA reads it.
            S_L2CHK: begin
                buf_data[127:0] <= l2_q;
                if (l2_tq == { 1'b1, line0[LW-2:IB] }) state <= S_RDATA;
                else begin
                    fill  <= 1'b1;
                    state <= pf_same ? S_RWAIT : S_RCMD0;       // (on its way already: wait for it)
                end
            end
            S_RWAIT: if (rw_take) begin
                if (!got) buf_data[127:0]   <= resp_data;
                else      buf_data[255:128] <= resp_data;
                got <= 1'b1;
                if (got || !two) state <= S_RDATA;
            end
            S_RDATA: begin
                readdatavalid <= 1'b1;
                readdata      <= buf_data[pos*32 +: 32];
                pos           <= pos + 3'd1;
                left          <= left - 3'd1;
                if (left == 3'd1) state <= S_IDLE;
            end
        endcase
    end
end

// ---------------------------------------------------------------- L2 arrays
// A write beat accepted this cycle (single, merged, or a burst beat) and where it goes.
wire          w_acc   = write && !waitrequest;
wire [LW-1:0] w_line  = (state == S_WBEAT) ? line0 + pos[2] : a_line;
wire [1:0]    w_slot  = (state == S_WBEAT) ? pos[1:0] : address[3:2];

// the line a fill writes (S_RWAIT, single-line read)
wire fill_we = rw_take && fill;
wire l2_same = l2_tq == { 1'b1, line0[LW-2:IB] };

always @(posedge clk) begin
    l2_hit  <= state == S_L2CHK &&  (l2_tq == { 1'b1, line0[LW-2:IB] });
    l2_miss <= state == S_L2CHK && !(l2_tq == { 1'b1, line0[LW-2:IB] });
    if (!rst_n) begin
        clr  <= 0;
        w1_v <= 1'b0;
        w2_v <= 1'b0;
        w2_fill <= 1'b0; w2_conf <= 1'b0; w2_force <= 1'b0;
    end else begin
        if (state == S_CLEAR && !clr[IB]) clr <= clr + 1'b1;
        // stage 1: the tag of the written line is read
        w1_v    <= L2 && w_acc && !w_line[LW-1];
        w1_line <= w_line;
        w1_data <= { 4{writedata} };
        w1_be   <= { 12'd0, byteenable } << (w_slot * 4);
        // stage 2: compare, write the bytes on a hit
        w2_v    <= w1_v || pf_inj;
        w2_line <= pf_inj ? pf_line : w1_line;
        w2_fill <= pf_inj;
        w2_conf  <= w2_fill && !pf_bad && w1_line[IB-1:0] == w2_line[IB-1:0];
        w2_force <= w1_line[LW-2:IB] == w2_line[LW-2:IB];
        w2_data <= w1_data;
        w2_be   <= w1_be;
    end
end

// fetch ahead
always @(posedge clk) begin
    if (!rst_n) begin
        p_st <= P_IDLE; pf_want <= 1'b0; pf_bad <= 1'b0; pf_fresh <= 1'b0; pf_rdy <= 1'b0; pf_same <= 1'b0;
    end else begin
        pf_rdy  <= p_st == P_NEXT && !resp_empty && !pf_inj && !w2_fill && state != S_L2RD && state != S_L2CHK;
        // (used in S_L2CHK) the read's line is on its way, or has come and waits in the response FIFO (pf_rdy: it can not
        // go into the L2 in S_L2RD / S_L2CHK, so S_RWAIT finds it there). Until 26 Dec 2026 pf_rdy was excluded: a read taken
        // in the clock the line came in asked the DDR3 for it a second time
        pf_same <= p_st == P_NEXT && !pf_bad && line0 == pf_line;
        if (w1_v && w1_line == pf_line) pf_bad <= 1'b1;
        if (state == S_L2CHK) pf_want <= PF && !(&line0[7:0]) && (!l2_same || (pf_fresh && line0 == pf_line));
        else if (state == S_IDLE) pf_want <= 1'b0;
        case (p_st)
            P_IDLE: if (pf_want && !w2_fill && (state == S_RCMD0 || state == S_RWAIT || state == S_RDATA)) begin
                pf_want  <= 1'b0;
                pf_line  <= { line0[LW-1:8], line0[7:0] + 8'd1 };
                pf_bad   <= 1'b0;
                pf_fresh <= 1'b0;
                p_st     <= P_LOOK;
            end
            P_LOOK: p_st <= P_CHK;                                                  // (the tag is read now)
            P_CHK:  p_st <= (l2_tq == { 1'b1, pf_line[LW-2:IB] } || (wc_open && wc_line == pf_line)) ? P_IDLE : P_CMD;
            P_CMD:  if (pf_push) p_st <= (state == S_RDATA || rw_take) ? P_NEXT : P_OUT;
                    else if (state == S_IDLE) p_st <= P_IDLE;                       // (too late: not now)
            P_OUT:  if (rw_take) p_st <= P_NEXT;
            P_NEXT: if (pf_inj) begin p_st <= P_IDLE; pf_fresh <= !pf_bad; end
                    else if (state == S_L2CHK && !l2_same && pf_same) p_st <= P_IDLE;   // taken over by the read
            default: p_st <= P_IDLE;
        endcase
    end
end

// tag RAM: one write port (clear, fill), one registered read port (a read lookup, or
// stage 1 of a write) - the simple dual-port block RAM template
wire          t_we = (state == S_CLEAR) || fill_we || (w2_fill && !pf_bad);
wire [IB-1:0] t_wa = (state == S_CLEAR) ? clr[IB-1:0] : w2_fill ? w2_line[IB-1:0] : line0[IB-1:0];
wire [TB:0]   t_wd = (state == S_CLEAR) ? {(TB+1){1'b0}} : { 1'b1, w2_fill ? w2_line[LW-2:IB] : line0[LW-2:IB] };
wire [IB-1:0] t_ra = w1_v ? w1_line[IB-1:0] : p_st == P_LOOK ? pf_line[IB-1:0] : line0[IB-1:0];
always @(posedge clk) begin
    if (t_we) l2_tag[t_wa] <= t_wd;
end
always @(posedge clk) begin
    l2_tq <= l2_tag[t_ra];
end

// data RAM: byte-write port (write hit or fill), one read port
wire          w2_hit = w2_v && (w2_fill ? !pf_bad : (w2_conf ? w2_force : l2_tq == { 1'b1, w2_line[LW-2:IB] }));
wire          d_we   = w2_hit || fill_we;
wire [127:0]  d_wd   = (fill_we || w2_fill) ? resp_data : w2_data;
wire [15:0]   d_be   = (fill_we || w2_fill) ? 16'hFFFF  : w2_be;
genvar gq;
generate for (gq = 0; gq < NQ; gq = gq + 1) begin : g_l2q
    (* ram_style = "block" *) reg [31:0] l2_data [0:(1 << IB) - 1];
    wire [IB-1:0] d_wa = fill_we ? l0x[gq*IB +: IB] : w2_line[IB-1:0];
    integer b;
    always @(posedge clk) begin
        if (d_we)
            for (b = 0; b < 4; b = b + 1)
                if (d_be[gq*4 + b]) l2_data[d_wa][b*8 +: 8] <= d_wd[gq*32 + b*8 +: 8];
        l2_q[gq*32 +: 32] <= l2_data[l0x[gq*IB +: IB]];
    end
end endgenerate
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) the copies equal line0's index bits whenever line0 is used (after the first load)
reg t85_l0 = 1'b0;
integer t85_n = 0, t85_q;
always @(posedge clk) begin
    if (state == S_IDLE && idle_take && !wc_hit && !wc_open_new) t85_l0 <= 1'b1;
    if (t85_l0)
        for (t85_q = 0; t85_q < NQ; t85_q = t85_q + 1)
            if (l0x[t85_q*IB +: IB] !== line0[IB-1:0] && t85_n < 20) begin
                t85_n = t85_n + 1;
                $display("[t85] ERROR ddr3_bridge l0x[%0d] %h, line0 %h at %0t", t85_q, l0x[t85_q*IB +: IB], line0[IB-1:0], $time);
            end
end
// synthesis translate_on
`endif

// ================================================================ crossing
// A system reset (rst_n: warm resets too) resets the system path's MIG side - the command FIFO's read side and the
// response FIFO's write side - so the FIFO pointers agree. It must NOT reset what the MIG itself still works on:
// - the read owner tags (below) run on ui_rst only: reads in flight at the reset come back in order and must still
//   find their tags (resetting them sent every later read to the wrong requester - the display showed one line on
//   every row, and the CPU got display data, until the FPGA was reloaded);
// - a write whose command or data half the MIG has already taken is finished first (u_rst waits for it);
// - system reads still in flight are counted, and their data is dropped when it comes back (sys_stale).
(* ASYNC_REG = "TRUE" *) reg [2:0] sys_rst_ui;
always @(posedge ui_clk or negedge rst_n)
    if (!rst_n) sys_rst_ui <= 3'b111;
    else        sys_rst_ui <= { sys_rst_ui[1:0], 1'b0 };
wire sys_ui = sys_rst_ui[2];
reg  cmd_sent, data_sent;                       // parts of the head write already accepted
wire u_rst = ui_rst || (sys_ui && !cmd_sent && !data_sent);

wire          cmd_empty;
wire [CW-1:0] cmd_head;
wire          cmd_pop;

`ifdef DDR1CLK
// one clock, one reset for both sides: u_rst (it waits for a write the controller has half of)
sync_fifo #(.WIDTH(CW), .ABITS(4)) cmd_fifo (
    .clk(clk), .rst(u_rst), .wr_en(cmd_push), .wr_data(cmd_word), .full(cmd_full),
    .rd_en(cmd_pop), .rd_data(cmd_head), .empty(cmd_empty)
);
`else
async_fifo #(.WIDTH(CW), .ABITS(4)`ifdef BRIDGE_BRAM , .BRAM(1)`endif) cmd_fifo (
    .wr_clk (clk),     .wr_rst(!rst_n), .wr_en(cmd_push), .wr_data(cmd_word), .full(cmd_full),
    .rd_clk (ui_clk),  .rd_rst(u_rst),  .rd_en(cmd_pop),  .rd_data(cmd_head), .empty(cmd_empty)
);

`endif

wire rd_to_sc;                                  // head of the tag FIFO: this read is the scanout's
wire sys_resp_keep;                             // a system read's data, not one from before a reset
`ifdef DDR1CLK
sync_fifo #(.WIDTH(128), .ABITS(2)) resp_fifo (
    .clk(clk), .rst(u_rst || !rst_n), .wr_en(app_rd_data_valid && !rd_to_sc && sys_resp_keep), .wr_data(app_rd_data), .full(),
    .rd_en(resp_pop), .rd_data(resp_data), .empty(resp_empty)
);
`else
async_fifo #(.WIDTH(128), .ABITS(2)`ifdef BRIDGE_BRAM , .BRAM(1)`endif) resp_fifo (
    .wr_clk (ui_clk),  .wr_rst(u_rst),  .wr_en(app_rd_data_valid && !rd_to_sc && sys_resp_keep), .wr_data(app_rd_data), .full(),
    .rd_clk (clk),     .rd_rst(!rst_n), .rd_en(resp_pop),          .rd_data(resp_data),   .empty(resp_empty)
);
`endif
// At most three reads are outstanding (a read's one or two lines, one fetched ahead), so the
// response FIFO can never overflow.

// ================================================================ MIG side
wire          h_we   = cmd_head[CW-1];
wire [LW-1:0] h_line = cmd_head[CW-2 -: LW];

// Scanout grant: only between system commands (nothing of the head issued yet).
wire grant_sc = sc_req && !cmd_sent && !data_sent;
// (a reset: a half not taken yet starts only if the other one was - the write is then finished before u_rst; a half taken
// in the cycle u_rst clears cmd_sent / data_sent left the MIG one half ahead, and every later write got the data before it)
wire b_en     = !cmd_empty && !cmd_sent && !grant_sc && !(sys_ui && !data_sent);
wire cmd_ok  = cmd_sent  || (b_en && app_rdy);
wire data_ok = data_sent || (app_wdf_wren && app_wdf_rdy);

assign app_addr     = { {(APP_ADDR_WIDTH - LW - 3){1'b0}}, grant_sc ? sc_line : h_line, 3'b000 };
assign app_cmd      = (grant_sc || !h_we) ? 3'b001 : 3'b000;
assign app_en       = grant_sc || b_en;
assign app_wdf_data = cmd_head[16 +: 128];
assign app_wdf_mask = cmd_head[15:0];
assign app_wdf_wren = !cmd_empty && h_we && !data_sent && !grant_sc && !(sys_ui && !cmd_sent);
assign app_wdf_end  = app_wdf_wren;
assign cmd_pop      = !cmd_empty && cmd_ok && (!h_we || data_ok);
assign sc_ack       = grant_sc && app_rdy;

// Read owner tags, in command order (1 = scanout). Reads outstanding: <= 3 system +
// the scanout's FIFO room (<= 128), so 256 entries never overflow.
(* ram_style = "distributed" *) reg tag [0:255];       // (LUT-RAM: was a 256-bit vector = 256 FFs + a 256:1 mux)
reg [7:0]   tag_wr, tag_rd;
wire        rd_issue = app_en && app_rdy && app_cmd == 3'b001;
assign rd_to_sc      = tag[tag_rd];
always @(posedge ui_clk) if (rd_issue) tag[tag_wr] <= grant_sc;   // (the write: no reset - tag_wr / tag_rd say which entries are live)
assign sc_data_valid = app_rd_data_valid && rd_to_sc;
assign sc_data       = app_rd_data;
always @(posedge ui_clk) begin
    if (ui_rst) begin                           // (not on system resets: see "crossing")
        tag_wr <= 8'd0; tag_rd <= 8'd0;
    end else begin
        if (rd_issue) tag_wr <= tag_wr + 8'd1;
        if (app_rd_data_valid) tag_rd <= tag_rd + 8'd1;
    end
end
// system reads in flight; while the system side is in reset all of them are stale, and stay stale until they are back
reg  [3:0] sys_out, sys_stale;
wire       sys_iss = rd_issue && !grant_sc;
wire       sys_ret = app_rd_data_valid && !rd_to_sc;
wire [3:0] sys_out_n = sys_out + { 3'd0, sys_iss } - { 3'd0, sys_ret };
assign sys_resp_keep = !sys_ui && sys_stale == 4'd0;
always @(posedge ui_clk) begin
    if (ui_rst) begin sys_out <= 4'd0; sys_stale <= 4'd0; end
    else begin
        sys_out <= sys_out_n;
        if (sys_ui) sys_stale <= sys_out_n;                         // (reads issued during the reset are stale too)
        else if (sys_ret && sys_stale != 4'd0) sys_stale <= sys_stale - 4'd1;
    end
end

always @(posedge ui_clk) begin
    if (u_rst) begin
        cmd_sent  <= 1'b0;
        data_sent <= 1'b0;
    end else if (cmd_pop) begin
        cmd_sent  <= 1'b0;
        data_sent <= 1'b0;
    end else begin
        if (b_en && app_rdy)               cmd_sent  <= 1'b1;
        if (app_wdf_wren && app_wdf_rdy)   data_sent <= 1'b1;
    end
end

endmodule
