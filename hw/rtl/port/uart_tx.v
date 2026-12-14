// Minimal 8N1 UART transmitter. `ready` is high when a new byte can be accepted.
module uart_tx #(
    parameter CLKS_PER_BIT = 434                // 50 MHz / 115200
)(
    input           clk,
    input           rst_n,
    input           valid,
    input   [7:0]   data,
    output          ready,
    output reg      tx
);

reg [9:0]  shift;                               // {stop, data[7:0], start}
reg [3:0]  bits_left;
reg [15:0] count;

assign ready = (bits_left == 4'd0);

always @(posedge clk) begin
    if (!rst_n) begin
        tx        <= 1'b1;
        bits_left <= 4'd0;
        count     <= 16'd0;
    end else if (ready) begin
        if (valid) begin
            shift     <= { 1'b1, data, 1'b0 };
            bits_left <= 4'd10;
            count     <= CLKS_PER_BIT - 1;
            tx        <= 1'b0;
        end
    end else if (count != 16'd0) begin
        count <= count - 16'd1;
    end else begin
        shift     <= { 1'b1, shift[9:1] };
        bits_left <= bits_left - 4'd1;
        count     <= CLKS_PER_BIT - 1;
        tx        <= (bits_left == 4'd1) ? 1'b1 : shift[1];
    end
end

endmodule
