// Triple-fault report (build option TF_LOG): when the CPU shuts down, print core 2's fault log
// (cpu_core2 dbg_extra, TF_LOG) on the UART as
//
//   \r\nTF\r\n then NW dwords, 8 hex digits each, 4 per line
//
// and only then raise 'done' (pc_soc holds the board reset for a shutdown until it is set): 2^20 cycles
// (21 ms) after the last character is handed over, for the UART path's buffer (~40 characters) to drain.
// About 250 characters: ~22 ms at 115200 baud.
module tf_report #(
    parameter NW = 22
)(
    input               clk,
    input               rst_n,
    input               trigger,                // the CPU's shutdown state (level)
    input  [NW*32-1:0]  data,
    output reg          done,
    output              out_valid,
    output      [7:0]   out_data,
    input               out_ready
);

reg [NW*32-1:0] d;
reg         busy;
reg [2:0]   hdr;                                // 0-5: "\r\nTF\r\n", 6: the dwords
reg [5:0]   dw;                                 // dword
reg [3:0]   ch;                                 // 0-7 hex digits, 8 separator, 9 '\n' after '\r'
reg         sent;
reg [20:0]  drain;

wire [3:0] nib = d[NW*32-1 -: 4];
wire [7:0] hex = nib < 4'd10 ? 8'h30 + { 4'd0, nib } : 8'h57 + { 4'd0, nib };
wire       eol = dw[1:0] == 2'd3 || dw == NW - 1;
reg  [7:0] c;
always @* begin
    case (hdr)
        3'd0: c = 8'h0D; 3'd1: c = 8'h0A; 3'd2: c = "T"; 3'd3: c = "F"; 3'd4: c = 8'h0D; 3'd5: c = 8'h0A;
        default: c = ch < 4'd8 ? hex : ch == 4'd8 ? (eol ? 8'h0D : 8'h20) : 8'h0A;
    endcase
end
assign out_valid = busy;
assign out_data  = c;

always @(posedge clk) begin
    if (!rst_n) begin busy <= 1'b0; done <= 1'b0; sent <= 1'b0; drain <= 21'd0; hdr <= 3'd0; dw <= 6'd0; ch <= 4'd0; end
    else if (sent) begin
        drain <= drain + 21'd1;
        if (drain[20]) done <= 1'b1;
    end
    else if (!busy) begin
        if (trigger) begin busy <= 1'b1; d <= data; hdr <= 3'd0; dw <= 6'd0; ch <= 4'd0; end
    end
    else if (out_ready) begin
        if (hdr != 3'd6) hdr <= hdr + 3'd1;
        else if (ch < 4'd8) begin ch <= ch + 4'd1; if (ch != 4'd7) d <= { d[NW*32-5:0], 4'd0 }; end
        else if (ch == 4'd8 && eol) ch <= 4'd9;
        else begin                                     // the separator is out: the next dword
            ch <= 4'd0; d <= { d[NW*32-5:0], 4'd0 };
            if (dw == NW - 1) begin busy <= 1'b0; sent <= 1'b1; end
            else dw <= dw + 6'd1;
        end
    end
end

endmodule
