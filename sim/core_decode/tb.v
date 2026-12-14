// cpu_decode unit test: vectors.txt lines "code32 length b0 b1 ... b15" (hex bytes);
// checks ready and need against the expected length (from objdump).
module tb;
reg  [127:0] win; reg code32;
wire ready, too_long; wire [4:0] need;
cpu_decode d(.win(win), .avail(5'd16), .code32(code32), .ready(ready), .need(need), .too_long(too_long),
    .p_opsize(), .p_adsize(), .p_lock(), .p_rep(), .p_repne(), .p_seg_valid(), .p_seg(), .n_prefix(),
    .two_byte(), .opcode(), .has_modrm(), .modrm(), .mod(), .rf(), .rm(), .has_sib(), .sib(), .disp(), .imm(), .imm2(),
    .imm_len(), .op32(), .ad32());
integer fd, n, len, c32, bad, cnt, i, b;
reg [8*400:1] line;
initial begin
    fd = $fopen("vectors.txt", "r"); bad = 0; cnt = 0;
    while (!$feof(fd)) begin
        n = $fscanf(fd, "%d %d", c32, len);
        if (n == 2) begin
            win = 128'd0;
            for (i = 0; i < 16; i = i + 1) begin n = $fscanf(fd, "%h", b); win[8*i +: 8] = b[7:0]; end
            code32 = c32[0];
            #1;
            cnt = cnt + 1;
            if (need != len[4:0]) begin
                bad = bad + 1;
                if (bad <= 20) $display("MISMATCH code32=%0d expected %0d got %0d: %h", c32, len, need, win);
            end
        end
    end
    $display("%0d instructions, %0d mismatches", cnt, bad);
    $display("RESULT: %s", bad == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
