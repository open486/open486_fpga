// Debug snapshot: on a trigger (a button), latch the CPU's registers, read 64 dwords of the
// stack through the page tables, and print it all as text:
//
//   \r\nSNAP ip cs ss_base esp ebp cr3 code\r\n
//   then 1 line of 8 stack dwords from SS:ESP upwards ("--------" where a page is not present),
//   then 4 lines of 8 code dwords from 'code' (CS:IP - 64 bytes, dword aligned)
//   then 10 lines of 8 extra dwords (cpu_extra; our core: 8 control transfers from/to, newest
//   first, then EFLAGS, CR0, the last exception / interrupt vector, the transfer count, 0s)
//
// The registers are a moment's sample of a running CPU (taken in one cycle). The stack is
// read afterwards, a few microseconds later, so in a busy loop it can belong to a slightly
// later point; a loop waiting on something keeps the same frames, which is what this is for.
// Memory reads: a 32-bit Avalon read master on the DMA arbiter (it gets the bus only while the
// CPU has nothing outstanding). Page walk: CR3 -> page directory entry -> page table entry
// (4 KB pages; no PSE on a 486).
// TRAIL = 1 (core 3): after the first snapshot that finds the trail frozen, the core's commit trail (c3_dbg, 2048
// entries, oldest first) is printed once: a header line "R www cccccccc cccccccc nnnnnnnn" (www = the write pointer,
// then the run-time freeze rule cfg high / low, the entry count), then one line per entry "T fff eeeeeeee vvvvvvvv
// aaaaaaaa" (flags, linear EIP, value, address: see c3_dbg.v). tools/board_run.py decodes it.
// HS = 1 (core 3, another clock domain): the values come from a capture register (c3_dbgx) - a snapshot asks for
// them with cap_req and latches them at cap_done; frz is the trail's freeze bit, live through a synchronizer.
module dbg_snap #(parameter HS = 0, parameter TRAIL = 0) (
    input               clk,
    input               rst_n,
    input               trigger,                // level: a snapshot starts on its rising edge

    input       [31:0]  cpu_ip,                 // linear CS base + EIP
    input       [15:0]  cpu_cs,
    input       [31:0]  cpu_ss_base,
    input       [255:0] cpu_regs,               // { edi, esi, ebp, esp, ebx, edx, ecx, eax }
    input       [31:0]  cpu_cr3,
    input       [2559:0] cpu_extra,             // 80 more dwords to print (the core's branch trail etc.), 0 if none
    input               cpu_pg,
    output              cap_req,                // HS: take the CPU's values now (a pulse) ...
    input               cap_done,               // ... they are in place (a pulse)
    input               frz,                    // HS: the live freeze bit
    output      [10:0]  tr_ra,                  // TRAIL: the commit trail's read port (registered read, this clock)
    input       [107:0] tr_q,
    input       [10:0]  tr_wp,                  // ... the oldest entry (static once frozen)
    input       [63:0]  cfg,                    // ... the freeze rule (printed in the header)

    output reg  [31:0]  avm_address,
    output reg          avm_read,
    input               avm_waitrequest,
    input               avm_readdatavalid,
    input       [31:0]  avm_readdata,

    output              out_valid,              // text, one character at a time
    output      [7:0]   out_data,
    input               out_ready
);

localparam NSTK = 8, NCODE = 32, NALL = 40, NX = 80;
reg  [31:0] xr [0:NX-1];                        // the extra dwords, latched at the trigger
reg  [31:0] r [0:6];                            // ip cs ssb esp ebp cr3 code
(* ram_style = "block" *)
reg  [32:0] stk [0:NALL-1];                     // { valid, dword }: block RAM (written below, no reset)

reg         trig_d;
// automatic snapshots (for unattended board runs): when our core's trail freezes (cpu_extra
// dword 40 bit 0 rising), and every 2^27 cycles (~2.7 s at 50 MHz); the button still works
reg  [26:0] auto_cnt;
reg         frz_d;
wire        frz_b    = HS ? frz : cpu_extra[1280];
wire        trig_any = trigger || (frz_b && !frz_d) || (auto_cnt == 27'd0);
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin auto_cnt <= 27'd1; frz_d <= 1'b0; end
    else begin auto_cnt <= auto_cnt + 27'd1; if (st == S_IDLE) frz_d <= frz_b; end
end
reg  [2:0]  st;                                 // 0 idle 1 pde 2 pte 3 data 4 wait 5 print 6 capture (HS)
localparam  S_IDLE = 3'd0, S_PDE = 3'd1, S_PTE = 3'd2, S_DATA = 3'd3, S_WAIT = 3'd4, S_PRINT = 3'd5, S_CAP = 3'd6;
wire        start = st == S_IDLE && trig_any && !trig_d;
wire        latch = HS ? (st == S_CAP && cap_done) : start;     // the CPU's values are taken now
assign      cap_req = HS && start;
reg  [2:0]  ret_st;                             // where a read's data goes
reg  [6:0]  k;                                  // dword (stack, then code)
reg  [31:0] code_lin;
reg  [31:0] lin, pde;

// ---------------------------------------------------------------- text
// item i: 0 = header ("\r\nSNAP"), 1..7 registers, 8..103 stack and code; ch = character within
reg  [6:0]  it;
reg  [3:0]  ch;
function [7:0] hex(input [3:0] v);
    hex = (v < 4'd10) ? (8'h30 + v) : (8'h57 + v);
endfunction
reg  [7:0]  c;
reg         item_end;
always @* begin
    c = " "; item_end = 1'b0;
    if (it == 7'd0) begin
        case (ch)
            4'd0: c = 8'h0D; 4'd1: c = 8'h0A; 4'd2: c = "S"; 4'd3: c = "N"; 4'd4: c = "A";
            default: begin c = "P"; item_end = 1'b1; end
        endcase
    end else begin : val
        reg [31:0] v;
        reg        ok;
        reg        eol;
        v  = (it <= 7'd7) ? r[it - 7'd1] : (it > 7'd7 + NALL) ? xr[it - 7'd8 - NALL] : stk_rd[31:0];
        ok = (it <= 7'd7 || it > 7'd7 + NALL) ? 1'b1 : stk_rd[32];
        eol = (it[2:0] == 3'd7);                                     // after the registers (7), every 8 dwords (15, 23, ...)
        if (ch == 4'd0) c = " ";
        else if (ch <= 4'd8) c = ok ? hex(v[31 - 4 * (ch - 1) -: 4]) : "-";
        else if (ch == 4'd9) c = eol ? 8'h0D : " ";
        else c = 8'h0A;
        item_end = eol ? (ch == 4'd10) : (ch == 4'd8);
    end
end
// the trail: line j (0 = the header, 1..2048 the entries), character tc (34 per line)
localparam  S_TRAIL = 3'd7, TR_N = 2048;
reg  [11:0] tj;
reg  [5:0]  tc;
reg         dumped;
assign      tr_ra = tr_wp + tj[10:0] - 11'd1;                        // (entry tj - 1: read one cycle ahead of use)
wire [107:0] tsrc = tj == 12'd0 ? { 1'b0, tr_wp, cfg, 32'd0 + TR_N } : tr_q;
reg  [7:0]  tchr;
always @* begin
    case (tc)
        6'd0: tchr = tj == 12'd0 ? "R" : "T";
        6'd1, 6'd5, 6'd14, 6'd23: tchr = " ";
        6'd2, 6'd3, 6'd4: tchr = hex(tsrc[107 - 4 * (tc - 6'd2) -: 4]);
        6'd32: tchr = 8'h0D;
        6'd33: tchr = 8'h0A;
        default: tchr = tc < 6'd14 ? hex(tsrc[95 - 4 * (tc - 6'd6) -: 4]) : tc < 6'd23 ? hex(tsrc[63 - 4 * (tc - 6'd15) -: 4])
                                   : hex(tsrc[31 - 4 * (tc - 6'd24) -: 4]);
    endcase
end
assign out_valid = st == S_PRINT || st == S_TRAIL;

// stack buffer: a dword (or "not present") per read that ends a step
wire        stk_we = st == S_WAIT && avm_readdatavalid && (ret_st == S_DATA || !avm_readdata[0]);
// read is registered (block RAM): the dword of item 'it' is there one cycle after 'it'
// changes, and its first character (ch 0) is a space, so it is ready in time
reg  [32:0] stk_rd;
always @(posedge clk) begin
    if (stk_we) stk[k] <= { ret_st == S_DATA, ret_st == S_DATA ? avm_readdata : 32'd0 };
    stk_rd <= stk[it - 7'd8];
end
assign out_data  = st == S_TRAIL ? tchr : c;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        trig_d <= 1'b0; st <= S_IDLE; avm_read <= 1'b0; k <= 6'd0; it <= 7'd0; ch <= 4'd0; dumped <= 1'b0; tj <= 12'd0; tc <= 6'd0;
    end else begin
        if (TRAIL && !frz_b) dumped <= 1'b0;
        trig_d <= trig_any;
        case (st)
        S_IDLE: if (start && HS) st <= S_CAP;
                else if (start) begin
            // { edi, esi, ebp, esp, ebx, edx, ecx, eax } = cpu_regs[255:0]
            r[0]  <= cpu_ip;
            r[1]  <= { 16'd0, cpu_cs };
            r[2]  <= cpu_ss_base;
            r[3]  <= cpu_regs[159:128];   // esp
            r[4]  <= cpu_regs[191:160];   // ebp
            r[5]  <= cpu_cr3;
            lin <= cpu_ss_base + cpu_regs[159:128];
            // the code window: around CS:IP, or (our core's trail frozen: cpu_extra dword 20) around the
            // instruction that made the last recorded transfer (trail dword 0)
            code_lin <= (cpu_extra[1280] ? { cpu_extra[31:2], 2'b00 } : { cpu_ip[31:2], 2'b00 }) - 32'h40;
            r[6] <= (cpu_extra[1280] ? { cpu_extra[31:2], 2'b00 } : { cpu_ip[31:2], 2'b00 }) - 32'h40;
            k <= 7'd0;
            st <= cpu_pg ? S_PDE : S_DATA;
        end
        S_CAP: if (latch) begin
            r[0]  <= cpu_ip;
            r[1]  <= { 16'd0, cpu_cs };
            r[2]  <= cpu_ss_base;
            r[3]  <= cpu_regs[159:128];
            r[4]  <= cpu_regs[191:160];
            r[5]  <= cpu_cr3;
            lin <= cpu_ss_base + cpu_regs[159:128];
            code_lin <= (cpu_extra[1280] ? { cpu_extra[31:2], 2'b00 } : { cpu_ip[31:2], 2'b00 }) - 32'h40;
            r[6] <= (cpu_extra[1280] ? { cpu_extra[31:2], 2'b00 } : { cpu_ip[31:2], 2'b00 }) - 32'h40;
            k <= 7'd0;
            st <= cpu_pg ? S_PDE : S_DATA;
        end
        S_PDE, S_PTE, S_DATA: begin
            // issue the read set up on entry (address computed below on each step)
            if (!avm_read) begin
                avm_read <= 1'b1;
                if (st == S_PDE)  avm_address <= { cpu_cr3_l[31:12], lin[31:22], 2'b00 };
                if (st == S_PTE)  avm_address <= { pde[31:12], lin[21:12], 2'b00 };
                if (st == S_DATA) avm_address <= pg_l ? { pde[31:12], lin[11:2], 2'b00 } : { lin[31:2], 2'b00 };
                ret_st <= st;
            end else if (!avm_waitrequest) begin
                avm_read <= 1'b0;
                st <= S_WAIT;
            end
        end
        S_WAIT: if (avm_readdatavalid) begin
            case (ret_st)
            S_PDE: if (avm_readdata[0]) begin pde <= avm_readdata; st <= S_PTE; end
                   else step();
            S_PTE: if (avm_readdata[0]) begin pde <= avm_readdata; st <= S_DATA; end      // pde now holds the PTE
                   else step();
            default: step();
            endcase
        end
        S_PRINT: if (out_ready) begin
            if (item_end) begin
                ch <= 4'd0;
                if (it == 7'd7 + NALL + NX) begin
                    it <= 7'd0;
                    if (TRAIL && frz_b && !dumped) begin st <= S_TRAIL; dumped <= 1'b1; tj <= 12'd0; tc <= 6'd0; end
                    else st <= S_IDLE;
                end
                else it <= it + 7'd1;
            end else ch <= ch + 4'd1;
        end
        S_TRAIL: if (out_ready) begin
            if (tc == 6'd33) begin
                tc <= 6'd0;
                if (tj == TR_N) st <= S_IDLE;
                tj <= tj + 12'd1;
            end else tc <= tc + 6'd1;
        end
        default: st <= S_IDLE;
        endcase
    end
end

// the CR3 and paging bit of the snapshot (the CPU's own can change while the stack is read)
reg  [31:0] cpu_cr3_l;
reg         pg_l;
integer xi;
always @(posedge clk) if (latch) begin
    cpu_cr3_l <= cpu_cr3; pg_l <= cpu_pg;
    for (xi = 0; xi < NX; xi = xi + 1) xr[xi] <= cpu_extra[32*xi +: 32];
end

`ifdef VERILATOR
reg [2:0] st_d;
always @(posedge clk) begin
    st_d <= st;
    if (st != st_d) $display("[snap] state %0d -> %0d (k %0d, lin %h, addr %h)", st_d, st, k, lin, avm_address);
end
`endif

task step;
    begin
        lin <= (k == NSTK - 1) ? code_lin : lin + 32'd4;
        if (k == NALL - 1) begin st <= S_PRINT; it <= 7'd0; ch <= 4'd0; end
        else begin k <= k + 7'd1; st <= pg_l ? S_PDE : S_DATA; end
    end
endtask

endmodule
