// SPI NOR flash model (S25FL128S, single-bit mode 0). Simulation only.
// Commands: READ 03, RDSR 05, WREN 06, WRDI 04, CLSR 30, PP 02, SE D8; anything else is an error.
// The image is loaded from a $readmemh file of little-endian 32-bit words (the boot ROM's rom.hex) and appears at
// byte BASE, read only; F80000h-FFFFFFh is a programmable array (bits 1 -> 0, erase to FFh); the rest reads FFh.
// Programs outside blocks F9h / FDh, erases outside them, programs / erases without WEL, and any command but RDSR
// (and CLSR / WRDI after a failure) while busy are errors: "[flash] ERROR" and n_err counts them.
// SECT_KB: the erase sector, 64 or 256 (the two S25FL128S types). Times are shorter than the real chip's
// (256 B program 250 us typ., 64 KB erase 130 ms typ. / 650 ms max., 256 KB 520 ms / 2.6 s): T_PP, T_SE in ns.
// Run-time: +nv_in=FILE / +nv_out=FILE  the programmable array ($readmemh, 524288 bytes) at the start / the end
//           +nv_fail_pp=N    the N-th program fails (P_ERR, and the chip stays busy until CLSR)
//           +nv_fail_se=N    the same for the N-th erase (E_ERR)
//           +nv_cut_pp=N     power-off in the N-th program: half of its bytes are written, the run ends
//           +nv_cut_se=N     power-off in the N-th erase: every other byte of the first 4 KB stays, the run ends
`timescale 1ns/1ps
module spi_flash_model #(
    parameter INIT  = "",
    parameter WORDS = 24576,
    parameter [23:0] BASE = 24'hC0_0000,
    parameter integer SECT_KB = 64,
    parameter integer T_PP = 20000,
    parameter integer T_SE = 400000
)(
    input       cs_n,
    input       sck,
    input       mosi,
    output reg  miso
);

reg [31:0] img [0:WORDS-1];
initial if (INIT != "") $readmemh(INIT, img);
reg [7:0] nv [0:524287];
reg [7:0] pbuf [0:255];
integer i, n_err = 0, n_pp = 0, n_se = 0, fail_pp = 0, fail_se = 0, cut_pp = 0, cut_se = 0, sect_kb = SECT_KB;
reg [8*512:1] fname;
reg have_out = 1'b0;
reg [8*512:1] oname;
initial begin
    for (i = 0; i < 524288; i = i + 1) nv[i] = 8'hFF;
    if ($value$plusargs("nv_in=%s", fname)) $readmemh(fname, nv);
    if ($value$plusargs("nv_out=%s", oname)) have_out = 1'b1;
    if (!$value$plusargs("nv_fail_pp=%d", fail_pp)) fail_pp = 0;
    if (!$value$plusargs("nv_fail_se=%d", fail_se)) fail_se = 0;
    if (!$value$plusargs("nv_cut_pp=%d", cut_pp)) cut_pp = 0;
    if (!$value$plusargs("nv_cut_se=%d", cut_se)) cut_se = 0;
    if ($value$plusargs("nv_sect_kb=%d", sect_kb)) ;
    miso = 1'b0;
end
`ifndef __ICARUS__                              // (Icarus -g2005 has no final blocks)
final begin
    if (have_out) $writememh(oname, nv);
    if (n_pp != 0 || n_se != 0 || n_err != 0)
        $display("[flash] %0d programs, %0d erases, %0d errors", n_pp, n_se, n_err);
end
`endif
task err(input [8*40:1] what);
    begin n_err = n_err + 1; $display("[flash] ERROR: %0s (opcode %02x, address %06x) at %0t", what, op, addr, $time); end
endtask

function [7:0] byte_at(input [23:0] a);
    reg [23:0] o;
    begin
        o = a - BASE;
        if (a[23:19] == 5'b11111)               byte_at = nv[a[18:0]];
        else if (a < BASE || o >= WORDS * 4)    byte_at = 8'hFF;
        else                                    byte_at = img[o[23:2]][o[1:0]*8 +: 8];
    end
endfunction

reg        wel = 1'b0, p_err = 1'b0, e_err = 1'b0;
realtime   t_done = 0;
integer    nb = 0;                              // bits received in this transaction
integer    np = 0;                              // program data bytes
reg [7:0]  op = 8'd0, in = 8'd0, out = 8'd0;
reg [23:0] addr = 24'd0;
reg        bad = 1'b0;                          // ignore this transaction
reg        psck = 1'b0, pcs = 1'b1;
reg        busy;

always @(sck or cs_n) begin
    busy = ($realtime < t_done) || p_err || e_err;
    if (cs_n && !pcs) finish_op;
    if (!cs_n && pcs) begin nb = 0; np = 0; bad = 1'b0; op = 8'd0; addr = 24'd0; miso = 1'b0; end
    if (!cs_n && !pcs && sck && !psck) begin    // rising: a bit in
        in = { in[6:0], mosi };
        nb = nb + 1;
        if (nb == 8) begin
            op = in;
            case (op)
            8'h05, 8'h30, 8'h04, 8'h06, 8'h03, 8'h02, 8'hD8: ;
            default: begin bad = 1'b1; err("opcode not on the whitelist"); end
            endcase
            if (busy && op != 8'h05 && op != 8'h30 && op != 8'h04) begin bad = 1'b1; err("command while busy"); end
        end
        if (nb > 8 && nb <= 32) addr = { addr[22:0], mosi };
        if (op == 8'h02 && nb > 32 && nb[2:0] == 3'd0) begin
            pbuf[(addr[7:0] + np) & 255] = in;
            np = np + 1;
        end
    end
    if (!cs_n && !pcs && !sck && psck) begin    // falling: a bit out
        if (op == 8'h05 && nb >= 8) begin
            if (nb[2:0] == 3'd0) out = { 1'b0, p_err, e_err, 3'b000, wel, busy };
            miso = out[7 - nb[2:0]];
        end
        if (op == 8'h03 && nb >= 32) begin
            if (nb[2:0] == 3'd0) begin out = bad ? 8'hFF : byte_at(addr); addr = addr + 24'd1; end
            miso = out[7 - nb[2:0]];
        end
    end
    psck = sck; pcs = cs_n;
end

task finish_op;
    integer k;
    reg [23:0] a;
    integer lo, n;
    begin
        if (nb != 0 && nb[2:0] != 3'd0 && op != 8'h03) $display("[flash] transaction cut after %0d bits (ignored)", nb);
        else if (nb != 0 && !bad) case (op)
        8'h06: wel = 1'b1;
        8'h04: wel = 1'b0;
        8'h30: begin p_err = 1'b0; e_err = 1'b0; end
        8'h02: if (np != 0) begin
            if (!wel) err("program without WEL");
            else if (addr[23:16] != 8'hF9 && addr[23:16] != 8'hFD) err("program outside the region");
            else begin
                n_pp = n_pp + 1;
                if (n_pp == fail_pp) begin p_err = 1'b1; $display("[flash] program %0d fails (injected)", n_pp); end
                else begin
                    for (k = 0; k < np; k = k + 1) begin
                        a = { addr[23:8], addr[7:0] + k[7:0] };
                        if (n_pp != cut_pp || k < np / 2) begin
                            if ((pbuf[a[7:0]] & ~nv[a[18:0]]) != 8'd0) err("program of 0 bits to 1");
                            nv[a[18:0]] = nv[a[18:0]] & pbuf[a[7:0]];
                        end
                    end
                    wel = 1'b0;
                    $display("[flash] program %0d: %0d bytes at %06x", n_pp, np, addr);
                end
                t_done = $realtime + T_PP;
                if (n_pp == cut_pp) begin $display("[flash] power-off in program %0d", n_pp); $finish; end
            end
        end
        8'hD8: begin
            if (nb != 32) err("erase of the wrong length");
            else if (!wel) err("erase without WEL");
            else if (addr[23:16] != 8'hF9 && addr[23:16] != 8'hFD) err("erase outside the region");
            else begin
                n_se = n_se + 1;
                if (n_se == fail_se) begin e_err = 1'b1; $display("[flash] erase %0d fails (injected)", n_se); end
                else begin
                    n  = sect_kb * 1024;
                    lo = (addr / n) * n - 24'hF80000;
                    for (k = 0; k < n; k = k + 1)
                        if (n_se != cut_se || k >= 4096 || k[0]) nv[lo + k] = 8'hFF;
                    if (n_se == cut_se) for (k = 0; k < 4096; k = k + 1) if (!k[0]) nv[addr[18:0] + k] = 8'h56;
                    wel = 1'b0;
                    $display("[flash] erase %0d: %0d KB at %06x", n_se, sect_kb, lo + 24'hF80000);
                end
                t_done = $realtime + T_SE;
                if (n_se == cut_se) begin $display("[flash] power-off in erase %0d", n_se); $finish; end
            end
        end
        default: ;
        endcase
    end
endtask

endmodule
