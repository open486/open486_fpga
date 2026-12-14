// Boot configuration: plays a table of management-register writes, then reports done.
//
// Replaces the register setup the original Nios II firmware did before releasing the
// CPU (PIT and RTC timing, CMOS contents, and later floppy / hard disk geometry).
// The table is made by tools/mkbootcfg.py: one 64-bit entry per line,
//     { dev[7:0], 8'h00, addr[15:0], data[31:0] }
// and ends at the first entry with dev == 8'hFF.
//
// Devices: 1 = pit.mgmt, 2 = rtc.mgmt (more as they are added).
// One write is issued every other cycle on the shared cfg_* bus; cfg_dev selects the target.
module boot_config #(
    parameter CFG_INIT  = "",
    parameter CFG_WORDS = 512
)(
    input               clk,
    input               rst_n,
    input               start,                  // level: begin once this is high

    output reg  [7:0]   cfg_dev,
    output reg  [15:0]  cfg_addr,
    output reg  [31:0]  cfg_data,
    output reg          cfg_write,

    output reg          done
);

localparam AW = $clog2(CFG_WORDS);

reg [63:0] table_rom [0:CFG_WORDS-1];
integer i;
initial begin
    for (i = 0; i < CFG_WORDS; i = i + 1) table_rom[i] = { 8'hFF, 56'd0 };
    if (CFG_INIT != "") $readmemh(CFG_INIT, table_rom);
end

reg [AW-1:0] idx;
reg [63:0]   q;
reg          phase;                             // 0: q is being fetched, 1: q valid

always @(posedge clk) q <= table_rom[idx];

always @(posedge clk) begin
    if (!rst_n) begin
        idx       <= {AW{1'b0}};
        phase     <= 1'b0;
        cfg_write <= 1'b0;
        done      <= 1'b0;
    end else begin
        cfg_write <= 1'b0;
        if (start && !done) begin
            phase <= ~phase;
            if (phase) begin
                if (q[63:56] == 8'hFF || idx == CFG_WORDS - 1) begin
                    done <= 1'b1;
                end else begin
                    cfg_dev   <= q[63:56];
                    cfg_addr  <= q[47:32];
                    cfg_data  <= q[31:0];
                    cfg_write <= 1'b1;
                    idx       <= idx + 1'b1;
                end
            end
        end
    end
end

endmodule
