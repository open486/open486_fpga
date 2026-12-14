// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's keyboard controller (8042): ports 60h / 64h, and port 92h (fast A20 / reset). The keyboard and the mouse
// (ps2_device.v, fed from USB) are on byte links - no PS/2 line protocol on chip.
//
//   64h read   status { parity err 0, timeout 0, AUX data, not inhibited 1, last write was a command, system flag,
//                       input buffer full, output buffer full }
//   60h read   the output buffer (it keeps its byte: a second read returns it again, as on a PC)
//   64h write  a command: 20h read / 60h write the command byte; A7h / A8h mouse port off / on, A9h test it (00);
//              AAh self test (55h); ABh keyboard port test (00); ADh / AEh keyboard port off / on; C0h input port;
//              D0h / D1h read / write the output port; D2h / D3h write the keyboard / mouse output buffer; D4h the
//              next 60h byte goes to the mouse; DDh / DFh A20 off / on; F0h-FFh pulse output port bits (bit 0: reset);
//              CAh / CBh controller mode (read 01h)
//   60h write  the argument of a command, or a byte for the keyboard (enabling its port)
//   92h        bit 0: reset (pulse), bit 1: A20 (kept for reads; the CPU's A20 is always on)
// Command byte: bit 0 / 1 keyboard / mouse IRQ on, 2 system flag, 4 / 5 keyboard / mouse port off, 6 translate
// (set 2 -> set 1). IRQ 1 / 12 are up while the output buffer holds a keyboard / mouse byte (cleared by a 60h read).
// Device bytes reach the output buffer no sooner than PACE clocks after the previous one was read (~0.9 ms: the
// pace of a PS/2 line, which handlers that read 60h twice rely on); controller replies come at once.
// Register reads: rd is the first cycle of a read; rdata is valid from the next cycle on.
module kbc8042 #(
    parameter PACE = 45000
)(
    input               clk,
    input               rst_n,
    input       [7:0]   a,                      // port address low byte: 60h, 64h, 92h (other ports read FFh)
    input               wr,
    input               rd,
    input       [7:0]   wdata,
    output reg  [7:0]   rdata,
    output              irq1,
    output              irq12,
    output reg          reset_req,              // one cycle: reset the system
    // keyboard: host -> device byte, device -> host bytes
    output reg          kb_h_valid,
    output reg  [7:0]   kb_h_data,
    input               kb_d_valid,
    input       [7:0]   kb_d_data,
    output              kb_d_pop,
    // mouse
    output reg          ms_h_valid,
    output reg  [7:0]   ms_h_data,
    input               ms_d_valid,
    input       [7:0]   ms_d_data,
    output              ms_d_pop
);

// set 2 -> set 1 (00h-7Fh; 83h F7, 84h SysRq; others unchanged) - the table follows ao486's 8042 (ps2.v; BSD licence,
// Copyright (c) 2014 Aleksander Osman: LICENSES/ao486-BSD.txt)
function [7:0] xlat(input [7:0] c);
    reg [7:0] x2;
    begin
    case (c[6:0])
    7'h00: x2 = 8'hFF; 7'h01: x2 = 8'h43; 7'h02: x2 = 8'h41; 7'h03: x2 = 8'h3F; 7'h04: x2 = 8'h3D; 7'h05: x2 = 8'h3B; 7'h06: x2 = 8'h3C; 7'h07: x2 = 8'h58;
    7'h08: x2 = 8'h64; 7'h09: x2 = 8'h44; 7'h0A: x2 = 8'h42; 7'h0B: x2 = 8'h40; 7'h0C: x2 = 8'h3E; 7'h0D: x2 = 8'h0F; 7'h0E: x2 = 8'h29; 7'h0F: x2 = 8'h59;
    7'h10: x2 = 8'h65; 7'h11: x2 = 8'h38; 7'h12: x2 = 8'h2A; 7'h13: x2 = 8'h70; 7'h14: x2 = 8'h1D; 7'h15: x2 = 8'h10; 7'h16: x2 = 8'h02; 7'h17: x2 = 8'h5A;
    7'h18: x2 = 8'h66; 7'h19: x2 = 8'h71; 7'h1A: x2 = 8'h2C; 7'h1B: x2 = 8'h1F; 7'h1C: x2 = 8'h1E; 7'h1D: x2 = 8'h11; 7'h1E: x2 = 8'h03; 7'h1F: x2 = 8'h5B;
    7'h20: x2 = 8'h67; 7'h21: x2 = 8'h2E; 7'h22: x2 = 8'h2D; 7'h23: x2 = 8'h20; 7'h24: x2 = 8'h12; 7'h25: x2 = 8'h05; 7'h26: x2 = 8'h04; 7'h27: x2 = 8'h5C;
    7'h28: x2 = 8'h68; 7'h29: x2 = 8'h39; 7'h2A: x2 = 8'h2F; 7'h2B: x2 = 8'h21; 7'h2C: x2 = 8'h14; 7'h2D: x2 = 8'h13; 7'h2E: x2 = 8'h06; 7'h2F: x2 = 8'h5D;
    7'h30: x2 = 8'h69; 7'h31: x2 = 8'h31; 7'h32: x2 = 8'h30; 7'h33: x2 = 8'h23; 7'h34: x2 = 8'h22; 7'h35: x2 = 8'h15; 7'h36: x2 = 8'h07; 7'h37: x2 = 8'h5E;
    7'h38: x2 = 8'h6A; 7'h39: x2 = 8'h72; 7'h3A: x2 = 8'h32; 7'h3B: x2 = 8'h24; 7'h3C: x2 = 8'h16; 7'h3D: x2 = 8'h08; 7'h3E: x2 = 8'h09; 7'h3F: x2 = 8'h5F;
    7'h40: x2 = 8'h6B; 7'h41: x2 = 8'h33; 7'h42: x2 = 8'h25; 7'h43: x2 = 8'h17; 7'h44: x2 = 8'h18; 7'h45: x2 = 8'h0B; 7'h46: x2 = 8'h0A; 7'h47: x2 = 8'h60;
    7'h48: x2 = 8'h6C; 7'h49: x2 = 8'h34; 7'h4A: x2 = 8'h35; 7'h4B: x2 = 8'h26; 7'h4C: x2 = 8'h27; 7'h4D: x2 = 8'h19; 7'h4E: x2 = 8'h0C; 7'h4F: x2 = 8'h61;
    7'h50: x2 = 8'h6D; 7'h51: x2 = 8'h73; 7'h52: x2 = 8'h28; 7'h53: x2 = 8'h74; 7'h54: x2 = 8'h1A; 7'h55: x2 = 8'h0D; 7'h56: x2 = 8'h62; 7'h57: x2 = 8'h6E;
    7'h58: x2 = 8'h3A; 7'h59: x2 = 8'h36; 7'h5A: x2 = 8'h1C; 7'h5B: x2 = 8'h1B; 7'h5C: x2 = 8'h75; 7'h5D: x2 = 8'h2B; 7'h5E: x2 = 8'h63; 7'h5F: x2 = 8'h76;
    7'h60: x2 = 8'h55; 7'h61: x2 = 8'h56; 7'h62: x2 = 8'h77; 7'h63: x2 = 8'h78; 7'h64: x2 = 8'h79; 7'h65: x2 = 8'h7A; 7'h66: x2 = 8'h0E; 7'h67: x2 = 8'h7B;
    7'h68: x2 = 8'h7C; 7'h69: x2 = 8'h4F; 7'h6A: x2 = 8'h7D; 7'h6B: x2 = 8'h4B; 7'h6C: x2 = 8'h47; 7'h6D: x2 = 8'h7E; 7'h6E: x2 = 8'h7F; 7'h6F: x2 = 8'h6F;
    7'h70: x2 = 8'h52; 7'h71: x2 = 8'h53; 7'h72: x2 = 8'h50; 7'h73: x2 = 8'h4C; 7'h74: x2 = 8'h4D; 7'h75: x2 = 8'h48; 7'h76: x2 = 8'h01; 7'h77: x2 = 8'h45;
    7'h78: x2 = 8'h57; 7'h79: x2 = 8'h4E; 7'h7A: x2 = 8'h51; 7'h7B: x2 = 8'h4A; 7'h7C: x2 = 8'h37; 7'h7D: x2 = 8'h49; 7'h7E: x2 = 8'h46; 7'h7F: x2 = 8'h54;
    endcase
    xlat = !c[7] ? x2 : (c == 8'h83) ? 8'h41 : (c == 8'h84) ? 8'h54 : c;
    end
endfunction

reg  [7:0] cmdb;                                // command byte
reg  [7:0] obuf;                                // output buffer
reg        obf, aux;                            // output buffer full / it holds a mouse byte
reg        ibf_cmd;                             // last write was to 64h
reg        a20;
reg  [7:0] pend;                                // a command waiting for its 60h argument (0: none)
reg        f0;                                  // translation: a set 2 F0h (break) prefix was seen
reg [16:0] pace;                                // clocks until a device byte may enter the output buffer
reg  [7:0] reply;                               // a controller reply waiting for the output buffer
reg        reply_v, reply_aux;

wire kb_on = !cmdb[4], ms_on = !cmdb[5], xl = cmdb[6];
assign irq1  = obf && !aux && cmdb[0];
assign irq12 = obf && aux && cmdb[1];

wire wr60 = wr && a == 8'h60, wr64 = wr && a == 8'h64, wr92 = wr && a == 8'h92;
wire rd60 = rd && a == 8'h60;

// the next device byte for the output buffer: the keyboard first, then the mouse
wire       kb_take = !obf && !reply_v && pace == 0 && kb_on && kb_d_valid;
wire       ms_take = !obf && !reply_v && pace == 0 && ms_on && ms_d_valid && !kb_take;
assign kb_d_pop = kb_take;
assign ms_d_pop = ms_take;
wire [7:0] kx = xlat(kb_d_data);

always @(posedge clk) begin
    if (!rst_n) begin
        cmdb <= 8'h43;                          // translate, IRQ 1 / 12 on, both ports on, system flag clear (cold)
        obuf <= 8'h00; obf <= 1'b0; aux <= 1'b0; ibf_cmd <= 1'b0; a20 <= 1'b1; pend <= 8'h00; f0 <= 1'b0;
        pace <= 17'd0; reply_v <= 1'b0; reply_aux <= 1'b0; reply <= 8'h00; reset_req <= 1'b0;
        kb_h_valid <= 1'b0; ms_h_valid <= 1'b0; rdata <= 8'hFF;
    end else begin
        reset_req <= 1'b0; kb_h_valid <= 1'b0; ms_h_valid <= 1'b0;
        if (pace != 0) pace <= pace - 17'd1;

        // ---- output buffer
        if (rd60) begin obf <= 1'b0; pace <= PACE; end
        if (!obf && reply_v) begin
            obuf <= reply; obf <= 1'b1; aux <= reply_aux; reply_v <= 1'b0;
        end else if (kb_take) begin
            // translation: F0h is not passed on, it sets bit 7 of the next code
            if (xl && kb_d_data == 8'hF0) f0 <= 1'b1;
            else begin obuf <= xl ? (kx | { f0, 7'd0 }) : kb_d_data; obf <= 1'b1; aux <= 1'b0; f0 <= 1'b0; end
        end else if (ms_take) begin
            obuf <= ms_d_data; obf <= 1'b1; aux <= 1'b1;
        end

        // ---- reads
        if (rd) rdata <= (a == 8'h60) ? obuf :
                         (a == 8'h64) ? { 2'b00, obf && aux, 1'b1, ibf_cmd, cmdb[2], 1'b0, obf } :
                         (a == 8'h92) ? { 6'd0, a20, 1'b0 } : 8'hFF;

        // ---- commands (64h)
        if (wr64) begin
            ibf_cmd <= 1'b1; pend <= 8'h00;
            case (wdata)
            8'h20: begin reply <= cmdb; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'h60, 8'hCB, 8'hD1, 8'hD2, 8'hD3, 8'hD4: pend <= wdata;
            8'hA7: cmdb[5] <= 1'b1;
            8'hA8: cmdb[5] <= 1'b0;
            8'hA9, 8'hAB: begin reply <= 8'h00; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'hAA: begin reply <= 8'h55; reply_v <= 1'b1; reply_aux <= 1'b0; cmdb[2] <= 1'b1; obf <= 1'b0; end
            8'hAD: cmdb[4] <= 1'b1;
            8'hAE: cmdb[4] <= 1'b0;
            8'hC0: begin reply <= 8'h80; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'hCA: begin reply <= 8'h01; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'hD0: begin reply <= { 2'b00, irq12, irq1, 2'b00, a20, 1'b1 }; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'hDD: a20 <= 1'b0;
            8'hDF: a20 <= 1'b1;
            default: if (wdata[7:4] == 4'hF && !wdata[0]) reset_req <= 1'b1;     // pulse the reset line
            endcase
        end
        // ---- data (60h): a command's argument, else a byte for the keyboard
        if (wr60) begin
            ibf_cmd <= 1'b0; pend <= 8'h00;
            case (pend)
            8'h60: cmdb <= wdata & 8'h77;
            8'hD1: begin a20 <= wdata[1]; if (!wdata[0]) reset_req <= 1'b1; end
            8'hD2: begin reply <= wdata; reply_v <= 1'b1; reply_aux <= 1'b0; end
            8'hD3: begin reply <= wdata; reply_v <= 1'b1; reply_aux <= 1'b1; end
            8'hD4: begin ms_h_valid <= 1'b1; ms_h_data <= wdata; cmdb[5] <= 1'b0; end
            8'hCB: ;
            default: begin kb_h_valid <= 1'b1; kb_h_data <= wdata; cmdb[4] <= 1'b0; f0 <= 1'b0; end
            endcase
        end
        // ---- 92h
        if (wr92) begin a20 <= wdata[1]; if (wdata[0]) reset_req <= 1'b1; end
    end
end

endmodule
