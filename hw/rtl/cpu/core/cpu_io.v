// cpu_io: our I/O port unit (IN / OUT / INS / OUTS) - same bus behaviour as ao486's
// avalon_io: dword-aligned Avalon accesses with byte enables, a second access when an
// operand crosses a dword, unmapped ports (this SoC's map) read FFFFFFFFh and are not put
// on the bus (ao486 also kept 38Ah / 38Bh off it - the OPL3's second bank - fixed, patch
// 0030), ports 20h / 70h / A0h / 388h read with the upper half forced to FFFFh, and an
// access starts only when the memory unit has no write outstanding (dcache_busy == 0).
module cpu_io(
    input               clk,
    input               rst_n,
    input               dcache_busy,
    input               rd_do,              // hold until done
    input               wr_do,
    input       [15:0]  port,
    input       [2:0]   len,                // 1, 2, 4
    input       [31:0]  wdata,
    output reg          done,               // one-cycle pulse
    output reg  [31:0]  rdata,              // right-aligned
    output reg  [15:0]  avalon_io_address,
    output reg  [3:0]   avalon_io_byteenable,
    output              avalon_io_read,
    output              avalon_io_write,
    output      [31:0]  avalon_io_writedata,
    input               avalon_io_readdatavalid,
    input       [31:0]  avalon_io_readdata,
    input               avalon_io_waitrequest
);

localparam [2:0] S_IDLE = 3'd0, S_W1 = 3'd1, S_W2 = 3'd2, S_R1 = 3'd3, S_R2 = 3'd4, S_DONE = 3'd5;
reg [2:0] state;
reg       rd_reg, wr_reg;

// unmapped ports (oob): decided when the address is loaded and kept in a register (85 MHz: the range compares were
// in front of every device's port decode)
function oob_f(input [15:0] a, input [1:0] b);
    oob_f =
    (a >= 16'h0010 && a < 16'h0020) || (a == 16'h0020 && b == 2'b00) ||
    (a >= 16'h0024 && a < 16'h0040) || (a >= 16'h0044 && a < 16'h0060) || (a >= 16'h0068 && a < 16'h0070) ||
    (a == 16'h0070 && b == 2'b00) || (a >= 16'h0074 && a < 16'h0080) ||
    (a == 16'h00A0 && b == 2'b00) || (a >= 16'h00A4 && a < 16'h00C0) ||
    (a >= 16'h00E0 && a < 16'h00E8) || (a == 16'h00EC) || (a >= 16'h00F4 && a < 16'h01CC) ||
    (a >= 16'h01D4 && a < 16'h01F0) || (a >= 16'h01F8 && a < 16'h0200) || (a >= 16'h0208 && a < 16'h0220) || (a >= 16'h0230 && a < 16'h02A0) || (a >= 16'h02C0 && a < 16'h0300) ||
    (a >= 16'h0320 && a < 16'h0330) || (a >= 16'h0334 && a < 16'h0388) ||
    (a >= 16'h038C && a < 16'h03B0) ||     // (0x38A / 0x38B, OPL3 bank 2, reach the bus)
    // (0x200-0x207: the game port 0x201 and the USB diagnostics 0x204-0x207 reach the bus - gameport.v)
    (a >= 16'h03E0 && a < 16'h03F0) || (a >= 16'h03F8 && a < 16'h0400) || (a >= 16'h0404 && a < 16'h8888) ||
    (a >= 16'h88A0);                    // (0x8888-0x889F: console, exit, settings flash, the disk size port, the CD port)
endfunction
reg oob;
wire [15:0] a = avalon_io_address;
assign avalon_io_read  = rd_reg && ~oob;
assign avalon_io_write = wr_reg && ~oob;
wire [31:0] rfinal = oob ? 32'hFFFFFFFF :
                     (a == 16'h0020 || a == 16'h0070 || a == 16'h00A0 || a == 16'h0388) ? { 16'hFFFF, avalon_io_readdata[15:0] } :
                     avalon_io_readdata;

// byte enables / data of the first and second access
wire [7:0]  be8  = ((8'd1 << len) - 8'd1) << port[1:0];
wire        two  = be8[7:4] != 4'd0;
wire [63:0] wsh  = { 32'd0, wdata } << { port[1:0], 3'b000 };
wire [15:0] next = { port[15:2], 2'b00 } + 16'd4;
// (85 MHz timing) both halves of the write data are loaded at the start, a registered half select drives the bus: the
// second half's load no longer waits for the I/O waitrequest (the device decode -> VGA take_i -> waitrequest path)
reg  [31:0] wd_lo, wd_hi;
reg         part2;
assign avalon_io_writedata = part2 ? wd_hi : wd_lo;

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        state <= S_IDLE; rd_reg <= 1'b0; wr_reg <= 1'b0; done <= 1'b0; rdata <= 32'd0;
        avalon_io_address <= 16'd0; avalon_io_byteenable <= 4'd0; oob <= 1'b0; wd_lo <= 32'd0; wd_hi <= 32'd0; part2 <= 1'b0;
    end
    else begin
        done <= 1'b0;
        case(state)
        S_IDLE: if(~dcache_busy) begin
            if(wr_do) begin
                avalon_io_address <= { port[15:2], 2'b00 }; avalon_io_byteenable <= be8[3:0]; oob <= oob_f({ port[15:2], 2'b00 }, be8[1:0]);
                wd_lo <= wsh[31:0]; wd_hi <= wsh[63:32]; part2 <= 1'b0; wr_reg <= 1'b1; state <= S_W1;
            end
            else if(rd_do) begin
                avalon_io_address <= { port[15:2], 2'b00 }; avalon_io_byteenable <= be8[3:0]; oob <= oob_f({ port[15:2], 2'b00 }, be8[1:0]);
                rd_reg <= 1'b1; state <= S_R1;
            end
        end
        S_W1: if(~avalon_io_waitrequest || oob) begin
            if(two) begin avalon_io_address <= next; avalon_io_byteenable <= be8[7:4]; oob <= oob_f(next, be8[5:4]); part2 <= 1'b1; state <= S_W2; end
            else begin wr_reg <= 1'b0; done <= 1'b1; state <= S_DONE; end
        end
        S_W2: if(~avalon_io_waitrequest || oob) begin wr_reg <= 1'b0; done <= 1'b1; state <= S_DONE; end
        S_R1: begin
            if(avalon_io_readdatavalid || oob) begin
                rdata <= rfinal >> { port[1:0], 3'b000 };
                if(two) begin avalon_io_address <= next; avalon_io_byteenable <= be8[7:4]; oob <= oob_f(next, be8[5:4]); rd_reg <= 1'b1; state <= S_R2; end
                else begin rd_reg <= 1'b0; done <= 1'b1; state <= S_DONE; end
            end
            else if(~avalon_io_waitrequest) rd_reg <= 1'b0;
        end
        S_R2: begin
            if(avalon_io_readdatavalid || oob) begin
                // the bytes of the second dword go above those of the first
                case({ len, port[1:0] })
                { 3'd2, 2'd3 }: rdata <= { 16'd0, rfinal[7:0],  rdata[7:0] };
                { 3'd4, 2'd1 }: rdata <= { rfinal[7:0],  rdata[23:0] };
                { 3'd4, 2'd2 }: rdata <= { rfinal[15:0], rdata[15:0] };
                default:        rdata <= { rfinal[23:0], rdata[7:0] };
                endcase
                rd_reg <= 1'b0; done <= 1'b1; state <= S_DONE;
            end
            else if(~avalon_io_waitrequest) rd_reg <= 1'b0;
        end
        default: state <= S_IDLE;                       // S_DONE: the caller drops its request
        endcase
    end
end

`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) the write data loaded the old way: the second half from wsh in S_W1
reg [31:0] wd_o;
integer t85_n = 0;
always @(posedge clk or negedge rst_n)
    if (!rst_n) wd_o <= 32'd0;
    else if (state == S_IDLE && ~dcache_busy && wr_do) wd_o <= wsh[31:0];
    else if (state == S_W1 && (~avalon_io_waitrequest || oob) && two) wd_o <= wsh[63:32];
always @(negedge clk) if (rst_n && wd_o !== avalon_io_writedata && t85_n < 20) begin
    t85_n = t85_n + 1;
    $display("[t85] ERROR cpu_io writedata %h, old %h at %0t", avalon_io_writedata, wd_o, $time);
end
// synthesis translate_on
`endif

endmodule
