// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's memory map: routes the CPU / DMA / blitter master (after avm_dma_arb) to DDR3 or to the VGA.
//
//   00000000-0009FFFF  RAM            -> DDR3, same address
//   000A0000-000BFFFF  VGA memory     -> the VGA port (byte address as given)
//                      (H1) A0000-AFFFF while win_en: the ASVGA bank window -> DDR3 08000000 + win_bank x 64 KB
//   000C0000-07FFFFFF  RAM            -> DDR3, same address (BIOS images at C0000 / F0000 included)
//   E0000000-E0FFFFFF  linear frame buffer (ASVGA) -> DDR3 08000000-08FFFFFF
//                      (MMV = 1: E0FFF000-E0FFFFFF -> the VGA port too: the blitter's registers, address as given)
//   FFFF0000-FFFFFFFF  reads: the BIOS at F0000-FFFFF (the reset vector's alias, as on a PC); writes ignored
//   anything else      reads all ones, writes ignored
//
// One transfer at a time (as ao486's pc_bus): a read burst holds the next command back until its last beat is in.
// A burst that crosses a 64 KB boundary (the regions' granularity) - e.g. a code fetch at 9FFF4h, a 3-dword write at
// BFFF8h - is split into single beats, each sent to its own region. Our masters' bursts are at most 4 beats.
module mem_map #(
    parameter MMV = 0                           // 1 (core 3, bus75): E0FFF000-E0FFFFFF (the blitter's / hardware cursor's
                                                // registers) go to the device port as well (pc_soc takes them there)
)(
    input               clk,
    input               rst_n,
    input               win_en,                 // (H1) A0000-AFFFF -> the framebuffer bank win_bank
    input       [7:0]   win_bank,

    // master
    input       [31:0]  m_address,              // byte address (dword aligned)
    input       [3:0]   m_byteenable,
    input       [2:0]   m_burstcount,
    input               m_read,
    input               m_write,
    input       [31:0]  m_writedata,
    output              m_waitrequest,
    output              m_readdatavalid,
    output      [31:0]  m_readdata,

    // DDR3
    output      [31:0]  d_address,
    output      [3:0]   d_byteenable,
    output      [2:0]   d_burstcount,
    output              d_read,
    output              d_write,
    output      [31:0]  d_writedata,
    input               d_waitrequest,
    input               d_readdatavalid,
    input       [31:0]  d_readdata,

    // VGA memory (A0000-BFFFF)
    output      [31:0]  v_address,
    output      [3:0]   v_byteenable,
    output      [2:0]   v_burstcount,
    output              v_read,
    output              v_write,
    output      [31:0]  v_writedata,
    input               v_waitrequest,
    input               v_readdatavalid,
    input       [31:0]  v_readdata
);

localparam T_DDR = 2'd0, T_VGA = 2'd1, T_NONE = 2'd2;

// region and DDR3 address of a byte address (wr: the access is a write - the BIOS alias is read-only)
function [1:0] region(input [31:0] a, input wr);
    if (a[31:27] == 5'd0)       region = (a[26:17] == 10'd5 && !(win_en && !a[16])) ? T_VGA : T_DDR;  // A0000-BFFFF: VGA
    else if (MMV != 0 && a[31:12] == 20'hE0FFF) region = T_VGA;
    else if (a[31:24] == 8'hE0) region = T_DDR;
    else if (a[31:16] == 16'hFFFF && !wr) region = T_DDR;
    else                        region = T_NONE;
endfunction
function [31:0] ddr_addr(input [31:0] a);
    ddr_addr = (a[31:27] == 5'd0 && win_en && a[26:16] == 11'h00A) ? { 8'h08, win_bank, a[15:0] } :
               (a[31:27] == 5'd0) ? a :
               (a[31:24] == 8'hE0) ? { 8'h08, a[23:0] } : { 16'h000F, a[15:0] };
endfunction

localparam S_IDLE = 2'd0, S_READ = 2'd1, S_WRITE = 2'd2, S_SPLIT = 2'd3;
reg  [1:0]  st;
reg  [1:0]  sel;                                // the target of the burst in flight (S_READ / S_WRITE)
reg  [2:0]  left;                               // beats still to come
reg  [31:0] sa;                                 // S_SPLIT: the next beat's address
reg         srd;                                // S_SPLIT: a read burst
reg         sgo;                                // S_SPLIT read: the beat's command is out, waiting for its data
reg  [3:0]  sbe;                                // S_SPLIT read: the byte enables of the burst

wire [2:0]  bc     = (m_burstcount == 3'd0) ? 3'd1 : m_burstcount;
// crosses a 64 KB boundary: the beat index of the last dword overflows the 64 KB page
wire        xing  = m_address[15:4] == 12'hFFF && ({ 1'b0, m_address[3:2] } + bc) > 3'd4;
wire        idle_go = st == S_IDLE && (m_read || m_write);

// the current beat: its target, its address, whether it is a single beat of a split burst
wire        split_now = (st == S_IDLE && xing) || st == S_SPLIT;
wire [31:0] cur_a  = (st == S_SPLIT) ? sa : m_address;
wire        cur_wr = (st == S_SPLIT) ? !srd : m_write;
wire [1:0]  cur_t  = (st == S_READ || st == S_WRITE) ? sel : region(cur_a, cur_wr);

// command out: in IDLE (any burst's first command), S_WRITE (the burst's next beats), S_SPLIT (each beat; a read's
// command once per beat, before its data)
wire        c_read  = (st == S_IDLE && m_read && !xing) || (st == S_SPLIT && srd && !sgo && left != 3'd0);
wire        c_write = ((st == S_IDLE || st == S_WRITE) && m_write) || (st == S_SPLIT && !srd && m_write);
wire        c_wait  = (cur_t == T_DDR) ? d_waitrequest : (cur_t == T_VGA) ? v_waitrequest : 1'b0;
wire        c_take  = (c_read || c_write) && !c_wait;

wire [31:0] c_daddr = ddr_addr(cur_a);
wire [2:0]  c_bc    = split_now ? 3'd1 : bc;
wire [3:0]  c_be    = (st == S_SPLIT && srd) ? sbe : m_byteenable;

assign d_address    = c_daddr;
assign d_byteenable = c_be;
assign d_burstcount = c_bc;
assign d_read       = c_read  && cur_t == T_DDR;
assign d_write      = c_write && cur_t == T_DDR;
assign d_writedata  = m_writedata;
assign v_address    = cur_a;
assign v_byteenable = c_be;
assign v_burstcount = c_bc;
assign v_read       = c_read  && cur_t == T_VGA;
assign v_write      = c_write && cur_t == T_VGA;
assign v_writedata  = m_writedata;

// the master waits: for its command to be taken; a split read is taken at once (its beats follow as data); while a
// read burst's data is still coming
assign m_waitrequest = (st == S_IDLE)  ? ((xing && m_read) ? 1'b0 : c_wait) :
                       (st == S_WRITE) ? c_wait :
                       (st == S_SPLIT) ? (srd ? 1'b1 : c_wait) : 1'b1;

// read data: from the target of the read in flight (only one is ever busy); unmapped reads answer all ones at once
reg         none_rv;                            // a beat of an unmapped read
wire [1:0]  rsel = (st == S_SPLIT) ? region(sa, 1'b0) : sel;
assign m_readdatavalid = none_rv || ((st == S_READ || (st == S_SPLIT && srd && sgo)) &&
                                     ((rsel == T_DDR) ? d_readdatavalid : (rsel == T_VGA) ? v_readdatavalid : 1'b0));
assign m_readdata      = none_rv ? 32'hFFFF_FFFF : (rsel == T_VGA) ? v_readdata : d_readdata;

wire        r_beat = m_readdatavalid;           // a read beat arrived (S_READ / split read)

always @(posedge clk) begin
    if (!rst_n) begin
        st <= S_IDLE; sel <= T_DDR; left <= 3'd0; sa <= 32'd0; srd <= 1'b0; sgo <= 1'b0; sbe <= 4'd0; none_rv <= 1'b0;
    end else begin
        none_rv <= 1'b0;
        case (st)
        S_IDLE: if (idle_go) begin
            if (xing) begin
                // split: a read is taken now; a write's first beat goes out as a single beat (or from S_SPLIT, if
                // its target waits)
                srd <= m_read; sbe <= m_byteenable; sgo <= 1'b0; st <= S_SPLIT;
                if (m_write && c_take) begin sa <= m_address + 32'd4; left <= bc - 3'd1; end
                else                   begin sa <= m_address;         left <= bc;          end
            end else if (c_take) begin
                sel <= cur_t;
                if (m_read) begin
                    left <= bc; st <= S_READ;
                    if (cur_t == T_NONE) none_rv <= 1'b1;
                end else if (bc != 3'd1) begin
                    left <= bc - 3'd1; st <= S_WRITE;
                end
            end
        end
        S_READ: begin
            if (sel == T_NONE && left != 3'd1) none_rv <= 1'b1;         // unmapped: one beat per clock
            if (r_beat) begin
                left <= left - 3'd1;
                if (left == 3'd1) st <= S_IDLE;
            end
        end
        S_WRITE: if (c_take) begin
            left <= left - 3'd1;
            if (left == 3'd1) st <= S_IDLE;
        end
        default: begin                                                  // S_SPLIT
            if (srd) begin
                if (c_take) begin
                    sgo <= 1'b1;
                    if (cur_t == T_NONE) none_rv <= 1'b1;
                end
                if (r_beat) begin
                    sgo <= 1'b0; sa <= sa + 32'd4; left <= left - 3'd1;
                    if (left == 3'd1) st <= S_IDLE;
                end
            end else if (c_take) begin
                sa <= sa + 32'd4; left <= left - 3'd1;
                if (left == 3'd1) st <= S_IDLE;
            end
        end
        endcase
    end
end

endmodule
