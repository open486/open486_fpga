// Behavioural SDHC card for simulation, 4-bit SD bus mode.
//
// Covers what our SD host (sd_host.v) uses: CMD0, CMD8 (R7), CMD55 + ACMD41 (R3, ready and
// CCS=1 after a few polls), CMD2 (R2), CMD3 (R6), CMD7 (R1b), CMD55 + ACMD6 (R1),
// CMD9 (R2: the CSD - version 2 for SDHC, version 1 for +sd_sdsc - with the card's size), CMD18 multi-block
// read, CMD25 multi-block write, CMD12 stop (R1b). Block addressing.
// Responses carry a real CRC7, data blocks a real CRC16 per DAT line, and written blocks
// are checked against theirs. The card samples on the rising edge of sd_clk and drives
// on the falling edge, like a real card.
//
// +sd_wedge=N: from the Nth read stream on that is closed before it sent a whole block, no more data until CMD0.
// Test options: +sd_nac=N (clocks before each read block, default 4), +sd_sdsc (a standard-capacity card:
// CCS = 0, byte addresses, CMD16), +sd_badrd=N (the Nth block sent has a bad CRC, once), +sd_badwr=N (the Nth
// block written is answered with a CRC error status, once), +sd_quiet (no command / block log).
// Size (the CSD's capacity): +sd_blocks=N (512-byte blocks; default: the +sd_file image's size, else MEM_BYTES / 512);
// +sd_rbl=N (version 1 CSD: READ_BL_LEN, 9-11, default 9); +sd_nocsd (CMD9 is not answered); +sd_badcsd (the CSD's
// CRC is wrong).
//
// Contents: +sd_image=<file.hex> (one byte per line, $readmemh) or +sd_bin=<file.img> (raw
// disk image) is loaded at sector 0; everything else reads as zero. Writes go to the
// model's memory only.
module sd_card_model #(
    parameter MEM_BYTES = 8*1024*1024,
    parameter VERBOSE   = 1
)(
    input           sd_clk,
    inout           sd_cmd,
    inout   [3:0]   sd_dat
);

reg [7:0] mem [0:MEM_BYTES-1];
integer   i, fd, nread;
reg [8*512-1:0] image;                         // file name, up to 512 characters
initial begin
    for (i = 0; i < MEM_BYTES; i = i + 1) mem[i] = 8'h00;
    if ($value$plusargs("sd_image=%s", image)) begin
        $readmemh(image, mem);
        $display("[sd] loaded image %0s", image);
    end
    if ($value$plusargs("sd_bin=%s", image)) begin
        fd = $fopen(image, "rb");
        if (fd == 0) $display("[sd] ERROR: cannot open %0s", image);
        else begin
            nread = $fread(mem, fd);
            $fclose(fd);
            $display("[sd] loaded %0d bytes from %0s", nread, image);
        end
    end
end

// ---------------------------------------------------------------- line drivers
reg       cmd_oe = 1'b0, cmd_o = 1'b1;
reg       dat_oe = 1'b0;
reg [3:0] dat_o  = 4'hF;
assign sd_cmd = cmd_oe ? cmd_o : 1'bz;
assign sd_dat = dat_oe ? dat_o : 4'bzzzz;

// ---------------------------------------------------------------- CRCs
function [6:0] crc7(input [39:0] d);
    integer k; reg [6:0] c; reg fb;
    begin
        c = 7'd0;
        for (k = 39; k >= 0; k = k - 1) begin
            fb = d[k] ^ c[6];
            c  = { c[5:0], 1'b0 };
            if (fb) c = c ^ 7'h09;
        end
        crc7 = c;
    end
endfunction

function [6:0] crc7_cid(input [119:0] d);     // R2: CRC7 over CID[127:8]
    integer k; reg [6:0] c; reg fb;
    begin
        c = 7'd0;
        for (k = 119; k >= 0; k = k - 1) begin
            fb = d[k] ^ c[6];
            c  = { c[5:0], 1'b0 };
            if (fb) c = c ^ 7'h09;
        end
        crc7_cid = c;
    end
endfunction

function [15:0] crc16_line(input [63:0] addr, input integer line);   // (byte addresses unsigned: images past 2 GB)
    integer n; reg [15:0] c; reg fb, bitv;
    begin
        c = 16'd0;
        for (n = 0; n < 1024; n = n + 1) begin
            // nibble n: byte n/2, high nibble first; DAT[line] carries nibble bit `line`
            bitv = (n % 2 == 0) ? mem_rd(addr + n/2) >> (4 + line) : mem_rd(addr + n/2) >> line;
            fb = bitv ^ c[15];
            c  = { c[14:0], 1'b0 };
            if (fb) c = c ^ 16'h1021;
        end
        crc16_line = c;
    end
endfunction

// +sd_file=<image>: blocks read from the image file when accessed (read-only, any size;
// one block cached), writes kept in an overlay of up to OVL blocks - the file is never written
localparam OVL = 32768;                     // (16 MB: a Windows boot writes its swap file, registry, logs)
integer    sdf = 0, cblk = -1, novl = 0, oi;
reg [7:0]  cbuf [0:511];
integer    ovl_blk [0:OVL-1];
reg [7:0]  ovl_dat [0:OVL*512-1];
initial if ($value$plusargs("sd_file=%s", image)) begin
    sdf = $fopen(image, "rb");
    if (sdf == 0) $display("[sd] ERROR: cannot open %0s", image);
    else $display("[sd] reading blocks from %0s (writes kept in memory)", image);
end
function integer fill_block(input integer blk);
    integer q, r, hit;
    begin
        hit = -1;
        for (q = 0; q < novl; q = q + 1) if (ovl_blk[q] == blk) hit = q;
        if (hit >= 0) for (q = 0; q < 512; q = q + 1) cbuf[q] = ovl_dat[hit*512 + q];
        else begin
            for (q = 0; q < 512; q = q + 1) cbuf[q] = 8'h00;
            if (blk >= 0) begin                             // ($fseek's offset has 32 bits: in steps of 1 GB)
                r = $fseek(sdf, (blk % 2097152) * 512, 0);
                for (q = blk / 2097152; q > 0; q = q - 1) r = $fseek(sdf, 1073741824, 1);
                r = $fread(cbuf, sdf);
            end
        end
        cblk = blk; fill_block = 0;
    end
endfunction
function [7:0] mem_rd(input [63:0] a);
    begin
        if (sdf != 0) begin
            if (a[40:9] != cblk) begin : fb integer d; d = fill_block(a[40:9]); end
            mem_rd = cbuf[a % 512];
        end
        else mem_rd = (a < MEM_BYTES) ? mem[a] : 8'h00;
    end
endfunction

// ---------------------------------------------------------------- test options
integer wedge = 0, nempty = 0, nsent = 0;
reg     wedged = 1'b0;
integer nac = 4, badrd = 0, badwr = 0, nrd = 0, nwr = 0;
reg     sdsc = 1'b0, quiet = 1'b0, nocsd = 1'b0, badcsd = 1'b0;
integer blocks = MEM_BYTES / 512, rbl = 9, sz_mult, sz_c;
reg [127:0] csd;
initial begin
    #1;                                         // (after the +sd_file open above)
    if (sdf != 0) begin : fsz integer r; r = $fseek(sdf, 0, 2); blocks = $ftell(sdf) / 512; end
    if ($value$plusargs("sd_blocks=%d", blocks)) ;
    if ($value$plusargs("sd_rbl=%d", rbl)) ;
    if ($test$plusargs("sd_nocsd")) nocsd = 1'b1;
    if ($test$plusargs("sd_badcsd")) badcsd = 1'b1;
    if ($value$plusargs("sd_nac=%d", nac)) ;
    if ($value$plusargs("sd_wedge=%d", wedge)) ;
    if ($value$plusargs("sd_badrd=%d", badrd)) ;
    if ($value$plusargs("sd_badwr=%d", badwr)) ;
    if ($test$plusargs("sd_sdsc")) sdsc = 1'b1;
    if ($test$plusargs("sd_quiet")) quiet = 1'b1;
    // the CSD; the neighbouring fields hold non-zero values (a host that takes the wrong bits gets a wrong size)
    if (!sdsc) begin                            // version 2: (C_SIZE + 1) * 512 KB
        csd = { 2'b01, 6'd0, 8'h0E, 8'h00, 8'h32, 12'h5B5, 4'd9, 4'b0000, 6'b000000, 22'd0, 1'b0, 1'b1, 7'h7F,
                7'h00, 1'b0, 2'b00, 3'b010, 4'd9, 1'b0, 5'd0, 1'b0, 1'b0, 1'b0, 1'b0, 2'b00, 2'b00, 7'd0, 1'b1 };
        csd[69:48] = (blocks + 1023) / 1024 - 1;
        blocks = (csd[69:48] + 1) * 1024;       // (the size the CSD can say)
    end else begin                              // version 1: (C_SIZE + 1) << (C_SIZE_MULT + 2 + READ_BL_LEN - 9) blocks
        sz_mult = 0;
        while (sz_mult < 7 && (blocks >> (sz_mult + 2 + rbl - 9)) > 4096) sz_mult = sz_mult + 1;
        sz_c = (blocks >> (sz_mult + 2 + rbl - 9)) - 1;
        csd = { 2'b00, 6'd0, 8'h26, 8'h00, 8'h32, 12'h5F5, 4'd0, 1'b1, 1'b0, 1'b0, 1'b0, 2'b00, 12'd0, 3'b101, 3'b110,
                3'b101, 3'b111, 3'd0, 1'b1, 7'h7F, 7'h00, 1'b0, 2'b00, 3'b010, 4'd9, 1'b0, 5'd0, 1'b0, 1'b0, 1'b0, 1'b0,
                2'b00, 2'b00, 7'd0, 1'b1 };
        csd[83:80] = rbl; csd[73:62] = sz_c; csd[49:47] = sz_mult;
        blocks = (sz_c + 1) << (sz_mult + 2 + rbl - 9);
    end
    csd[7:1] = crc7_cid(csd[127:8]) ^ { 6'd0, badcsd };
    $display("[sd] card: %0d blocks, CSD version %0d%0s", blocks, sdsc ? 1 : 2, nocsd ? " (CMD9 not answered)" : "");
end

// ---------------------------------------------------------------- shared state
localparam [3:0] ST_IDLE = 0, ST_READY = 1, ST_IDENT = 2, ST_STBY = 3, ST_TRAN = 4;
reg [3:0]  card_state = ST_IDLE;
localparam [119:0] CID = 120'h03_5344_534D_3038_4700_1234_5678_014A;
reg        app_cmd    = 1'b0;
reg [15:0] rca        = 16'h1234;
integer    acmd41_polls = 0;

reg        rd_run   = 1'b0;     // multi-block read in progress
integer    rd_block = 0;
reg        wr_run   = 1'b0;     // multi-block write in progress
integer    wr_block = 0;
integer    busy_clocks = 0;     // DAT0 held low (R1b busy, write programming)

// ---------------------------------------------------------------- command line
reg [47:0] cmdbits;
reg [5:0]  idx;
reg [31:0] arg;
reg [135:0] resp;
integer    resp_len;
integer    b;

task send_r1(input [5:0] index, input [31:0] status);
    reg [39:0] h;
    begin
        h = { 1'b0, 1'b0, index, status };
        resp = { 88'd0, h, crc7(h), 1'b1 };
        resp_len = 48;
    end
endtask

initial begin
    forever begin
        // start bit
        @(posedge sd_clk);
        if (!cmd_oe && sd_cmd === 1'b0) begin
            cmdbits = 48'd0;
            cmdbits[47] = 1'b0;
            for (b = 46; b >= 0; b = b - 1) begin
                @(posedge sd_clk);
                cmdbits[b] = sd_cmd;
            end
            idx = cmdbits[45:40];
            arg = cmdbits[39:8];
            resp_len = 0;
            if (cmdbits[7:1] !== crc7(cmdbits[47:8]))
                $display("[sd] CMD%0d: bad CRC7", idx);
            else begin
                if (VERBOSE && !quiet) $display("[sd] %0sCMD%0d arg %08h", app_cmd ? "A" : "", idx, arg);
                if (app_cmd && idx == 6'd41) begin
                    acmd41_polls = acmd41_polls + 1;
                    resp = { 88'd0, 2'b00, 6'b111111,
                             (acmd41_polls > 2) ? 1'b1 : 1'b0, ~sdsc, 6'd0, 24'hFF8000,
                             7'b1111111, 1'b1 };
                    resp_len = 48;
                    if (acmd41_polls > 2) card_state = ST_READY;
                end else if (app_cmd && idx == 6'd6) begin
                    send_r1(6'd6, 32'h00000920);
                end else case (idx)
                    6'd0:  begin card_state = ST_IDLE; acmd41_polls = 0; wedged = 1'b0; rd_run = 0; wr_run = 0; end
                    6'd8:  begin
                               resp = 0;
                               resp[47:0] = { 1'b0, 1'b0, 6'd8, 20'd0, arg[11:0], crc7({ 2'b00, 6'd8, 20'd0, arg[11:0] }), 1'b1 };
                               resp_len = 48;
                           end
                    6'd55: send_r1(6'd55, 32'h00000120);
                    6'd2:  begin
                               resp = { 2'b00, 6'b111111, CID, crc7_cid(CID), 1'b1 };
                               resp_len = 136;
                               card_state = ST_IDENT;
                           end
                    6'd3:  begin
                               resp = 0;
                               resp[47:0] = { 1'b0, 1'b0, 6'd3, rca, 16'h0500, crc7({ 2'b00, 6'd3, rca, 16'h0500 }), 1'b1 };
                               resp_len = 48;
                               card_state = ST_STBY;
                           end
                    6'd9:  if (nocsd) ;
                           else if (card_state != ST_STBY) $display("[sd] ERROR: CMD9 while not in standby (state %0d)", card_state);
                           else if (arg[31:16] != rca) $display("[sd] ERROR: CMD9 with RCA %04h", arg[31:16]);
                           else begin resp = { 2'b00, 6'b111111, csd[127:1], 1'b1 }; resp_len = 136; end
                    6'd7:  if (arg[31:16] != rca) $display("[sd] ERROR: CMD7 with RCA %04h", arg[31:16]);
                           else begin send_r1(6'd7, 32'h00000700); card_state = ST_TRAN; busy_clocks = 4; end
                    // data transfers only in the transfer state (after CMD3 + CMD7), like a real card
                    6'd18: if (card_state != ST_TRAN) $display("[sd] ERROR: CMD18 while not selected (state %0d)", card_state);
                           else begin send_r1(6'd18, 32'h00000900); rd_block = sdsc ? arg / 512 : arg; rd_run = 1'b1; nsent = 0; end
                    6'd25: if (card_state != ST_TRAN) $display("[sd] ERROR: CMD25 while not selected (state %0d)", card_state);
                           else begin send_r1(6'd25, 32'h00000900); wr_block = sdsc ? arg / 512 : arg; wr_run = 1'b1; end
                    6'd16: begin send_r1(6'd16, 32'h00000900); if (arg != 512) $display("[sd] ERROR: CMD16 %0d", arg); end
                    6'd12: begin send_r1(6'd12, 32'h00000B00);
                               if (rd_run && nsent == 0) begin
                                   nempty = nempty + 1;
                                   if (!quiet || wedge != 0) $display("[sd] read stream at %0d closed without a block (%0d)", rd_block, nempty);
                                   if (nempty == wedge) begin wedged = 1'b1; $display("[sd] wedged: no data until CMD0 (test)"); end
                               end
                               rd_run = 1'b0; wr_run = 1'b0; busy_clocks = 64; end
                    default: $display("[sd] unsupported CMD%0d", idx);
                endcase
                app_cmd = (idx == 6'd55);
            end
            // response after N_CR = 2 clocks, driven on falling edges
            if (resp_len > 0) begin
                @(negedge sd_clk); @(negedge sd_clk);
                for (b = resp_len - 1; b >= 0; b = b - 1) begin
                    @(negedge sd_clk);
                    cmd_oe = 1'b1;
                    cmd_o  = resp[b];
                end
                @(negedge sd_clk);
                cmd_oe = 1'b0;
                cmd_o  = 1'b1;
            end
        end
    end
end

// ---------------------------------------------------------------- data lines: reads
integer    n, gap;
reg [63:0] addr;
reg [15:0] c0, c1, c2, c3;

initial begin
    forever begin
        @(negedge sd_clk);
        if (busy_clocks > 0) begin
            dat_oe = 1'b1; dat_o = 4'hE;            // DAT0 low = busy
            busy_clocks = busy_clocks - 1;
            if (busy_clocks == 0) begin @(negedge sd_clk); dat_oe = 1'b0; dat_o = 4'hF; end
        end else if (rd_run && !wedged) begin
            for (gap = 0; gap < nac && rd_run; gap = gap + 1) @(negedge sd_clk); // N_AC
            if (rd_run) begin
                addr = { 32'd0, rd_block } * 64'd512;
                c0 = crc16_line(addr, 0); c1 = crc16_line(addr, 1);
                c2 = crc16_line(addr, 2); c3 = crc16_line(addr, 3);
                nrd = nrd + 1;
                if (nrd == badrd) begin c0 = ~c0; $display("[sd] read block %0d: bad CRC sent (test)", rd_block); end
                if (VERBOSE && !quiet) $display("[sd] read block %0d", rd_block);
                dat_oe = 1'b1; dat_o = 4'h0;                                    // start bit
                for (n = 0; n < 1024 && rd_run; n = n + 1) begin
                    @(negedge sd_clk);
                    dat_o = (n % 2 == 0) ? mem_rd(addr + n/2) >> 4 : mem_rd(addr + n/2);
                end
                for (n = 15; n >= 0 && rd_run; n = n - 1) begin
                    @(negedge sd_clk);
                    dat_o = { c3[n], c2[n], c1[n], c0[n] };
                end
                if (rd_run) begin @(negedge sd_clk); dat_o = 4'hF; end         // end bit
                @(negedge sd_clk);
                dat_oe = 1'b0;
                if (rd_run) nsent = nsent + 1;
                rd_block = rd_block + 1;
            end else dat_oe = 1'b0;
        end
    end
end

// ---------------------------------------------------------------- data lines: writes
reg [7:0]  wbuf [0:511];
reg [15:0] r0, r1, r2, r3, e0, e1, e2, e3;
reg [3:0]  nib;
integer    m, k;
reg        crc_ok;

function [15:0] crc16_buf(input integer line);
    integer q; reg [15:0] c; reg fb, bitv;
    begin
        c = 16'd0;
        for (q = 0; q < 1024; q = q + 1) begin
            bitv = (q % 2 == 0) ? wbuf[q/2] >> (4 + line) : wbuf[q/2] >> line;
            fb = bitv ^ c[15];
            c  = { c[14:0], 1'b0 };
            if (fb) c = c ^ 16'h1021;
        end
        crc16_buf = c;
    end
endfunction

initial begin
    forever begin
        @(posedge sd_clk);
        if (wr_run && !dat_oe && sd_dat[0] === 1'b0) begin                   // start bit
            for (m = 0; m < 1024; m = m + 1) begin
                @(posedge sd_clk);
                nib = sd_dat;
                if (m % 2 == 0) wbuf[m/2][7:4] = nib; else wbuf[m/2][3:0] = nib;
            end
            for (k = 15; k >= 0; k = k - 1) begin
                @(posedge sd_clk);
                r0[k] = sd_dat[0]; r1[k] = sd_dat[1]; r2[k] = sd_dat[2]; r3[k] = sd_dat[3];
            end
            @(posedge sd_clk);                                               // end bit
            e0 = crc16_buf(0); e1 = crc16_buf(1); e2 = crc16_buf(2); e3 = crc16_buf(3);
            crc_ok = (r0 == e0) && (r1 == e1) && (r2 == e2) && (r3 == e3);
            nwr = nwr + 1;
            if (nwr == badwr) begin crc_ok = 1'b0; $display("[sd] write block %0d: CRC error status sent (test)", wr_block); end
            if (VERBOSE && !quiet) $display("[sd] write block %0d%0s", wr_block, crc_ok ? "" : " (CRC ERROR)");
            if (crc_ok && sdf != 0) begin                                      // file mode: the overlay
                oi = -1;
                for (m = 0; m < novl; m = m + 1) if (ovl_blk[m] == wr_block) oi = m;
                if (oi < 0 && novl < OVL) begin oi = novl; ovl_blk[novl] = wr_block; novl = novl + 1; end
                if (oi < 0) $display("[sd] ERROR: write overlay full (%0d blocks): block %0d lost", OVL, wr_block);
                if (oi >= 0) for (m = 0; m < 512; m = m + 1) ovl_dat[oi*512 + m] = wbuf[m];
                if (cblk == wr_block) cblk = -1;
            end
            else if (crc_ok) for (m = 0; m < 512; m = m + 1)
                if (wr_block * 512 + m < MEM_BYTES) mem[wr_block * 512 + m] = wbuf[m];
            wr_block = wr_block + 1;
            // CRC status token on DAT0 (start 0, 010 = accepted / 101 = CRC error, end 1),
            // then busy while "programming"
            @(negedge sd_clk); @(negedge sd_clk);
            dat_oe = 1'b1; dat_o = 4'hE;
            @(negedge sd_clk); dat_o = crc_ok ? 4'hE : 4'hF;
            @(negedge sd_clk); dat_o = crc_ok ? 4'hF : 4'hE;
            @(negedge sd_clk); dat_o = crc_ok ? 4'hE : 4'hF;
            @(negedge sd_clk); dat_o = 4'hF;
            @(negedge sd_clk); dat_o = 4'hE;
            busy_clocks = 6;
        end
    end
end

endmodule
