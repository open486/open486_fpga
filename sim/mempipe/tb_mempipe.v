// tb_mempipe: the memory pipe (hw/rtl/cpu/cpu_mpipe.v, docs/MEMPIPE.md) inside cpu_memory, against a reference
// memory. A driver plays core 2: random loads and stores (sizes 1-8 / 1-4, any alignment, line and page crossings)
// over a small region (many same-set hits, misses, and evictions), stores waiting when not fast, random flushes
// (the outstanding loads are dropped). Paging on (+pg): identity-mapped page tables built in memory, some pages
// read-only or not present (page faults, D bit set by the walk). Every load's data is checked, in order.
//
// iverilog -g2005 -o tb.vvp sim/mempipe/tb_mempipe.v hw/rtl/cpu/cpu_memory.v hw/rtl/cpu/cpu_tlb.v \
//     hw/rtl/cpu/cpu_dcache.v hw/rtl/cpu/cpu_icache.v hw/rtl/cpu/cpu_mpipe.v && vvp -n tb.vvp [+seed=N] [+pg] [+n=N]
`timescale 1ns/1ps
module tb_mempipe;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

// ---------------------------------------------------------------- memory model (Avalon slave, random latency)
localparam MEMW = 20;                                   // 1 MB
reg  [7:0]  mem [0:(1<<MEMW)-1];                        // what the bus sees
reg  [7:0]  ref [0:(1<<MEMW)-1];                        // program-order reference
wire [31:0] avm_address, avm_writedata; wire [3:0] avm_byteenable; wire [2:0] avm_burstcount; wire avm_write, avm_read;
reg         avm_waitrequest = 0, avm_readdatavalid = 0; reg [31:0] avm_readdata = 0;
reg  [31:0] rd_a; reg [2:0] rd_n; reg [3:0] rd_wait; reg rd_busy = 0; reg [2:0] wr_k = 0;
integer i;
always @(posedge clk) begin
    avm_readdatavalid <= 1'b0;
    avm_waitrequest <= stall ? ($random & 1) == 0 : ($random & 7) == 0;    // (+stall: a busy bus, the write queue fills)
    if(avm_write && ~avm_waitrequest) begin
        for(i = 0; i < 4; i = i + 1) if(avm_byteenable[i]) mem[(avm_address[MEMW-1:0] + 4*wr_k + i)] <= avm_writedata[8*i +: 8];
        wr_k <= (wr_k + 3'd1 == avm_burstcount) ? 3'd0 : wr_k + 3'd1;
    end
    if(avm_read && ~avm_waitrequest && ~rd_busy) begin rd_busy <= 1'b1; rd_a <= avm_address; rd_n <= avm_burstcount; rd_wait <= 2 + ($random & 7); end
    else if(rd_busy) begin
        if(rd_wait != 0) rd_wait <= rd_wait - 1;
        else begin
            avm_readdatavalid <= 1'b1;
            avm_readdata <= { mem[rd_a[MEMW-1:0]+3], mem[rd_a[MEMW-1:0]+2], mem[rd_a[MEMW-1:0]+1], mem[rd_a[MEMW-1:0]] };
            rd_a <= rd_a + 4; rd_n <= rd_n - 1; if(rd_n == 1) rd_busy <= 1'b0;
        end
    end
end

// ---------------------------------------------------------------- DUT
reg         mp_req = 0, mp_wr = 0, mp_slow = 0, mp_flush = 0; reg [31:0] mp_addr = 0, mp_wdata = 0; reg [3:0] mp_len = 1;
reg  [1:0]  cpl = 0;
reg         cr0_pg = 0;
reg  [31:0] cr3 = 32'h80000;
wire        mp_acc, mp_st_fast, mp_ld_done, mp_ld_pf, mp_ld_ac, mp_st_done, mp_st_pf, mp_st_ac, mp_busy;
wire [63:0] mp_ld_data;
reg         rd_reset = 0, wr_reset = 0;
cpu_memory dut(
    .clk(clk), .rst_n(rst_n), .read_cpl(cpl), .write_cpl(cpl),
    .tlbcheck_do(1'b0), .tlbcheck_address(32'd0), .tlbcheck_rw(1'b0),
    .tlbflushsingle_do(1'b0), .tlbflushsingle_address(32'd0), .tlbflushall_do(1'b0),
    .invdcode_do(1'b0), .invddata_do(1'b0), .wbinvddata_do(1'b0),
    .prefetch_cpl(2'd0), .prefetch_eip(32'd0), .cs_cache(64'd0),
    .cr0_pg(cr0_pg), .cr0_wp(1'b1), .cr0_am(1'b0), .cr0_cd(1'b0), .cr0_nw(1'b0), .acflag(1'b0), .cr3(cr3),
    .prefetchfifo_accept_do(1'b0), .pipeline_after_read_empty(1'b1), .pipeline_after_prefetch_empty(1'b1),
    .pr_reset(1'b0), .exe_reset(1'b0), .wr_reset(wr_reset),
    .avm_address(avm_address), .avm_writedata(avm_writedata), .avm_byteenable(avm_byteenable), .avm_burstcount(avm_burstcount),
    .avm_write(avm_write), .avm_read(avm_read), .avm_waitrequest(avm_waitrequest), .avm_readdatavalid(avm_readdatavalid),
    .avm_readdata(avm_readdata),
    .mp_req(mp_req), .mp_wr(mp_wr), .mp_addr(mp_addr), .mp_len(mp_len), .mp_wdata(mp_wdata), .mp_slow(mp_slow), .mp_rmw(1'b0), .mp_flush(mp_flush),
    .mp_la(mp_addr), .mp_la_len(mp_len), .mp_la_cpl(cpl), .mp_sa(mp_addr), .mp_sa_len(mp_len), .mp_sa_cpl(cpl),   // (a store is its own look-ahead)
    .mp_acc(mp_acc), .mp_st_fast(mp_st_fast), .mp_ld_done(mp_ld_done), .mp_ld_data(mp_ld_data), .mp_ld_pf(mp_ld_pf), .mp_ld_ac(mp_ld_ac),
    .mp_st_done(mp_st_done), .mp_st_pf(mp_st_pf), .mp_st_ac(mp_st_ac), .mp_busy(mp_busy)
);

// ---------------------------------------------------------------- paging: identity map of the first 1 MB at linear 0 and
// at 0x00400000 (an alias: two linear pages, one physical); page directory at 0x80000, tables at 0x81000 / 0x82000.
// Page attributes by page number p (0-255): p%13==5 not present, p%7==3 read-only (user), p%5==2 supervisor-only.
function [31:0] pte_of(input integer p);
    pte_of = (p % 13 == 5) ? 32'd0 : ({ p[19:0], 12'd0 } | 32'h1 | ((p % 7 == 3) ? 32'h0 : 32'h2) | ((p % 5 == 2) ? 32'h0 : 32'h4));
endfunction
function present(input [31:0] lin);  present = pte_of(lin[19:12]) != 0; endfunction
function writable(input [31:0] lin); writable = (pte_of(lin[19:12]) & 2) != 0; endfunction
function user(input [31:0] lin);     user = (pte_of(lin[19:12]) & 4) != 0; endfunction
task put32(input [31:0] a, input [31:0] v); begin
    { mem[a+3], mem[a+2], mem[a+1], mem[a] } = v; { ref[a+3], ref[a+2], ref[a+1], ref[a] } = v; end endtask

// ---------------------------------------------------------------- driver
integer seed, n_ops, done_ops = 0, errors = 0, n_ld = 0, n_st = 0, n_fast_st = 0, n_flush = 0, n_pf = 0, cyc = 0, k;
reg  [63:0] q_exp [0:15]; reg [3:0] q_len [0:15]; reg q_pf [0:15]; reg [31:0] q_addr [0:15];
integer q_rd = 0, q_wr = 0;                     // outstanding loads, in order
reg         st_wait = 0;                        // a slow store: no more requests until it is done
reg         st_wait_pf;
reg  [31:0] st_a; reg [3:0] st_l; reg [31:0] st_d;
reg  [31:0] a; reg [3:0] l; reg w; reg [63:0] e; reg pf;
reg         use_pg, hot, stall = 0, unal = 0;

// the access is legal in the reference (paging): present, U/S, R/W, every byte's page
function ok_access(input [31:0] lin, input [3:0] len, input wr_, input [1:0] c);
    reg [31:0] last;
    begin
        last = lin + len - 1;
        ok_access = ~use_pg || ((present(lin) && present(last)) &&
                    (c != 3 || (user(lin) && user(last))) &&
                    (~wr_ || (writable(lin) && writable(last))));
    end
endfunction
function [19:0] phys(input [31:0] lin); phys = lin[19:0]; endfunction   // identity / alias: low 20 bits

reg started = 0;
always @(posedge clk) if(rst_n && started) begin
    cyc <= cyc + 1;
    // ---- results of this cycle (as the core would see them)
    if(mp_ld_done || mp_ld_pf || mp_ld_ac) begin
        if(q_rd == q_wr) begin $display("ERROR %0d: load result with no load outstanding", cyc); errors = errors + 1; end
        else begin
            if(mp_ld_done && q_pf[q_rd]) begin $display("ERROR %0d: load %h should fault, got data", cyc, q_addr[q_rd]); errors = errors + 1; end
            if(mp_ld_pf && ~q_pf[q_rd]) begin $display("ERROR %0d: load %h faulted, expected data", cyc, q_addr[q_rd]); errors = errors + 1; end
            if(mp_ld_done && ~q_pf[q_rd]) begin
                e = q_exp[q_rd];
                for(k = 0; k < 8; k = k + 1) if(k < q_len[q_rd] && mp_ld_data[8*k +: 8] !== e[8*k +: 8]) begin
                    if(errors < 20) $display("ERROR %0d: load %h len %0d byte %0d: got %h expected %h (data %h exp %h)", cyc, q_addr[q_rd], q_len[q_rd], k, mp_ld_data[8*k +: 8], e[8*k +: 8], mp_ld_data, e);
                    errors = errors + 1; k = 8;
                end
            end
            if(mp_ld_pf) n_pf = n_pf + 1;
            q_rd = (q_rd + 1) % 16; done_ops = done_ops + 1;
        end
    end
    if(st_wait && (mp_st_done || mp_st_pf || mp_st_ac)) begin
        if(mp_st_done && st_wait_pf) begin $display("ERROR %0d: store %h should fault", cyc, st_a); errors = errors + 1; end
        if(mp_st_pf && ~st_wait_pf) begin $display("ERROR %0d: store %h faulted", cyc, st_a); errors = errors + 1; end
        if(mp_st_pf) begin n_pf = n_pf + 1; wr_reset <= 1'b1; end         // (the core takes the fault: its wr_reset)
        st_wait = 0; done_ops = done_ops + 1;
    end else wr_reset <= 1'b0;
    // ---- this cycle's request was taken?
    if(mp_req && mp_acc && ~(mp_flush && ~mp_wr)) begin
        if(mp_wr) begin
            n_st = n_st + 1;
            pf = ~ok_access(mp_addr, mp_len, 1'b1, cpl);
            if(mp_st_fast) begin
                n_fast_st = n_fast_st + 1; done_ops = done_ops + 1;
                if(pf) begin $display("ERROR %0d: store %h decided fast but faults", cyc, mp_addr); errors = errors + 1; end
            end
            else begin st_wait = 1; st_wait_pf = pf; st_a = mp_addr; end
            if(~pf) for(k = 0; k < 4; k = k + 1) if(k < mp_len) ref[phys(mp_addr + k)] = mp_wdata[8*k +: 8];
        end
        else begin
            n_ld = n_ld + 1;
            pf = ~ok_access(mp_addr, mp_len, 1'b0, cpl);
            e = 64'd0; for(k = 0; k < 8; k = k + 1) if(k < mp_len) e[8*k +: 8] = ref[phys(mp_addr + k)];
            q_exp[q_wr] = e; q_len[q_wr] = mp_len; q_pf[q_wr] = pf; q_addr[q_wr] = mp_addr; q_wr = (q_wr + 1) % 16;
        end
    end
    if(mp_flush) begin                                           // outstanding loads dropped
        done_ops = done_ops + (q_wr - q_rd + 16) % 16; q_rd = q_wr; n_flush = n_flush + 1;
    end
    // ---- next request (the core: a new one when the last was taken, or keeps it up)
    mp_flush <= ~hot && ($random(seed) % 61) == 0 && (q_rd != q_wr);
    if(~mp_req || (mp_acc && ~(mp_flush && ~mp_wr)) || ($random(seed) % 9) == 0) begin
        if(st_wait || (n_ld + n_st) >= n_ops || (~hot && ($random(seed) % 4) == 0)) mp_req <= 1'b0;
        else begin
            w = ($random(seed) % 3) == 0;
            l = w ? 1 + ({$random(seed)} % 4) : 1 + ({$random(seed)} % 8);
            if(l == 3 || l == 5 || l == 6 || l == 7) l = 4;
            // a small region: 16 sets x 4 ways of lines in 2 pages, plus a wider area and the alias page
            if(hot) a = 32'h00010000 + ({$random(seed)} % 'h800) - (l > 1 ? ({$random(seed)} % 2) * 0 : 0);
            else case({$random(seed)} % 4)
            0: a = 32'h00010000 + ({$random(seed)} % 'h2000);
            1: a = 32'h00010000 + (({$random(seed)} % 8) << 12) + ({$random(seed)} % 'h100);
            2: a = (use_pg ? 32'h00400000 : 0) + 32'h00010000 + ({$random(seed)} % 'h2000);
            default: a = 32'h00020000 + ({$random(seed)} % 'h60000);
            endcase
            mp_req <= 1'b1; mp_wr <= w; mp_addr <= a; mp_len <= l; mp_wdata <= $random(seed);
            mp_slow <= ~hot && ($random(seed) % 17) == 0;
            if(hot && ~unal) mp_addr <= { a[31:3], 3'b000 } + (l == 1 ? a[2:0] : l == 2 ? { a[2:1], 1'b0 } : l == 4 ? { a[2], 2'b00 } : 3'd0);   // (aligned: one line)
        end
    end
    if(rd_reset) rd_reset <= 1'b0;
end

initial begin
    if(!$value$plusargs("seed=%d", seed)) seed = 1;
    if(!$value$plusargs("n=%d", n_ops)) n_ops = 20000;
    use_pg = $test$plusargs("pg"); hot = $test$plusargs("hot"); stall = $test$plusargs("stall"); unal = $test$plusargs("unal");
    for(i = 0; i < (1<<MEMW); i = i + 1) begin mem[i] = i ^ (i >> 8) ^ 8'h5A; ref[i] = mem[i]; end
    if(use_pg) begin
        put32(32'h80000, 32'h81007); put32(32'h80000 + 4, 32'h82007);    // linear 0 and 0x400000
        for(i = 0; i < 256; i = i + 1) begin put32(32'h81000 + 4*i, pte_of(i)); put32(32'h82000 + 4*i, pte_of(i)); end
        for(i = 256; i < 1024; i = i + 1) begin put32(32'h81000 + 4*i, 0); put32(32'h82000 + 4*i, 0); end
        cpl = 3;
    end
    repeat(5) @(posedge clk); rst_n = 1;
    repeat(300) @(posedge clk);                                  // the dcache's INIT
    cr0_pg = use_pg;
    @(posedge clk); started = 1;
    while(done_ops < n_ops - 50 || q_rd != q_wr || st_wait || mp_busy) begin
        @(posedge clk);
        if(cyc > 40 * n_ops) begin $display("ERROR: timeout (done %0d of %0d, q %0d, st_wait %b, busy %b)", done_ops, n_ops, (q_wr-q_rd+16)%16, st_wait, mp_busy); errors = errors + 1; done_ops = n_ops; end
        if(done_ops >= n_ops - 50 && (n_ld + n_st) >= n_ops && q_rd == q_wr && ~st_wait && ~mp_busy) done_ops = n_ops;
    end
    $display("%s: %0d loads, %0d stores (%0d fast), %0d flushes, %0d faults, %0d cycles (%.2f per op), %0d errors",
             errors ? "FAIL" : "PASS", n_ld, n_st, n_fast_st, n_flush, n_pf, cyc, 1.0 * cyc / (n_ld + n_st), errors);
    $finish;
end
endmodule
