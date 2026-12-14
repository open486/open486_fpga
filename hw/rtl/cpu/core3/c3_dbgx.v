// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_dbgx (CORE3 + DEBUG_SNAP): the debug snapshot's values from core 3's clock (clk_cpu) to the system clock (clk),
// taken in one clk_cpu cycle on request - a consistent picture, never torn.
//   clk side: cap_req (a pulse) toggles `rq`; clk_cpu side: two flip-flops, and the cycle the toggle arrives the
//   shadow register takes the live values; the cycle after, `ak` follows `rq`; clk side: two flip-flops, and when
//   `ak` equals `rq` again, cap_done (a pulse): the shadow has been stable for at least two clk cycles and stays so
//   until the next request (the datapath-only 10 ns limit of build_pc.tcl's clk_cpu -> clk_sys covers its wires).
// frz: the live freeze bit (dbg_extra dword 40 bit 0) through a two-flop synchronizer - dbg_snap's trigger.
module c3_dbgx #(parameter W = 2929)(
    input               clk_cpu,
    input               c_rst_n,
    input       [W-1:0] live,
    input               frz_live,
    input               clk,
    input               rst_n,
    input               cap_req,
    output reg          cap_done,
    output reg  [W-1:0] shadow,
    output              frz
);
// clk_cpu side
(* ASYNC_REG = "TRUE" *) reg [1:0] rq_s;
reg         rq_d, ak;
always @(posedge clk_cpu or negedge c_rst_n) begin
    if(!c_rst_n) begin rq_s <= 2'b00; rq_d <= 1'b0; ak <= 1'b0; end
    else begin rq_s <= { rq_s[0], rq }; rq_d <= rq_s[1]; ak <= rq_d; end
end
always @(posedge clk_cpu) if(rq_s[1] != rq_d) shadow <= live;
// clk side
(* ASYNC_REG = "TRUE" *) reg [1:0] ak_s;
(* ASYNC_REG = "TRUE" *) reg [1:0] fz_s;
reg         rq, busy;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin ak_s <= 2'b00; rq <= 1'b0; busy <= 1'b0; cap_done <= 1'b0; end
    else begin
        ak_s <= { ak_s[0], ak };
        cap_done <= 1'b0;
        if(cap_req && ~busy) begin rq <= ~rq; busy <= 1'b1; end
        else if(busy && ak_s[1] == rq) begin busy <= 1'b0; cap_done <= 1'b1; end
    end
end
always @(posedge clk) fz_s <= { fz_s[0], frz_live };
assign frz = fz_s[1];
endmodule
