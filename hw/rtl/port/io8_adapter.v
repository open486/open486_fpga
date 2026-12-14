// The CPU's I/O bus (32-bit, dword address + byte enables) -> 8-bit I/O port bus (pc_peripherals).
//
// Each read is held for exactly two cycles and readdata is taken at the end of the second; the devices act on the
// first cycle only and have their data registered by the second. Writes are one cycle. Enabled byte lanes are
// handled in order, low lane first.
//
// p_address is the byte port address; the SoC decodes it and muxes p_readdata.
module io8_adapter (
    input               clk,
    input               rst_n,

    // CPU side (avalon_io)
    input       [15:0]  address,                // dword-aligned
    input       [3:0]   byteenable,
    input               read,
    input               write,
    input       [31:0]  writedata,
    output              waitrequest,
    output reg          readdatavalid,
    output reg  [31:0]  readdata,

    // 8-bit port bus
    output reg  [15:0]  p_address,
    output reg          p_read,
    output reg          p_write,
    output reg  [7:0]   p_writedata,
    input       [7:0]   p_readdata
);

localparam S_IDLE = 2'd0, S_NEXT = 2'd1, S_READ2 = 2'd2;

reg [1:0]  state;
reg        is_read;
reg [13:0] word;
reg [3:0]  lanes;
reg [31:0] wdata;
reg        p_read_2nd;                          // p_read is in its second (final) cycle

wire [1:0] lane = lanes[0] ? 2'd0 : lanes[1] ? 2'd1 : lanes[2] ? 2'd2 : 2'd3;

assign waitrequest = (state != S_IDLE);

always @(posedge clk) begin
    if (!rst_n) begin
        state         <= S_IDLE;
        readdatavalid <= 1'b0;
        p_read        <= 1'b0;
        p_write       <= 1'b0;
        p_read_2nd    <= 1'b0;
    end else begin
        readdatavalid <= 1'b0;
        p_write       <= 1'b0;
        case (state)
            S_IDLE: if (read || write) begin
                is_read  <= read;
                word     <= address[15:2];
                lanes    <= byteenable;
                wdata    <= writedata;
                readdata <= 32'hFFFF_FFFF;
                state    <= S_NEXT;
            end
            S_NEXT: begin
                if (lanes == 4'd0) begin
                    readdatavalid <= is_read;
                    state         <= S_IDLE;
                end else begin
                    p_address   <= { word, lane };
                    p_writedata <= wdata[lane*8 +: 8];
                    if (is_read) begin
                        p_read <= 1'b1;
                        state  <= S_READ2;
                    end else begin
                        p_write      <= 1'b1;
                        lanes[lane]  <= 1'b0;
                    end
                end
            end
            S_READ2: begin                      // p_read has been high for one cycle; hold one more
                if (!p_read_2nd) begin
                    p_read_2nd <= 1'b1;
                end else begin
                    readdata[lane*8 +: 8] <= p_readdata;
                    lanes[lane] <= 1'b0;
                    p_read      <= 1'b0;
                    p_read_2nd  <= 1'b0;
                    state       <= S_NEXT;
                end
            end
            default: state <= S_IDLE;
        endcase
    end
end

endmodule
