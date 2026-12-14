// cpu_alu unit test against this x86 host (sim/core_alu/gen.c): vectors.txt lines
// "op sz a b cnt flags_in result flags_out undefined" (hex; flags in EFLAGS layout)
module tb;
reg [4:0] op; reg [1:0] sz; reg [31:0] a, b; reg [4:0] cnt; reg [5:0] fin;
wire [31:0] res; wire [5:0] fout, fmask;
cpu_alu alu(.op(op), .sz(sz), .a(a), .b(b), .cnt(cnt), .flags_in(fin), .result(res), .flags_out(fout), .fmask(fmask));
function [5:0] pack(input [31:0] e); pack = { e[11], e[7], e[6], e[4], e[2], e[0] }; endfunction
integer fd, n, iop, isz, bad, cnt_all, nbad_op [0:31];
reg [31:0] ia, ib, ic, ifi, ir, ifo, iu, msk, got;
reg [5:0] gotf, want, um;
initial begin
    fd = $fopen("vectors.txt", "r"); bad = 0; cnt_all = 0;
    for (n = 0; n < 32; n = n + 1) nbad_op[n] = 0;
    while (!$feof(fd)) begin
        n = $fscanf(fd, "%d %d %h %h %h %h %h %h %h", iop, isz, ia, ib, ic, ifi, ir, ifo, iu);
        if (n == 9) begin
            op = iop; sz = isz; a = ia; b = ib; cnt = ic[4:0]; fin = pack(ifi);
            #1;
            msk = sz == 0 ? 32'hFF : sz == 1 ? 32'hFFFF : 32'hFFFFFFFF;
            got = res & msk;
            gotf = (fout & fmask) | (fin & ~fmask);
            want = pack(ifo); um = pack(iu);
            cnt_all = cnt_all + 1;
            if (got != ((iop == 7) ? (ia & msk) : (ir & msk)) || ((gotf ^ want) & ~um) != 0) begin
                bad = bad + 1; nbad_op[iop] = nbad_op[iop] + 1;
                if (nbad_op[iop] <= 2)
                    $display("MISMATCH op %0d sz %0d a %h b %h cnt %0d fin %b: result %h want %h, flags %b want %b (undef %b)",
                             iop, isz, ia, ib, ic, fin, got, ir & msk, gotf, want, um);
            end
        end
    end
    $display("%0d cases, %0d mismatches", cnt_all, bad);
    $display("RESULT: %s", bad == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
