// cpu_muldiv unit test against this x86 host: vectors.txt "op sz a ahi b lo hi cf_of de"
module tb;
reg clk = 0, rst_n = 0, start = 0; reg [1:0] op, sz; reg [31:0] a, ahi, b;
wire busy, done, de, cf_of; wire [31:0] lo, hi;
cpu_muldiv u(.clk(clk), .rst_n(rst_n), .start(start), .op(op), .sz(sz), .a(a), .ahi(ahi), .b(b),
             .busy(busy), .done(done), .de(de), .lo(lo), .hi(hi), .cf_of(cf_of));
always #5 clk = ~clk;
integer fd, n, iop, isz, ide, icf, bad, cnt, t;
reg [31:0] ia, iahi, ib, ilo, ihi;
initial begin
    fd = $fopen("vectors.txt", "r"); bad = 0; cnt = 0;
    #20 rst_n = 1;
    while (!$feof(fd)) begin
        n = $fscanf(fd, "%d %d %h %h %h %h %h %d %d", iop, isz, ia, iahi, ib, ilo, ihi, icf, ide);
        if (n == 9) begin
            @(negedge clk); op = iop; sz = isz; a = ia; ahi = iahi; b = ib; start = 1;
            @(negedge clk); start = 0;
            t = 0; while (!done && !de && t < 200) begin @(negedge clk); t = t + 1; end
            cnt = cnt + 1;
            if (de != ide[0] || (!de && (lo != ilo || hi != ihi || (iop < 2 && cf_of != icf[0])))) begin
                bad = bad + 1;
                if (bad <= 15) $display("MISMATCH op %0d sz %0d a %h ahi %h b %h: de %b lo %h hi %h cf %b, want de %0d lo %h hi %h cf %0d",
                                        iop, isz, ia, iahi, ib, de, lo, hi, cf_of, ide, ilo, ihi, icf);
            end
        end
    end
    $display("%0d cases, %0d mismatches", cnt, bad);
    $display("RESULT: %s", bad == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
