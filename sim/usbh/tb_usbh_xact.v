// usbh_line + usbh_xact against a behavioural low-speed device with its own bit clock (drift settable).
// Checks: token bytes (CRC5) against known captures (SETUP 0/0: 2D 00 10, IN 1/0: 69 01 E8, IN 1/1: 69 81 58),
// DATA packets with CRC16 and bit stuffing both ways, IN results (DATA0 / DATA1, zero length, NAK, STALL,
// no answer), receive errors (CRC, PID check, stuff error, babble) are not ACKed, and the device's clock at
// -1.5 % / +1.5 %.
//   iverilog -g2005 -o tbx.vvp tb_usbh_xact.v ../../hw/rtl/port/usbh_line.v ../../hw/rtl/port/usbh_xact.v && vvp tbx.vvp
`timescale 1ns/1ps
module tb_usbh_xact;

reg clk = 0, rst = 1;
always #41.667 clk = ~clk;              // 12 MHz

wire dp, dm;
reg  dev_oe = 0, dev_dp = 0, dev_dm = 1;
wire h_dp, h_dm, h_oe;
assign dp = h_oe ? h_dp : dev_oe ? dev_dp : 1'bz;
assign dm = h_oe ? h_dm : dev_oe ? dev_dm : 1'bz;
pulldown (dp);
pullup   (dm);                          // low-speed device pull-up on D-

wire       tx_go, tx_end, tx_take, tx_busy, rx_active, rx_byte, rx_eop, rx_err, rx_crc_ok, tx_crc;
wire [7:0] tx_data, rx_data;
usbh_line line (.clk(clk), .rst(rst), .dp_i(dp), .dm_i(dm), .dp_o(h_dp), .dm_o(h_dm), .oe(h_oe),
    .tx_go(tx_go), .tx_data(tx_data), .tx_end(tx_end), .tx_crc(tx_crc), .tx_take(tx_take), .tx_busy(tx_busy),
    .eop_go(1'b0), .reset_drv(1'b0),
    .rx_active(rx_active), .rx_byte(rx_byte), .rx_data(rx_data), .rx_eop(rx_eop), .rx_err(rx_err), .rx_crc_ok(rx_crc_ok), .line());

reg        go = 0;
reg [1:0]  kind;
reg [6:0]  addr;
reg [3:0]  endp;
reg        tog;
reg [3:0]  olen;
reg [63:0] odata;
wire [2:0] oidx;
wire       done, rtog, busy;
wire [2:0] res;
wire [63:0] rbuf;
wire [3:0] rlen;
usbh_xact x (.clk(clk), .rst(rst), .go(go), .kind(kind), .addr(addr), .endp(endp), .tog(tog), .olen(olen),
    .oidx(oidx), .obyte(odata[8*oidx +: 8]), .done(done), .res(res), .rbuf(rbuf), .rlen(rlen), .rtog(rtog),
    .busy(busy), .tx_go(tx_go), .tx_data(tx_data), .tx_end(tx_end), .tx_crc(tx_crc), .tx_take(tx_take), .tx_busy(tx_busy),
    .rx_active(rx_active), .rx_byte(rx_byte), .rx_data(rx_data), .rx_eop(rx_eop), .rx_err(rx_err), .rx_crc_ok(rx_crc_ok));

integer errors = 0;
real    bitp = 666.667;                 // device bit period (ns)

// ---------------------------------------------------------------- device: receive (sampled by time)
reg [7:0] rxb [0:31];
integer   rxn;
function [15:0] crc16(input integer from, input integer to);   // reflected, over rxb[from..to], inverted
    integer i, j; reg [15:0] c;
    begin
        c = 16'hFFFF;
        for (i = from; i <= to; i = i + 1) begin
            c = c ^ rxb[i];
            for (j = 0; j < 8; j = j + 1) c = c[0] ? (c >> 1) ^ 16'hA001 : c >> 1;
        end
        crc16 = ~c;
    end
endfunction

task dev_rx;                            // waits for a host packet; rxn = bytes after SYNC
    reg prev, b; integer ones, nb; reg [7:0] cur; reg fin;
    begin
        wait (dp === 1'b1 && dm === 1'b0);              // K: first SYNC bit
        #(666.667 / 2);
        prev = 1'b0; ones = 0; nb = 0; cur = 0; rxn = 0; fin = 0;
        while (!fin) begin
            if (dp === 1'b0 && dm === 1'b0) fin = 1;
            else begin
                b = (dp == prev); prev = dp;
                if (ones == 6) begin
                    if (b) begin $display("FAIL: host stuffing error"); errors = errors + 1; end
                    ones = 0;
                end else begin
                    ones = b ? ones + 1 : 0;
                    cur = { b, cur[7:1] }; nb = nb + 1;
                    if (nb[2:0] == 0) begin
                        if (nb == 8) begin if (cur !== 8'h80) begin $display("FAIL: SYNC %02x", cur); errors = errors + 1; end end
                        else begin rxb[rxn] = cur; rxn = rxn + 1; end
                    end
                end
                #666.667;
            end
        end
        wait (dp === 1'b0 && dm === 1'b1);
    end
endtask

// ---------------------------------------------------------------- device: transmit (own bit clock)
reg [7:0] txb [0:15];
task dev_tx(input integer n, input stuff_bad);         // SYNC + txb[0..n-1]; stuff_bad: no stuff bit after 6 ones
    integer i, j, ones; reg lvl, b; reg [7:0] cur;
    begin
        #(5 * 666.667);                                 // turnaround
        dev_oe = 1; lvl = 0; ones = 0;
        for (i = -1; i < n; i = i + 1) begin
            cur = (i < 0) ? 8'h80 : txb[i];
            for (j = 0; j < 8; j = j + 1) begin
                b = cur[j];
                if (!b) lvl = ~lvl;
                dev_dp = lvl; dev_dm = ~lvl; #(bitp);
                ones = b ? ones + 1 : 0;
                if (ones == 6) begin
                    if (!stuff_bad) begin lvl = ~lvl; dev_dp = lvl; dev_dm = ~lvl; #(bitp); end
                    ones = 0;
                end
            end
        end
        dev_dp = 0; dev_dm = 0; #(2 * bitp);
        dev_dp = 0; dev_dm = 1; #(bitp);
        dev_oe = 0;
    end
endtask
task dev_data(input [7:0] pid, input [63:0] d, input integer len, input bad_crc, input integer extra);
    integer i; reg [15:0] c;
    begin
        txb[0] = pid;
        for (i = 0; i < len; i = i + 1) begin txb[1 + i] = d[8*i +: 8]; rxb[i] = d[8*i +: 8]; end
        c = (len == 0) ? 16'h0000 : crc16(0, len - 1);
        if (bad_crc) c = c ^ 16'h0100;
        txb[1 + len] = c[7:0]; txb[2 + len] = c[15:8];
        for (i = 0; i < extra; i = i + 1) txb[3 + len + i] = 8'h55;
        dev_tx(len + 3 + extra, 1'b0);
    end
endtask

// ---------------------------------------------------------------- host side helpers
integer ndone = 0, n0 = 0;
task host_go(input [1:0] kd, input [6:0] ad, input [3:0] ep, input tg, input [3:0] ol, input [63:0] od);
    begin
        n0 = ndone;
        @(posedge clk); kind = kd; addr = ad; endp = ep; tog = tg; olen = ol; odata = od; go = 1;
        @(posedge clk); go = 0;
    end
endtask
reg [2:0] got_res;
always @(posedge clk) if (done) begin got_res <= res; ndone <= ndone + 1; end
task host_wait; begin wait (ndone > n0); @(posedge clk); end endtask

task expect_tok(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [8*16-1:0] what);
    begin
        dev_rx;
        if (rxn != 3 || rxb[0] !== b0 || rxb[1] !== b1 || rxb[2] !== b2) begin
            $display("FAIL: %0s token: %0d bytes %02x %02x %02x (expected %02x %02x %02x)", what, rxn, rxb[0], rxb[1],
                     rxb[2], b0, b1, b2); errors = errors + 1;
        end
    end
endtask
task expect_res(input [2:0] r, input [8*24-1:0] what);
    begin
        host_wait;
        if (got_res !== r) begin $display("FAIL: %0s: result %0d (expected %0d)", what, got_res, r); errors = errors + 1; end
        else $display("%0s: ok", what);
    end
endtask
task expect_no_packet(input [8*24-1:0] what);   // the host must not send (no ACK after a bad packet)
    begin
        fork : w
            begin wait (h_oe === 1'b1); $display("FAIL: %0s: host sent a packet", what); errors = errors + 1; disable w; end
            begin #(40 * 666.667); disable w; end
        join
    end
endtask

localparam RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2, RES_DATA = 3'd3, RES_TOUT = 3'd4, RES_ERR = 3'd5;
integer d;
reg [63:0] pat;

initial begin
    #500 rst = 0; #2000;

    // tokens: known captures
    fork host_go(2'd0, 7'd0, 4'd0, 1'b0, 4'd8, 64'h0000_0008_0000_0680);
         begin expect_tok(8'h2D, 8'h00, 8'h10, "SETUP 0/0");
               dev_rx;                                  // DATA0 + 8 bytes + CRC16
               if (rxn != 11 || rxb[0] !== 8'hC3 || { rxb[1], rxb[2] } !== 16'h8006 || crc16(1, 8) !== { rxb[10], rxb[9] }) begin
                   $display("FAIL: SETUP data packet (%0d bytes, PID %02x)", rxn, rxb[0]); errors = errors + 1; end
               txb[0] = 8'hD2; dev_tx(1, 1'b0); end
    join
    expect_res(RES_ACK, "SETUP + DATA0 + ACK");
    fork host_go(2'd1, 7'd1, 4'd0, 1'b0, 4'd0, 64'h0);
         begin expect_tok(8'h69, 8'h01, 8'hE8, "IN 1/0"); txb[0] = 8'h5A; dev_tx(1, 1'b0); end
    join
    expect_res(RES_NAK, "IN 1/0 NAK");
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin expect_tok(8'h69, 8'h81, 8'h58, "IN 1/1"); txb[0] = 8'h1E; dev_tx(1, 1'b0); end
    join
    expect_res(RES_STALL, "IN 1/1 STALL");

    // OUT with stuffing-heavy data (FF FF ...), DATA1
    fork host_go(2'd2, 7'd1, 4'd0, 1'b1, 4'd8, 64'hFFFF_FFFF_FFFF_FFFF);
         begin dev_rx; dev_rx;
               if (rxn != 11 || rxb[0] !== 8'h4B || rxb[1] !== 8'hFF || rxb[8] !== 8'hFF || crc16(1, 8) !== { rxb[10], rxb[9] }) begin
                   $display("FAIL: OUT DATA1 FF x8 (%0d bytes, PID %02x)", rxn, rxb[0]); errors = errors + 1; end
               txb[0] = 8'hD2; dev_tx(1, 1'b0); end
    join
    expect_res(RES_ACK, "OUT DATA1 FFx8 (stuffing)");

    // IN data: DATA1 8 bytes, DATA0 zero length, at nominal and +-1.5 % device clock
    for (d = 0; d < 3; d = d + 1) begin
        bitp = d == 0 ? 666.667 : d == 1 ? 666.667 * 0.985 : 666.667 * 1.015;
        pat = d == 2 ? 64'h00FF_FF00_7F3F_FE01 : 64'hFFFF_FFFF_FFFF_FFFF;
        fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
             begin dev_rx; dev_data(8'h4B, pat, 8, 1'b0, 0);
                   dev_rx; if (rxn != 1 || rxb[0] !== 8'hD2) begin $display("FAIL: no ACK after DATA"); errors = errors + 1; end end
        join
        expect_res(RES_DATA, d == 0 ? "IN DATA1 x8" : d == 1 ? "IN DATA1 x8, device -1.5%" : "IN DATA1 x8, device +1.5%");
        if (rlen !== 4'd8 || rtog !== 1'b1 || rbuf !== pat) begin
            $display("FAIL: data %016x len %0d tog %0d", rbuf, rlen, rtog); errors = errors + 1; end
    end
    bitp = 666.667;
    fork host_go(2'd1, 7'd1, 4'd0, 1'b0, 4'd0, 64'h0);
         begin dev_rx; dev_data(8'hC3, 64'h0, 0, 1'b0, 0); dev_rx; end
    join
    expect_res(RES_DATA, "IN DATA0 zero length");
    if (rlen !== 4'd0 || rtog !== 1'b0) begin $display("FAIL: zero length: len %0d tog %0d", rlen, rtog); errors = errors + 1; end

    // no answer
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0); dev_rx; join
    expect_res(RES_TOUT, "IN, no answer");

    // receive errors: not ACKed
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin dev_rx; dev_data(8'h4B, 64'h0123_4567_89AB_CDEF, 8, 1'b1, 0); expect_no_packet("bad CRC16"); end
    join
    expect_res(RES_ERR, "bad CRC16");
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin dev_rx; dev_data(8'h4C, 64'h0123_4567_89AB_CDEF, 8, 1'b0, 0); expect_no_packet("bad PID check"); end
    join
    expect_res(RES_ERR, "bad PID check");
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin dev_rx; txb[0] = 8'h4B; txb[1] = 8'hFF; txb[2] = 8'hFF; txb[3] = 8'h00; dev_tx(4, 1'b1); expect_no_packet("stuff error"); end
    join
    expect_res(RES_ERR, "stuff error");
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin dev_rx; dev_data(8'h4B, 64'h0123_4567_89AB_CDEF, 8, 1'b0, 3); expect_no_packet("babble"); end
    join
    expect_res(RES_ERR, "babble (11 data bytes)");

    // and a good one afterwards
    fork host_go(2'd1, 7'd1, 4'd1, 1'b0, 4'd0, 64'h0);
         begin dev_rx; dev_data(8'hC3, 64'h0000_0000_0005_0102, 3, 1'b0, 0); dev_rx; end
    join
    expect_res(RES_DATA, "IN DATA0 3 bytes after errors");
    if (rlen !== 4'd3 || rbuf[23:0] !== 24'h050102) begin $display("FAIL: 3 bytes %06x len %0d", rbuf[23:0], rlen); errors = errors + 1; end

    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d errors)", errors);
    $finish;
end
initial begin #20_000_000; $display("RESULT: FAIL (timeout)"); $finish; end

endmodule
