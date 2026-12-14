// Minimal 8N1 UART receiver: `valid` pulses for one clock with each received byte.
module uart_rx #(
    parameter CLKS_PER_BIT = 434                // 50 MHz / 115200
)(
    input               clk,
    input               rst_n,
    input               rx,
    output reg          valid,
    output reg  [7:0]   data
);

reg [1:0]  rx_s;
reg [3:0]  bit_n;                               // 0 idle, 1 start, 2-9 data, 10 stop
reg [15:0] count;

always @(posedge clk) begin
    rx_s  <= { rx_s[0], rx };
    valid <= 1'b0;
    if (!rst_n) begin
        bit_n <= 4'd0; count <= 16'd0; rx_s <= 2'b11;
    end else if (bit_n == 4'd0) begin
        if (!rx_s[1]) begin bit_n <= 4'd1; count <= CLKS_PER_BIT / 2; end   // start bit: sample mid-bit
    end else if (count != 16'd0) begin
        count <= count - 16'd1;
    end else begin
        count <= CLKS_PER_BIT - 1;
        if (bit_n == 4'd1) begin
            if (rx_s[1]) bit_n <= 4'd0;                                     // a glitch, not a start bit
            else bit_n <= 4'd2;
        end else if (bit_n <= 4'd9) begin
            data  <= { rx_s[1], data[7:1] };
            bit_n <= bit_n + 4'd1;
        end else begin
            if (rx_s[1]) valid <= 1'b1;                                     // stop bit good
            bit_n <= 4'd0;
        end
    end
end
endmodule
