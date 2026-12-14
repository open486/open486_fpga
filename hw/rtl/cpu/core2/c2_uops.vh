// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c2_uops.vh: the micro-op generator - D2's decoded instruction (d_*), its micro-op number (d_k) and the event
// state (ev_*) -> this cycle's micro-op (u_*). Included inside cpu_core2 (and core 3, docs/CORE3_STUDY.md S1): the
// including module declares the d_* / u_* / ev_* registers, the architectural state it reads (t[], sd[], tr_d,
// gdtr / idtr, eflags) and the helper wires above the include in cpu_core2.v. Pure combinational; no state.

// ModR/M effective address -> u_ea_*, the default segment (SS for BP / ESP / EBP bases), the override
task ea;
    begin
        u_am = AM_EA; u_ds = UD_D; u_ad32 = d_ad32; u_ea_b = 1'b0; u_ea_i = 1'b0; u_ea_sc = 2'd0; u_seg = DS;
        if(d_ad32) begin
            if(d_rm != 3'd4) begin u_ea_b = ~(d_mod == 2'b00 && d_rm == 3'd5); u_ea_base = d_rm; end
            else begin
                u_ea_b = ~(d_mod == 2'b00 && d_sib[2:0] == 3'd5); u_ea_base = d_sib[2:0];
                u_ea_i = d_sib[5:3] != 3'd4; u_ea_idx = d_sib[5:3]; u_ea_sc = d_sib[7:6];
            end
            if(u_ea_b && (u_ea_base == 3'd4 || u_ea_base == 3'd5)) u_seg = SS;
        end
        else begin
            case(d_rm)
                3'd0: begin u_ea_b = 1'b1; u_ea_base = 3'd3; u_ea_i = 1'b1; u_ea_idx = 3'd6; end   // BX+SI
                3'd1: begin u_ea_b = 1'b1; u_ea_base = 3'd3; u_ea_i = 1'b1; u_ea_idx = 3'd7; end   // BX+DI
                3'd2: begin u_ea_b = 1'b1; u_ea_base = 3'd5; u_ea_i = 1'b1; u_ea_idx = 3'd6; u_seg = SS; end   // BP+SI
                3'd3: begin u_ea_b = 1'b1; u_ea_base = 3'd5; u_ea_i = 1'b1; u_ea_idx = 3'd7; u_seg = SS; end   // BP+DI
                3'd4: begin u_ea_b = 1'b1; u_ea_base = 3'd6; end                                    // SI
                3'd5: begin u_ea_b = 1'b1; u_ea_base = 3'd7; end                                    // DI
                3'd6: begin u_ea_b = d_mod != 2'b00; u_ea_base = 3'd5; if(d_mod != 2'b00) u_seg = SS; end   // BP / disp16
                default: begin u_ea_b = 1'b1; u_ea_base = 3'd3; end                                 // BX
            endcase
        end
        if(d_segv) u_seg = d_seg;
    end
endtask
// string operands: [seg:ESI] (DS or the override), [ES:EDI]; ESI / EDI +- the element size (by DF, in X)
task str_src; begin u_am = AM_EA; u_ad32 = d_ad32; u_ea_b = 1'b1; u_ea_base = 3'd6; u_ea_i = 1'b0; u_ds = UD_0; u_seg = d_segv ? d_seg : DS; end endtask
task str_dst; begin u_am = AM_EA; u_ad32 = d_ad32; u_ea_b = 1'b1; u_ea_base = 3'd7; u_ea_i = 1'b0; u_ds = UD_0; u_seg = ES; end endtask
// the memory micro-op also steps its pointer (port 2: n +- the element size, from A's offset; C6)
task str_step(input [2:0] n); begin u_wr2 = 1'b1; u_rd2 = { 1'b0, n }; u_sz2 = d_ad32 ? SZ32 : SZ16; end endtask
task str_adv(input [2:0] n); begin u_cls = C_SADV; u_sz = d_ad32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = { 1'b0, n }; u_rd = { 1'b0, n }; u_wr = 1'b1; end endtask
// LxS: T0 <- [m] (offset); T1 <- [m + n] (selector); seg <- T1; r <- T0
task lxs(input [2:0] sg);
    begin
        u_last = d_k == 7'd3;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; ea; u_mem = M_LD; end
        else if(d_k == 7'd1) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; ea; u_ds = UD_DOB; u_mem = M_LD; end
        else if(d_k == 7'd2) begin u_cls = C_MOVS; u_sz = SZ16; u_fn = { 2'b00, sg }; u_rb_v = 1'b1; u_rb = R_T1; end
        else begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = { 1'b0, d_rf }; u_rb_v = 1'b1; u_rb = R_T0; end
    end
endtask
// LAR / LSL / VERR / VERW: T1 <- selector; T2:T3 <- its descriptor (no fault); check -> ZF (and LAR / LSL's result)
task larx;
    begin
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; rm_srcb; end
        else if(d_k == 7'd1) begin u_cls = C_DLD; u_fn = 5'd8; u_rb_v = 1'b1; u_rb = R_T1; u_wr = 1'b1; u_rd = R_T2; u_sz = SZ32;
                                   u_wr2 = 1'b1; u_rd2 = R_T3; u_sz2 = SZ32; u_am = AM_DESC; u_ds = UD_0; u_mem = M_LD; end
        else begin u_cls = C_LARX; u_fn = d_op == 8'h00 ? { 3'd0, 1'b1, d_rf[0] } : { 4'd0, d_op[0] }; u_fw = 1'b1;
                   u_ra_v = 1'b1; u_ra = R_T2; u_wr = d_op != 8'h00; u_rd = { 1'b0, d_rf }; u_sz = osz; end
    end
endtask
// IRET / RETF in protected mode. Same level: pop EIP (T0), CS (T1) [, EFLAGS (T4)]; CS descriptor; return check;
// [EFLAGS]; load CS (RPL kept), jump. Outer (CS.RPL > CPL): also pop ESP (T5), SS (T6); load SS checked at the new
// CPL; reload the CS descriptor; ESP <- T5 (+ imm); null data segments above the new CPL; [EFLAGS]; load CS, jump.
wire        ret_outer = t[1][1:0] > cpl;
// the canonical step (the case below) for D's micro-op number: IRET / RETF x same level / outer
function [6:0] rcanon(input iret, input outer, input [6:0] k);
    if(iret && outer) rcanon = k;                                                   // 0-13
    else if(iret) rcanon = k <= 7'd2 ? k : k == 7'd3 ? 7'd5 : k == 7'd4 ? 7'd6 : k == 7'd5 ? 7'd12 : 7'd13;
    else if(outer) rcanon = k <= 7'd1 ? k : k <= 7'd10 ? k + 7'd1 : 7'd13;           // (no EFLAGS step: 2 -> 3 ...)
    else rcanon = k <= 7'd1 ? k : k == 7'd2 ? 7'd5 : k == 7'd3 ? 7'd6 : 7'd13;
endfunction
task pop_t(input [3:0] dst, input [31:0] extra);
    begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = dst; u_ra_v = 1'b1; u_ra = 4'd4; u_wr2 = 1'b1; u_rd2 = 4'd4;
          u_iv = extra; u_is = UI_V; stk(32'd0); u_mem = M_LD; end
endtask
task dld(input [3:0] selr, input [2:0] sg);
    begin u_cls = C_DLD; u_fn = { 2'b00, sg }; u_rb_v = 1'b1; u_rb = selr; u_wr = 1'b1; u_rd = R_T2; u_sz = SZ32;
          u_wr2 = 1'b1; u_rd2 = R_T3; u_sz2 = SZ32; u_am = AM_DESC; u_ds = UD_0; u_mem = M_LD; end
endtask
// IRET to V86 (after EIP CS EFLAGS): 3 ESP (T5), 4 SS (T6), then ES DS FS GS each popped into T7 and written,
// SS <- T6, ESP <- T5 (32-bit), EFLAGS <- T4 (all, VM included), CS <- T1 + jump T0
task v86_ret;
    begin
        u_last = 1'b0; u_sz = osz;
        case(d_k)
            7'd3: pop_t(R_T5, 32'd0);
            7'd4: pop_t(R_T6, 32'd0);
            7'd5, 7'd7, 7'd9, 7'd11: pop_t(R_T7, 32'd0);
            7'd6, 7'd8, 7'd10, 7'd12: begin u_cls = C_RSEG; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T7;
                                             u_fn = d_k == 7'd6 ? ES : d_k == 7'd8 ? DS : d_k == 7'd10 ? FS : GS; end
            7'd13: begin u_cls = C_RSEG; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T6; u_fn = SS; end
            7'd14: begin u_cls = C_MOV; u_sz = SZ32; u_wr = 1'b1; u_rd = 4'd4; u_rb_v = 1'b1; u_rb = R_T5; end
            7'd15: begin u_cls = C_WRF; u_fn = 5'd11; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T4; end
            default: begin u_cls = C_RSEG; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T1; u_fn = 5'd8 | CS; u_last = 1'b1; end
        endcase
    end
endtask
task pm_ret(input iret);
    // step numbers (iret / retf) after normalizing (rk): 0 EIP, 1 CS, 2 EFLAGS (iret), then 3/2 ESP, 4/3 SS (outer only),
    // then DLD CS, RCHK, (outer: DLD SS, SEGW SS, DLD CS, ESP, SEGNULL), (iret: WRF), SEGW CS
    reg [6:0] k;
    begin
        k = rcanon(iret, ret_outer, d_k);
        u_last = 1'b0; u_sz = osz;
        case(k)
            7'd0: pop_t(R_T0, 32'd0);
            7'd1: pop_t(R_T1, (~iret && d_op == 8'hCA) ? { 16'd0, d_imm[15:0] } : 32'd0);
            7'd2: pop_t(R_T4, 32'd0);
            7'd3: pop_t(R_T5, 32'd0);
            7'd4: pop_t(R_T6, 32'd0);
            7'd5: dld(R_T1, CS);
            7'd6: begin u_cls = C_RCHK; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; end
            7'd7: dld(R_T6, SS);
            7'd8: begin u_cls = C_SEGW; u_fn = { 2'b00, SS }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T6;
                        u_cplov = 1'b1; u_is = UI_T1RPL; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8; end
            7'd9: dld(R_T1, CS);
            7'd10: begin u_cls = C_ADDNF; u_sz = sd[SS][54] ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = R_T5; u_rd = 4'd4; u_wr = 1'b1; u_immb = 1'b1;
                         u_iv = (~iret && d_op == 8'hCA) ? { 16'd0, d_imm[15:0] } : 32'd0; u_is = UI_V; end
            7'd11: begin u_cls = C_SEGNULL; u_is = UI_T1RPL; end
            7'd12: begin u_cls = C_WRF; u_fn = d_op32 ? 5'd10 : 5'd9; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T4; end
            default: begin u_cls = C_SEGW; u_fn = { 1'b1, 1'b1, CS }; u_ret = 1'b1; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1;
                           u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8; u_sz = osz; u_last = 1'b1; end
        endcase
    end
endtask
// Hardware task switch (C5; 32-bit TSS). Started by a C_TSS start micro-op (far JMP / CALL to a TSS or a task gate:
// the DPL check, the gate's P; IRET with NT), which W turns into an event with ev_ts; or by an event's task gate (C_GATE).
// Then D issues these micro-ops one at a time (event branch), step c = ts_canon(d_k):
//  0 T1 <- the new TSS selector (IRET: the back link; a task gate: its selector)  1 its descriptor -> T2:T3 (probe)
//  2 check the new TSS  3 T5 <- its EIP  4-19 save EIP, EFLAGS (IRET: NT clear), EAX..EDI, ES..GS in the current TSS
//  20 JMP / IRET: clear the old TSS's busy bit; CALL / INT: the back link  21 set the new busy bit (not IRET)
//  22 TR <- T1, T2:T3 (busy), CR0.TS - from here a fault belongs to the new task (reported at its EIP)
//  23-30 EAX..EDI  31 T0 <- EFLAGS  32 (CALL / INT) NT  33 T1 <- CR3  34 T6 <- LDT  35 T4 <- CS
//  36-45 ES SS DS FS GS: the selector only (V86 task: real-style segments)  - every TSS read is done with the old CR3 -
//  46 CR3 (paging)  47 48 LDTR (#TS)  49 EFLAGS  50-66 CS SS ES DS FS GS: descriptor, checks at the new CPL (#TS / #NP
//  / #SS), load (V86: 50 CS real-style)  [67 the error code of an exception on the new stack]  68 jump to the new EIP
task ts_start(input [1:0] src);
    begin u_cls = C_TSS; u_fn = 5'd0; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T1; u_iv = { 30'd0, src }; u_is = UI_V; u_last = 1'b0; end
endtask
function [2:0] ts_seg(input [6:0] c);       // the segment register of steps 36-45 and 52-66
    ts_seg = c <= 7'd37 ? ES : c <= 7'd39 ? SS : c <= 7'd41 ? DS : c <= 7'd43 ? FS : c <= 7'd45 ? GS :
             c <= 7'd54 ? SS : c <= 7'd57 ? ES : c <= 7'd60 ? DS : c <= 7'd63 ? FS : GS;
endfunction
wire        ts_vm = t[0][17];                   // the new task's EFLAGS.VM (T0 from step 31 on)
wire [6:0]  ts_j  = d_k - 7'd50;
wire [6:0]  ts_ns = ts_vm ? 7'd1 : 7'd17;       // segment-load steps
wire [6:0]  ts_c  = d_k <= 7'd49 ? d_k : ts_j < ts_ns ? d_k : (ev_tsrc == 2'd3 && ev_haserr && ts_j == ts_ns) ? 7'd67 : 7'd68;
task ts_uop(input [6:0] c);
    reg [31:0] tb, tbo;
    reg [6:0]  toff;
    reg [2:0]  sg;
    reg [6:0]  q;
    begin
        tb = dbase(tr_d);                       // the current TSS (the new one from step 23 on)
        sg = ts_seg(c);
        // the TSS field each step reads or writes: one adder, its offset chosen by the step (area)
        toff = c == 7'd4 ? 7'h20 : (c == 7'd5 || c == 7'd31) ? 7'h24 :
               (c >= 7'd6  && c <= 7'd13) ? 7'h28 + { 2'b00, (c[2:0] - 3'd6), 2'b00 } :
               (c >= 7'd14 && c <= 7'd19) ? 7'h48 + { 2'b00, (c[2:0] - 3'd6), 2'b00 } :
               (c >= 7'd23 && c <= 7'd30) ? 7'h28 + { 2'b00, (c[2:0] - 3'd7), 2'b00 } :
               c == 7'd33 ? 7'h1C : c == 7'd34 ? 7'h60 : c == 7'd35 ? 7'h4C :
               (c >= 7'd36 && c <= 7'd45) ? 7'h48 + { 2'b00, sg, 2'b00 } : 7'h00;
        tbo = tb + { 25'd0, toff };
        u_last = c == 7'd68; u_sz = SZ32; u_am = AM_LIN; u_is = UI_0;
        if(c == 7'd0) begin
            if(ev_tsrc == 2'd2) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
            else if(t[3][12:8] == 5'h05) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_immb = 1'b1; u_is = UI_T2HI; end
            else u_cls = C_NOP;
        end
        else if(c == 7'd1 || c == 7'd47 || (c == 7'd50 && ~ts_vm)) begin dld(c == 7'd1 ? R_T1 : c == 7'd47 ? R_T6 : R_T4, CS); u_fn = 5'd8; end
        else if(c == 7'd2) begin u_cls = C_TSS; u_fn = 5'd1; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T1; end
        else if(c == 7'd3) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T5; u_mem = M_LD; u_ds = UD_DSC20; end
        else if(c == 7'd4) begin u_cls = C_MOV; u_immb = 1'b1; u_is = UI_RET; u_mem = M_ST; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd5) begin u_cls = C_MOV; u_immb = 1'b1; u_is = UI_EFL; u_mem = M_ST; u_dv = tbo; u_ds = UD_V; end
        else if(c <= 7'd13) begin q = c - 7'd6; u_cls = C_MOV; u_rb_v = 1'b1; u_rb = { 1'b0, q[2:0] }; u_mem = M_ST; u_dv = tbo; u_ds = UD_V; end
        else if(c <= 7'd19) begin q = c - 7'd14; u_cls = C_RDS; u_fn = { 2'b00, q[2:0] }; u_sz = SZ16; u_mem = M_ST; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd20) begin
            if(~ev_tsrc[0]) begin u_cls = C_MOV; u_sz = SZ8; u_immb = 1'b1; u_is = UI_TRAR; u_mem = M_ST;
                                  u_ds = UD_GTR; end
            else begin u_cls = C_MOV; u_sz = SZ16; u_immb = 1'b1; u_is = UI_TRSEL; u_mem = M_ST; u_ds = UD_DSC; end
        end
        else if(c == 7'd21) begin
            if(ev_tsrc == 2'd2) u_cls = C_NOP;
            else begin u_cls = C_MOV; u_sz = SZ8; u_immb = 1'b1; u_is = UI_T3AR; u_mem = M_ST;
                       u_ds = UD_GT1; end
        end
        else if(c == 7'd22) begin u_cls = C_TSS; u_fn = 5'd2; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T1; u_ts = UT_T5; end
        else if(c <= 7'd30) begin q = c - 7'd23; u_cls = C_MOV; u_wr = 1'b1; u_rd = { 1'b0, q[2:0] }; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd31) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd32) begin u_cls = C_ALU; u_fn = A_OR; u_ra_v = 1'b1; u_ra = R_T0; u_rd = R_T0; u_wr = 1'b1; u_immb = 1'b1;
                                  u_is = UI_NT; end
        else if(c == 7'd33) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T1; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd34) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T6; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
        else if(c == 7'd35) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T4; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
        else if(c <= 7'd45) begin
            if(~c[0]) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T7; u_mem = M_LD; u_dv = tbo; u_ds = UD_V; end
            else begin u_cls = C_RSEG; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T7; u_fn = (ts_vm ? 5'd0 : 5'd16) | { 2'b00, sg }; end   // (fn 16: the selector only)
        end
        else if(c == 7'd46) begin u_cls = C_TSS; u_fn = 5'd3; u_rb_v = 1'b1; u_rb = R_T1; end
        else if(c == 7'd48) begin u_cls = C_TSS; u_fn = 5'd4; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T6; end
        else if(c == 7'd49) begin u_cls = C_WRF; u_fn = 5'd11; u_ra_v = 1'b1; u_ra = R_T0; end
        else if(c == 7'd50) begin u_cls = C_RSEG; u_sz = SZ16; u_rb_v = 1'b1; u_rb = R_T4; u_fn = { 2'b00, CS }; end     // (V86)
        else if(c <= 7'd66) begin
            q = (c - 7'd51) % 7'd3;
            if(c != 7'd51 && q == 7'd1) begin u_cls = C_RDS; u_fn = { 2'b00, sg }; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T7; end
            else if(q == 7'd2) begin dld(R_T7, sg); u_fn = 5'd8; end
            else begin u_cls = C_SEGW; u_fn = { 2'b01, c == 7'd51 ? CS : sg }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1;
                       u_rb = c == 7'd51 ? R_T4 : R_T7; u_cplov = 1'b1; u_is = UI_T4RPL; u_am = AM_DESC; u_ds = UD_5;
                       u_mem = M_ST; u_msz = SZ8; end
        end
        else if(c == 7'd67) begin u_cls = C_PUSH; u_sz = ssz; u_msz = SZ32; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                                  u_immb = 1'b1; u_is = UI_ERR; stk(32'hFFFFFFFC); u_mem = M_ST; end
        else begin u_cls = C_JMP; u_ts = UT_EIP0; end
    end
endtask
// far CALL / JMP in protected mode (serialized; D reads the target's descriptor and the gate / inner state):
// 0 T0 <- offset, 1 T1 <- selector, 2 its descriptor -> T2:T3; code segment: 3 check, (CALL: 4 push CS, 5 push EIP),
// load CS + jump; call gate: 3 gate check (T1 <- target selector, T0 <- offset), 4 target descriptor, 5 target check,
// JMP: 6 load CS; CALL same level: 6 push CS, 7 push EIP, 8 load CS; CALL inner level: 6-14 the stack switch (as for
// events), 15.. the parameters (load T4 from the old stack, push T4; the last one first), push CS, push EIP,
// the target descriptor again, load CS (RPL = the new CPL)
task far_xfer(input call, input [1:0] src);              // src: 0 ptr16:16/32 (imm), 1 m16:16/32
    reg [6:0] k, pe, kp;
    begin
        k = d_k; u_last = 1'b0; u_sz = osz; kp = d_k - 7'd15;   // (kp: the step within the parameter loop)
        pe = 7'd15 + { 1'b0, cgcnt, 1'b0 };                  // the first step after the parameters
        if(k == 7'd0) begin
            if(src == 2'd0) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; u_immb = 1'b1; u_is = UI_IMMOP; end
            else begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; ea; u_mem = M_LD; end
        end
        else if(k == 7'd1) begin
            if(src == 2'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_immb = 1'b1; u_is = UI_IMM2; end
            else begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; ea; u_ds = UD_DOB; u_mem = M_LD; end
        end
        else if(k == 7'd2) dld(R_T1, CS);
        else if(k == 7'd3) begin
            if(t[3][12]) begin u_cls = C_CCHK; u_fn = { 4'd0, call }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; end
            else if(t[3][11:8] == 4'h9 || t[3][11:8] == 4'h5) ts_start({ 1'b0, call });   // an available 32-bit TSS, a task gate
            else begin u_cls = C_CGATE; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; u_wr = 1'b1; u_rd = R_T1; u_sz = SZ16;
                       u_wr2 = 1'b1; u_rd2 = R_T0; u_sz2 = SZ32; end
        end
        else if(~far_gate) begin                             // a code segment
            if(call && k == 7'd4) begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                                        u_is = UI_1; stk(32'd0 - obytes); u_mem = M_ST; end
            else if(call && k == 7'd5) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                                        u_immb = 1'b1; u_is = UI_NXT; stk(32'd0 - obytes); u_mem = M_ST; end
            else far_cs(1'b0);
        end
        else if(k == 7'd4) dld(R_T1, CS);
        else if(k == 7'd5) begin u_cls = C_GCHK; u_fn = { 3'd0, call, 1'b1 }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; end
        else if(~call) far_cs(1'b0);                         // JMP through a gate
        else if(~ev_inner) begin                             // CALL, same level
            if(k == 7'd6) gpush_s(1'b1, 4'd0);
            else if(k == 7'd7) gpush_imm(nxt);
            else far_cs(1'b0);
        end
        else begin                                           // CALL to an inner level
            case(k)
                7'd6:  begin u_cls = C_RDS; u_fn = { 2'b00, SS }; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T5; end
                7'd7:  begin u_cls = C_MOV; u_sz = ssz; u_wr = 1'b1; u_rd = R_T6; u_rb_v = 1'b1; u_rb = 4'd4; end
                7'd8:  begin u_cls = C_MOV; u_sz = tss32 ? SZ32 : SZ16; u_wr = 1'b1; u_rd = R_T4; u_am = AM_LIN; u_mem = M_LD;
                             u_ds = UD_TRSP; end
                7'd9:  begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T7; u_am = AM_LIN; u_mem = M_LD;
                             u_ds = UD_TRSS; end
                7'd10: dld(R_T7, SS);
                7'd11: begin u_cls = C_SEGW; u_fn = { 2'b00, SS }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T7;
                             u_cplov = 1'b1; u_is = UI_NCPL; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8; end
                7'd12: begin u_cls = C_MOV; u_sz = sd[SS][54] ? SZ32 : SZ16; u_wr = 1'b1; u_rd = 4'd4; u_rb_v = 1'b1; u_rb = R_T4; end
                7'd13: gpush_s(1'b0, R_T5);
                7'd14: gpush_s(1'b0, R_T6);
                default:
                    if(k < pe) begin                         // parameter (cgcnt - 1 - j) of the old stack
                        if(~kp[0]) begin u_cls = C_MOV; u_sz = cg32 ? SZ32 : SZ16; u_wr = 1'b1; u_rd = R_T4; u_am = AM_LIN; u_mem = M_LD;
                                        u_ea_i = 1'b1; u_usr = 1'b1;     // (AM_LIN + the old ESP in T6, see the address unit)
                                        u_dv = oss_base + ({ 27'd0, cgcnt - 5'd1 - kp[5:1] } << (cg32 ? 2 : 1)); u_ds = UD_V; end
                        else gpush_s(1'b0, R_T4);
                    end
                    else if(k == pe) gpush_s(1'b1, 4'd0);
                    else if(k == pe + 7'd1) gpush_imm(nxt);
                    else if(k == pe + 7'd2) dld(R_T1, CS);
                    else far_cs(1'b1);
            endcase
        end
    end
endtask
// a push at the gate's size (call gates): a segment register (CS) or a register
task gpush_s(input sreg, input [3:0] rr);
    begin u_cls = C_PUSH; u_sz = ssz; u_msz = (far_gate ? cg32 : d_op32) ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
          if(sreg) begin u_fn = 5'd1; u_is = UI_1; end else begin u_rb_v = 1'b1; u_rb = rr; end
          stk(((far_gate ? cg32 : d_op32)) ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
endtask
task gpush_imm(input [31:0] v);
    begin u_cls = C_PUSH; u_sz = ssz; u_msz = (far_gate ? cg32 : d_op32) ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
          u_immb = 1'b1; u_iv = v; u_is = UI_V; stk(((far_gate ? cg32 : d_op32)) ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
endtask
// load CS (checked before), jump to T0: RPL = the new CPL (inner) or the CPL
task far_cs(input inner);
    begin u_cls = C_SEGW; u_fn = { 1'b1, 1'b1, CS }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; u_cplov = 1'b1;
          u_iv = { 30'd0, inner ? ev_ncpl : cpl }; u_is = UI_V; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8;
          u_sz = (far_gate ? cg32 : d_op32) ? SZ32 : SZ16; u_last = 1'b1; end
endtask
// the stack: SS:ESP + off, stack size
task stk(input [31:0] off); begin u_am = AM_STK; u_dv = off; u_ds = UD_V; u_seg = SS; u_ea_b = 1'b1; u_ea_base = 3'd4; u_ea_i = 1'b0; end endtask
// r/m as the destination of an ALU-like op: register (ra = rd = rm) or memory (RMW: A = mem)
task rm_dst(input st_only);
    begin
        if(rm_reg) begin u_ra_v = ~st_only; u_ra = { 1'b0, d_rm }; u_rd = u_ra; u_wr = 1'b1; end
        else begin ea; u_mem = st_only ? M_ST : M_RMW; end
    end
endtask
// r/m as a source in operand B: register or a load
task rm_srcb; begin if(rm_reg) begin u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; end else begin ea; u_mem = M_LD; end end endtask
// r/m as a source in operand A
task rm_srca; begin if(rm_reg) begin u_ra_v = 1'b1; u_ra = { 1'b0, d_rm }; end else begin ea; u_mem = M_LDA; end end endtask

always @(*) begin
    u_last = 1'b1; u_wr = 1'b0; u_fw = 1'b0; u_immb = 1'b0; u_ra_v = 1'b0; u_rb_v = 1'b0;
    u_cls = C_BAD; u_sirb = 1'b0; u_fn = 5'd0; u_sz = bsz; u_msz = 2'd3; u_ra = 4'd0; u_rb = 4'd0; u_rd = 4'd0; u_is = UI_IMM; u_iv = 32'd0; u_ts = UT_NXT;
    u_ea_b = 1'b0; u_ea_i = 1'b0; u_ea_base = 3'd0; u_ea_idx = 3'd0; u_ea_sc = 2'd0; u_ad32 = d_ad32;
    u_mem = M_NONE; u_am = AM_EA; u_seg = DS; u_ds = UD_0; u_dv = 32'd0;
    u_wr2 = 1'b0; u_rd2 = 4'd0; u_sz2 = ssz; u_cnt = 2'd0; u_xlat = 1'b0; u_bto = 1'b0; u_ev = 1'b0; u_split = 1'b0; u_ret = 1'b0; u_cplov = 1'b0; u_usr = 1'b0;
    if(ev_pend && cr0_pe) begin
        // event delivery, protected mode (same privilege; one micro-op at a time, the pipeline empty):
        // gate -> T2:T3; check it, T1 <- selector, T0 <- offset; CS descriptor -> T2:T3; check it;
        // push EFLAGS, CS, EIP (, error code); clear TF NT RF (IF: interrupt gate); load CS, jump T0
        u_ev = 1'b1; u_last = ev_k == 7'd9; u_sz = ev_g32 ? SZ32 : SZ16; u_is = UI_VEC;
        if(ev_ts) ts_uop(ts_c);
        else case(ev_k)
            7'd0: begin u_cls = C_GLD; u_wr = 1'b1; u_rd = R_T2; u_wr2 = 1'b1; u_rd2 = R_T3; u_sz = SZ32; u_sz2 = SZ32;
                        u_am = AM_LIN; u_ds = UD_IDT8; u_mem = M_LD; end
            7'd1: begin u_cls = C_GATE; u_ra_v = 1'b1; u_ra = R_T2; u_wr = 1'b1; u_rd = R_T1; u_sz = SZ16;
                        u_wr2 = 1'b1; u_rd2 = R_T0; u_sz2 = SZ32; end
            7'd2: begin u_cls = C_DLD; u_fn = { 2'b00, CS }; u_rb_v = 1'b1; u_rb = R_T1; u_wr = 1'b1; u_rd = R_T2; u_sz = SZ32;
                        u_wr2 = 1'b1; u_rd2 = R_T3; u_sz2 = SZ32; u_am = AM_DESC; u_ds = UD_0; u_mem = M_LD; end
            7'd3: begin u_cls = C_GCHK; u_fn = 5'd0; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1; end   // (fn 0: an event)
            7'd4: begin u_cls = C_PUSH; u_fn = 5'd3; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd5: begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_is = UI_1; stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd6: begin u_cls = C_PUSH; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_immb = 1'b1; u_is = UI_RET; stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd7: begin u_cls = C_PUSH; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_immb = 1'b1; u_is = UI_ERR; stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd8: begin u_cls = C_WRF; u_fn = 5'd4; end
            // the stack switch (inner level): T5 <- SS; T6 <- ESP; T4 <- ESPn, T7 <- SSn from the TSS; load SS at CPL n;
            // ESP <- T4; push T5, T6 (the old SS:ESP); later the CS descriptor is loaded again (29)
            7'd20: begin u_cls = C_RDS; u_fn = { 2'b00, SS }; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T5; end
            7'd21: begin u_cls = C_MOV; u_sz = ssz; u_wr = 1'b1; u_rd = R_T6; u_rb_v = 1'b1; u_rb = 4'd4; end
            7'd22: begin u_cls = C_MOV; u_sz = tss32 ? SZ32 : SZ16; u_wr = 1'b1; u_rd = R_T4; u_am = AM_LIN; u_mem = M_LD;
                         u_ds = UD_TRSP; end
            7'd23: begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T7; u_am = AM_LIN; u_mem = M_LD;
                         u_ds = UD_TRSS; end
            7'd24: dld(R_T7, SS);
            7'd25: begin u_cls = C_SEGW; u_fn = { 2'b00, SS }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T7;
                         u_cplov = 1'b1; u_is = UI_NCPL; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8; end
            7'd26: begin u_cls = C_MOV; u_sz = sd[SS][54] ? SZ32 : SZ16; u_wr = 1'b1; u_rd = 4'd4; u_rb_v = 1'b1; u_rb = R_T4; end
            7'd27: begin u_cls = C_PUSH; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                         u_rb_v = 1'b1; u_rb = R_T5; stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd28: begin u_cls = C_PUSH; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                         u_rb_v = 1'b1; u_rb = R_T6; stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd29: dld(R_T1, CS);
            7'd40, 7'd41, 7'd42, 7'd43: begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = ev_g32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd4;
                        u_rd = 4'd4; u_wr = 1'b1; u_is = UI_TSSEG;
                        stk(ev_g32 ? 32'hFFFFFFFC : 32'hFFFFFFFE); u_mem = M_ST; end
            7'd44: begin u_cls = C_SEGNULL; u_fn = 5'd1; end    // (from V86: DS ES FS GS <- null)
            default: begin u_cls = C_SEGW; u_fn = { 1'b1, 1'b1, CS }; u_ra_v = 1'b1; u_ra = R_T2; u_rb_v = 1'b1; u_rb = R_T1;
                           u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8; u_sz = ev_g32 ? SZ32 : SZ16; end
        endcase
    end
    else if(ev_pend) begin
        // event delivery, real mode: T0:T1 <- IVT[vec]; push FLAGS; IF = TF = AC = 0; push CS; push IP; jump T1:T0
        u_ev = 1'b1; u_last = d_k == 7'd6;
        case(d_k)
            7'd0: begin u_cls = C_MOV; u_fn = 5'd1; u_is = UI_VEC; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T0; u_am = AM_LIN; u_ds = UD_IDT4; u_mem = M_LD; end   // (fn 1: the IVT limit check in W)
            7'd1: begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_am = AM_LIN; u_ds = UD_IDT4H; u_mem = M_LD; end
            7'd2: begin u_cls = C_PUSH; u_fn = 5'd2; u_sz = ssz; u_msz = SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1; stk(32'hFFFFFFFE); u_mem = M_ST; end
            7'd3: begin u_cls = C_WRF; u_fn = 5'd3; u_sz = SZ16; end
            7'd4: begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_is = UI_1; stk(32'hFFFFFFFE); u_mem = M_ST; end
            7'd5: begin u_cls = C_PUSH; u_sz = ssz; u_msz = SZ16; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_immb = 1'b1; u_is = UI_RET; stk(32'hFFFFFFFE); u_mem = M_ST; end
            default: begin u_cls = C_JMPFR; u_sz = SZ16; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
        endcase
    end
    else if(~d_2b) casez(d_op)
    // ALU r/m,r (dest r/m) / r,r/m (dest r)
    8'b00???0??: if(d_op[2:1] != 2'b11) begin
        u_cls = C_ALU; u_fn = { 2'b00, d_op[5:3] }; u_fw = 1'b1;
        if(d_op[1]) begin u_ra_v = 1'b1; u_ra = { 1'b0, d_rf }; u_rd = u_ra; u_wr = d_op[5:3] != 3'd7; rm_srcb; end
        else begin
            u_rb_v = 1'b1; u_rb = { 1'b0, d_rf };
            if(d_op[5:3] == 3'd7) rm_srca; else rm_dst(1'b0);
        end
    end
    8'b00???10?: if(d_op[7:6] == 2'b00) begin                  // ALU acc, imm
        u_cls = C_ALU; u_fn = { 2'b00, d_op[5:3] }; u_fw = 1'b1; u_wr = d_op[5:3] != 3'd7;
        u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0; u_immb = 1'b1;
    end
    8'b0100????: begin                                          // INC / DEC r
        u_cls = C_ALU; u_fn = d_op[3] ? A_DEC : A_INC; u_sz = osz; u_fw = 1'b1; u_wr = 1'b1;
        u_ra_v = 1'b1; u_ra = { 1'b0, d_op[2:0] }; u_rd = u_ra;
    end
    8'b100000??: begin                                          // group 1 r/m, imm
        u_cls = C_ALU; u_fn = { 2'b00, d_rf }; u_fw = 1'b1; u_immb = 1'b1;
        if(d_op == 8'h83) u_is = UI_SIMM8;
        if(d_rf == 3'd7) rm_srca; else rm_dst(1'b0);
    end
    8'h84, 8'h85: begin u_cls = C_ALU; u_fn = A_AND; u_fw = 1'b1; u_rb_v = 1'b1; u_rb = { 1'b0, d_rf }; rm_srca; end   // TEST
    8'hA8, 8'hA9: begin u_cls = C_ALU; u_fn = A_AND; u_fw = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_immb = 1'b1; end
    8'hF6, 8'hF7: case(d_rf)
        3'd0, 3'd1: begin u_cls = C_ALU; u_fn = A_AND; u_fw = 1'b1; u_immb = 1'b1; rm_srca; end                  // TEST r/m, imm
        3'd2: begin u_cls = C_ALU; u_fn = A_NOT; rm_dst(1'b0); end
        3'd3: begin u_cls = C_ALU; u_fn = A_NEG; u_fw = 1'b1; rm_dst(1'b0); end
        default: begin u_cls = C_MD; u_fn = { 3'd0, d_rf[1:0] }; u_ra_v = 1'b1; u_ra = 4'd0; u_wr = 1'b1;       // MUL IMUL DIV IDIV
                       u_rd = 4'd0; u_wr2 = d_op[0]; u_rd2 = 4'd2; u_sz2 = osz; rm_srcb; end
    endcase
    8'hFE, 8'hFF: case(d_rf)
        3'd0, 3'd1: begin u_cls = C_ALU; u_fn = d_rf[0] ? A_DEC : A_INC; u_fw = 1'b1; rm_dst(1'b0); end
        3'd2: if(d_op[0]) begin                                 // CALL r/m (near, indirect)
            u_sz = ssz; u_msz = osz; u_cls = C_CALL; u_fn = 5'd1; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
            if(rm_reg) begin u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; end
            else begin
                // load the target first (T0), then push / jump
                u_last = d_k == 7'd1;
                if(d_k == 7'd0) begin u_cls = C_MOV; u_fn = 5'd0; u_sz = osz; u_msz = 2'd3; u_ra_v = 1'b0; u_rd = R_T0; ea; u_mem = M_LD; end
                else begin u_rb_v = 1'b1; u_rb = R_T0; end
            end
            if(u_cls == C_CALL) begin stk(32'd0 - obytes); u_mem = M_ST; end
        end
        3'd4: if(d_op[0]) begin u_cls = C_JMPR; u_sz = osz; rm_srcb; end                           // JMP r/m (near)
        3'd3, 3'd5: if(d_op[0] && ~rm_reg && pm_now) far_xfer(d_rf == 3'd3, 2'd1);
        else if(d_op[0] && ~rm_reg) begin                       // CALL / JMP far m: T0 <- [m]; T1 <- [m + n]; (push CS, IP); jump
            u_last = d_k == (d_rf == 3'd3 ? 7'd4 : 7'd2);
            if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; ea; u_mem = M_LD; end
            else if(d_k == 7'd1) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; ea; u_ds = UD_DOB; u_mem = M_LD; end
            else if(d_rf == 3'd3 && d_k == 7'd2) begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4;
                              u_wr = 1'b1; u_is = UI_1; stk(32'd0 - obytes); u_mem = M_ST; end
            else if(d_rf == 3'd3 && d_k == 7'd3) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4;
                              u_wr = 1'b1; u_immb = 1'b1; u_is = UI_NXT; stk(32'd0 - obytes); u_mem = M_ST; end
            else begin u_cls = C_JMPFR; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
        end
        3'd6: if(d_op[0]) begin                                 // PUSH r/m
            if(rm_reg) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                             u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; stk(32'd0 - obytes); u_mem = M_ST; end
            else begin
                u_last = d_k == 7'd1;
                if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = osz; u_rd = R_T0; u_wr = 1'b1; ea; u_mem = M_LD; end
                else begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                           u_rb_v = 1'b1; u_rb = R_T0; stk(32'd0 - obytes); u_mem = M_ST; end
            end
        end
        default: ;
    endcase
    // MOV
    8'h88, 8'h89: begin u_cls = C_MOV; u_rb_v = 1'b1; u_rb = { 1'b0, d_rf }; if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    8'h8A, 8'h8B: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = { 1'b0, d_rf }; rm_srcb; end
    8'hC6, 8'hC7: if(d_rf == 3'd0) begin u_cls = C_MOV; u_immb = 1'b1; if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    8'b1011????: begin u_cls = C_MOV; u_wr = 1'b1; u_immb = 1'b1; u_sz = d_op[3] ? osz : SZ8; u_rd = { 1'b0, d_op[2:0] }; end
    8'hA0, 8'hA1, 8'hA2, 8'hA3: begin                           // MOV acc, moffs / moffs, acc
        u_cls = C_MOV; u_am = AM_EA; u_ds = UD_DA; u_seg = d_segv ? d_seg : DS;
        if(d_op[1]) begin u_rb_v = 1'b1; u_rb = 4'd0; u_mem = M_ST; end else begin u_wr = 1'b1; u_rd = 4'd0; u_mem = M_LD; end
    end
    8'h8C: if(d_rf <= 3'd5) begin u_cls = C_RDS; u_sz = rm_reg ? osz : SZ16; u_fn = { 2'b00, d_rf };            // MOV r/m, sreg
        if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    8'h8E: if(d_rf != 3'd1 && d_rf <= 3'd5) begin             // MOV sreg, r/m (memory: T1 <- [m] first)
        u_sz = SZ16;
        if(rm_reg) begin u_cls = C_MOVS; u_fn = { 2'b00, d_rf }; u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; end
        else begin
            u_last = d_k == 7'd1;
            if(d_k == 7'd0) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T1; ea; u_mem = M_LD; end
            else begin u_cls = C_MOVS; u_fn = { 2'b00, d_rf }; u_rb_v = 1'b1; u_rb = R_T1; end
        end
    end
    8'h8D: if(~rm_reg) begin u_cls = C_LEA; u_wr = 1'b1; u_sz = osz; u_rd = { 1'b0, d_rf }; ea; end
    // XCHG: T0 <- a; a <- b; b <- T0 (90h = NOP); memory: T0 <- [m]; [m] <- r; r <- T0
    8'h86, 8'h87, 8'b10010???: if(d_op == 8'h90) u_cls = C_NOP;
    else begin
        u_cls = C_MOV; u_rb_v = 1'b1; u_last = d_k == 7'd2;
        if(d_op[7:3] == 5'b10010) u_sz = osz;
        case(d_k)
            7'd0: begin u_wr = 1'b1; u_rd = R_T0;
                  if(d_op[7:3] == 5'b10010) u_rb = 4'd0; else if(rm_reg) u_rb = { 1'b0, d_rm }; else begin u_rb_v = 1'b0; ea; u_mem = M_LD; end end
            7'd1: begin u_rb = { 1'b0, d_op[7:3] == 5'b10010 ? d_op[2:0] : d_rf };
                  if(d_op[7:3] == 5'b10010) begin u_wr = 1'b1; u_rd = 4'd0; end else if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end
                  else begin ea; u_mem = M_ST; end end
            default: begin u_wr = 1'b1; u_rd = { 1'b0, d_op[7:3] == 5'b10010 ? d_op[2:0] : d_rf }; u_rb = R_T0; end
        endcase
    end
    // stack
    8'b01010???: begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                       u_rb_v = 1'b1; u_rb = { 1'b0, d_op[2:0] }; stk(32'd0 - obytes); u_mem = M_ST; end
    8'h68, 8'h6A: begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                        u_immb = 1'b1; if(d_op == 8'h6A) u_is = UI_SIMM8; stk(32'd0 - obytes); u_mem = M_ST; end
    8'h06, 8'h0E, 8'h16, 8'h1E: begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4;
                        u_wr = 1'b1; u_is = UI_OP53; stk(32'd0 - obytes); u_mem = M_ST; end
    // POP r (one micro-op: rd <- [SS:ESP], ESP += size), POP sreg / r/m (T0 first)
    8'b01011???: begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = { 1'b0, d_op[2:0] }; u_ra_v = 1'b1; u_ra = 4'd4;
                       u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
    8'h07, 8'h17, 8'h1F, 8'h8F: if(d_op != 8'h8F || d_rf == 3'd0) begin
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
        else begin
            u_rb_v = 1'b1; u_rb = R_T0; u_sz = osz;
            if(d_op == 8'h8F) begin u_cls = C_MOV; if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
            else begin u_cls = C_MOVS; u_sz = SZ16; u_fn = { 2'b00, d_op[5:3] }; end
        end
    end
    8'h9C: begin u_cls = C_PUSH; u_fn = 5'd2; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;   // PUSHF
                 stk(32'd0 - obytes); u_mem = M_ST; end
    8'h9D: begin                                                // POPF: T0 <- pop; EFLAGS <- T0
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
        else begin u_cls = C_WRF; u_fn = cr0_pe ? (d_op32 ? 5'd10 : 5'd9) : (d_op32 ? 5'd2 : 5'd1); u_sz = osz; u_ra_v = 1'b1; u_ra = R_T0; end
    end
    8'h9E: begin u_cls = C_WRF; u_fn = 5'd0; u_sz = SZ8; u_ra_v = 1'b1; u_ra = 4'd4; end                       // SAHF
    8'h9F: begin u_cls = C_LAHF; u_sz = SZ8; u_wr = 1'b1; u_rd = 4'd4; end                                     // LAHF
    8'h60: begin                                                // PUSHA: T0 <- ESP; push EAX ECX EDX EBX T0 EBP ESI EDI
        u_last = d_k == 7'd8;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_rb_v = 1'b1; u_rb = 4'd4; end
        else begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                   u_rb_v = 1'b1; u_rb = d_k == 7'd5 ? R_T0 : { 1'b0, d_k[2:0] - 3'd1 }; stk(32'd0 - obytes); u_mem = M_ST; end
    end
    8'h61: begin                                                // POPA: EDI ESI EBP (skip) EBX EDX ECX EAX
        u_last = d_k == 7'd7;
        u_cls = C_POP; u_sz = osz; u_wr = d_k != 7'd3; u_rd = { 1'b0, 3'd7 - d_k[2:0] }; u_ra_v = 1'b1; u_ra = 4'd4;
        u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD;
    end
    8'hC9: begin                                                // LEAVE: ESP <- EBP; POP EBP
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = ssz; u_wr = 1'b1; u_rd = 4'd4; u_rb_v = 1'b1; u_rb = 4'd5; end
        else begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = 4'd5; u_ra_v = 1'b1; u_ra = 4'd4;
                   u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
    end
    8'hC8: begin                                                // ENTER imm16, L
        // 0 push EBP; 1 T1 <- ESP; per level i = 1..L-1: EBP -= n; T2 <- [SS:EBP]; push T2;
        // then (L > 0) push T1; EBP <- T1; ESP -= imm16
        u_last = d_k == en_last;
        if(d_k == 7'd0) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                              u_rb_v = 1'b1; u_rb = 4'd5; stk(32'd0 - obytes); u_mem = M_ST; end
        else if(d_k == 7'd1) begin u_cls = C_MOV; u_sz = ssz; u_wr = 1'b1; u_rd = R_T1; u_rb_v = 1'b1; u_rb = 4'd4; end
        else if(d_k < en_loop_end) case(en_ph)
            2'd0: begin u_cls = C_ADDNF; u_sz = ssz; u_ra_v = 1'b1; u_ra = 4'd5; u_rd = 4'd5; u_wr = 1'b1; u_immb = 1'b1; u_is = UI_NOB; end
            2'd1: begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T2; u_am = AM_EA; u_seg = SS; u_ea_b = 1'b1; u_ea_base = 3'd5;
                        u_ad32 = stack32; u_ds = UD_0; u_mem = M_LD; end
            default: begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                           u_rb_v = 1'b1; u_rb = R_T2; stk(32'd0 - obytes); u_mem = M_ST; end
        endcase
        else if(d_k == en_loop_end && en_lvl != 5'd0) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4;
                              u_wr = 1'b1; u_rb_v = 1'b1; u_rb = R_T1; stk(32'd0 - obytes); u_mem = M_ST; end
        else if(d_k == en_last - 7'd1) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = 4'd5; u_rb_v = 1'b1; u_rb = R_T1; end
        else begin u_cls = C_ADDNF; u_sz = ssz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1; u_immb = 1'b1;
                   u_is = UI_NIMM16; end
    end
    // CALL / RET / JMP
    8'hE8: begin u_cls = C_CALL; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1; u_ts = UT_J;
                 stk(32'd0 - obytes); u_mem = M_ST; end
    8'hC3, 8'hC2: begin                                         // RET [imm16]: T0 <- pop (ESP += imm too); jump T0
`ifdef C14_NO_RETFUSE
        u_last = d_k == 7'd1;
`else
        // (C14, #58) one micro-op: the POP is the jump too (POP fn 1): its loaded value is the target, checked against
        // the return stack's prediction as it moves into W - no second micro-op waiting on T0
        u_last = 1'b1; u_fn = 5'd1;
`endif
        if(d_k == 7'd0) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_C2; stk(32'd0); u_mem = M_LD; end
        else begin u_cls = C_JMPR; u_sz = osz; u_rb_v = 1'b1; u_rb = R_T0; end
    end
    // LOOPNE / LOOPE / LOOP / JCXZ (count register: CX / ECX by address size)
    8'hE0, 8'hE1, 8'hE2, 8'hE3: begin u_cls = C_LOOP; u_fn = { 3'd0, d_op[1:0] }; u_sz = d_ad32 ? SZ32 : SZ16;
        u_ra_v = 1'b1; u_ra = 4'd1; u_rd = 4'd1; u_wr = d_op != 8'hE3; u_ts = UT_J; end
    8'hD7: begin u_cls = C_MOV; u_sz = SZ8; u_wr = 1'b1; u_rd = 4'd0; u_mem = M_LD; u_am = AM_EA; u_ad32 = d_ad32;  // XLAT
                 u_ea_b = 1'b1; u_ea_base = 3'd3; u_xlat = 1'b1; u_ds = UD_0; u_seg = d_segv ? d_seg : DS; end
    // shifts / rotates: C0 C1 (imm8), D0 D1 (1), D2 D3 (CL)
    8'hC0, 8'hC1, 8'hD0, 8'hD1, 8'hD2, 8'hD3: begin
        u_cls = C_ALU; u_fn = d_rf == 3'd6 ? A_SHL : d_rf == 3'd7 ? A_SAR : A_ROL + { 2'b00, d_rf }; u_fw = 1'b1;
        u_cnt = d_op[7:4] == 4'hC ? 2'd1 : d_op[1] ? 2'd3 : 2'd2; rm_dst(1'b0);
    end
    // BCD: DAA DAS (AL), AAA AAS (AX), AAM AAD
    8'h27, 8'h2F: begin u_cls = C_ALU; u_fn = d_op[3] ? A_DAS : A_DAA; u_sz = SZ8; u_fw = 1'b1; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0; end
    8'h37, 8'h3F: begin u_cls = C_ALU; u_fn = d_op[3] ? A_AAS : A_AAA; u_sz = SZ16; u_fw = 1'b1; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0; end
    8'hD4: begin                                                // AAM: AH <- AL / imm, AL <- AL % imm; flags from AL
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_AAM; u_fn = 5'd2; u_sz = SZ8; u_ra_v = 1'b1; u_ra = 4'd0; u_immb = 1'b1;
                              u_is = UI_IMM8; u_wr = 1'b1; u_rd = 4'd0; end
        else begin u_cls = C_ALU; u_fn = A_OR; u_sz = SZ8; u_fw = 1'b1; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0; u_immb = 1'b1; u_is = UI_0; end
    end
    8'hD5: begin                                                // AAD: T0 <- AH * imm; AL <- AL + T0 (flags); AH <- 0
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MD; u_fn = 5'd4; u_sz = SZ8; u_ra_v = 1'b1; u_ra = 4'd4; u_immb = 1'b1;
                              u_is = UI_IMM8; u_wr = 1'b1; u_rd = R_T0; end
        else if(d_k == 7'd1) begin u_cls = C_ALU; u_fn = A_ADD; u_sz = SZ8; u_fw = 1'b1; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0;
                                   u_rb_v = 1'b1; u_rb = R_T0; end
        else begin u_cls = C_MOV; u_sz = SZ8; u_wr = 1'b1; u_rd = 4'd4; u_immb = 1'b1; u_is = UI_0; end
    end
    // IMUL r, r/m, imm
    8'h69, 8'h6B: begin u_cls = C_MD; u_fn = 5'd5; u_sz = osz; u_wr = 1'b1; u_rd = { 1'b0, d_rf }; u_immb = 1'b1;
                        if(d_op == 8'h6B) u_is = UI_SIMM8; rm_srca; end
    // BOUND r, m: T0 <- [m]; T1 <- [m + n]; check
    8'h62: if(~rm_reg) begin
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; ea; u_mem = M_LD; end
        else if(d_k == 7'd1) begin u_cls = C_MOV; u_sz = osz; u_wr = 1'b1; u_rd = R_T1; ea; u_ds = UD_DOB; u_mem = M_LD; end
        else begin u_cls = C_BOUND; u_sz = osz; u_ra_v = 1'b1; u_ra = { 1'b0, d_rf }; u_rb_v = 1'b1; u_rb = R_T0; end
    end
    8'b0111????: begin u_cls = C_JCC; u_fn = { 1'b0, d_op[3:0] }; u_ts = UT_J; end
    8'hEB, 8'hE9: begin u_cls = C_JMP; u_ts = UT_J; end
    8'hEA: if(pm_now) far_xfer(1'b0, 2'd0); else begin          // JMP far ptr: T1 <- selector; jump
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_immb = 1'b1; u_is = UI_IMM2; end
        else begin u_cls = C_JMPF; u_sz = osz; u_ts = UT_IMMOP; u_rb_v = 1'b1; u_rb = R_T1; end
    end
    // misc
    8'h98: begin u_cls = C_EXT; u_fn = 5'd0; u_sz = osz; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd0; end   // CBW / CWDE
    8'h99: begin u_cls = C_EXT; u_fn = 5'd1; u_sz = osz; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rd = 4'd2; end   // CWD / CDQ
    8'hF5, 8'hF8, 8'hF9, 8'hFA, 8'hFB, 8'hFC, 8'hFD: begin u_cls = C_FLAG; u_fn = { 1'b0, d_op[3:0] }; end
    8'hE4, 8'hE5: begin u_cls = C_IN; u_wr = 1'b1; u_rd = 4'd0; u_immb = 1'b1; u_is = UI_IMM8; end
    8'hEC, 8'hED: begin u_cls = C_IN; u_wr = 1'b1; u_rd = 4'd0; u_rb_v = 1'b1; u_rb = 4'd2; end
    8'hE6, 8'hE7: begin u_cls = C_OUT; u_ra_v = 1'b1; u_ra = 4'd0; u_is = UI_IMM8; u_immb = 1'b1; end
    8'hEE, 8'hEF: begin u_cls = C_OUT; u_ra_v = 1'b1; u_ra = 4'd0; u_rb_v = 1'b1; u_rb = 4'd2; end
    8'hF4: u_cls = C_HLT;
    8'b11011???: begin u_cls = C_ESC; u_fn = 5'd0; u_sz = osz; u_is = UI_MODRM;
                       if(~rm_reg) begin ea; u_mem = M_NONE;
`ifndef C4_NO_ESCLD
                           // (#56 phase 4) a single-dword operand (D8 / DA arithmetic, FLD m32, FILD m32) is loaded by A
                           // like any load; W starts the FPU with it (esc_pre) instead of reading it itself
                           if(d_op[2:0] == 3'd0 || d_op[2:0] == 3'd2 || ((d_op[2:0] == 3'd1 || d_op[2:0] == 3'd3) && d_rf == 3'd0)) begin
                               u_mem = M_LD; u_msz = SZ32; end
`endif
                       end end
    8'h9B: begin u_cls = C_ESC; u_fn = 5'd1; end
    8'hD6: begin u_cls = C_SALC; u_sz = SZ8; u_wr = 1'b1; u_rd = 4'd0; end
    // INT n / INT3 / INTO: raise the event at W (INTO only with OF), delivered by D's event micro-ops
    8'hCD: begin u_cls = C_INTO; u_fn = 5'd0; u_is = UI_IMM8; end
    8'hCC: begin u_cls = C_INTO; u_fn = 5'd0; u_is = UI_3; end
    8'hCE: begin u_cls = C_INTO; u_fn = 5'd1; u_is = UI_4; end
    // CALL far ptr: push CS; push IP; jump
    8'h9A: if(pm_now) far_xfer(1'b1, 2'd0); else begin
        u_last = d_k == 7'd3;
        if(d_k == 7'd0) begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                              u_is = UI_1; stk(32'd0 - obytes); u_mem = M_ST; end
        else if(d_k == 7'd1) begin u_cls = C_PUSH; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4; u_wr = 1'b1;
                              u_immb = 1'b1; u_is = UI_NXT; stk(32'd0 - obytes); u_mem = M_ST; end
        else if(d_k == 7'd2) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; u_immb = 1'b1; u_is = UI_IMM2; end
        else begin u_cls = C_JMPF; u_sz = osz; u_ts = UT_IMMOP; u_rb_v = 1'b1; u_rb = R_T1; end
    end
    // RETF [imm16]: T0 <- pop IP; T1 <- pop CS (+ imm); jump T1:T0
    // (protected mode: pm_ret - serialized micro-ops; D reads the popped CS in T1 to choose outer or not)
    8'hCB, 8'hCA: if(pm_now) pm_ret(1'b0); else begin
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
        else if(d_k == 7'd1) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T1; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_CA; stk(32'd0); u_mem = M_LD; end
        else begin u_cls = C_JMPFR; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
    end
    // IRET: pop IP, CS, FLAGS; FLAGS <- T2; jump T1:T0
    8'hCF: if(pm_now && f_nt && d_k == 7'd0) ts_start(2'd2); else if(d_v86r || (pm_now && d_k == 7'd3 && cpl == 2'd0 && t[4][17])) v86_ret; else if(pm_now) pm_ret(1'b1); else begin
        u_last = d_k == 7'd4;
        if(d_k <= 7'd2) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0 + { 2'd0, d_k[1:0] }; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
        else if(d_k == 7'd3) begin u_cls = C_WRF; u_fn = cr0_pe ? (d_op32 ? 5'd10 : 5'd9) : (d_op32 ? 5'd2 : 5'd1); u_sz = osz; u_ra_v = 1'b1; u_ra = R_T2; end
        else begin u_cls = C_JMPFR; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
    end
    // LES / LDS: T0 <- [m]; T1 <- [m + n]; seg <- T1; r <- T0
    8'hC4, 8'hC5: if(~rm_reg) lxs(d_op[0] ? DS : ES);
    // string instructions: [REP check] element micro-ops [REP end]
    8'hA4, 8'hA5, 8'hA6, 8'hA7, 8'hAA, 8'hAB, 8'hAC, 8'hAD, 8'hAE, 8'hAF, 8'h6C, 8'h6D, 8'h6E, 8'h6F: begin
        u_sz = bsz; u_msz = bsz;
        if(d_mvsb && d_mv4) begin u_sz = SZ32; u_msz = SZ32; end      // (C10) a dword run of REP MOVSB
        if(str_rep && d_kx == 7'd0) begin                       // REP with (E)CX = 0: done
            u_cls = C_REPCK; u_sz = d_ad32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd1;
        end
        else if(str_rep && d_kx == str_last) begin              // (E)CX -= 1; again (same EIP, no retire) or done
            u_cls = C_REPEND; u_sz = d_ad32 ? SZ32 : SZ16; u_ra_v = 1'b1; u_ra = 4'd1; u_rd = 4'd1; u_wr = 1'b1;
            u_fn = (str_cmp && d_repne) ? 5'd2 : str_cmp ? 5'd1 : 5'd0; u_ts = UT_EIP;
            if(d_mvsb && d_mv4) u_fn = 5'd4;                    // (C10) ECX -= 4
        end
        else case(str_op)
            // MOVS: T0 <- [seg:ESI], ESI +- n; [ES:EDI] <- T0, EDI +- n (C6: ESI steps with the load - the next
            // element's load does not wait for a separate step; a faulting store puts ESI back from si_ckpt)
            3'd0: case(str_e)
                7'd0: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; str_src; u_mem = M_LD; str_step(3'd6); end
                default: begin u_cls = C_MOV; u_rb_v = 1'b1; u_rb = R_T0; str_dst; u_mem = M_ST; str_step(3'd7); u_sirb = 1'b1; end
            endcase
            // CMPS: T0 <- [seg:ESI]; T1 <- [ES:EDI]; CMP T0, T1; ESI +- n; EDI +- n
            3'd1: case(str_e)
                7'd0: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; str_src; u_mem = M_LD; end
                7'd1: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T1; str_dst; u_mem = M_LD; end
                7'd2: begin u_cls = C_ALU; u_fn = A_CMP; u_fw = 1'b1; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
                7'd3: str_adv(3'd6);
                default: str_adv(3'd7);
            endcase
            // STOS: [ES:EDI] <- acc, EDI +- n
            3'd2: begin u_cls = C_MOV; u_rb_v = 1'b1; u_rb = 4'd0; str_dst; u_mem = M_ST; str_step(3'd7); end
            // LODS: acc <- [seg:ESI], ESI +- n
            3'd3: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = 4'd0; str_src; u_mem = M_LD; str_step(3'd6); end
            // SCAS: T0 <- [ES:EDI]; CMP acc, T0; EDI +- n
            3'd4: case(str_e)
                7'd0: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; str_dst; u_mem = M_LD; end
                7'd1: begin u_cls = C_ALU; u_fn = A_CMP; u_fw = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rb_v = 1'b1; u_rb = R_T0; end
                default: str_adv(3'd7);
            endcase
            // INS: T0 <- IN [DX]; [ES:EDI] <- T0; EDI +- n
            3'd5: case(str_e)
                7'd0: begin u_cls = C_IN; u_wr = 1'b1; u_rd = R_T0; u_rb_v = 1'b1; u_rb = 4'd2; end
                7'd1: begin u_cls = C_MOV; u_rb_v = 1'b1; u_rb = R_T0; str_dst; u_mem = M_ST; end
                default: str_adv(3'd7);
            endcase
            // OUTS: T0 <- [seg:ESI]; OUT [DX], T0; ESI +- n
            default: case(str_e)
                7'd0: begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; str_src; u_mem = M_LD; end
                7'd1: begin u_cls = C_OUT; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = 4'd2; end
                default: str_adv(3'd6);
            endcase
        endcase
        u_last = d_kx == str_last;
    end
    default: ;
    endcase
    else casez(d_op)
    8'b1000????: begin u_cls = C_JCC; u_fn = { 1'b0, d_op[3:0] }; u_ts = UT_J; end
    8'b1001????: begin u_cls = C_SETCC; u_fn = { 1'b0, d_op[3:0] }; u_sz = SZ8;                  // SETcc r/m8
        if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    8'hB6, 8'hB7, 8'hBE, 8'hBF: begin                           // MOVZX / MOVSX: fn = { sign, word source }
        u_cls = C_XT; u_fn = { 3'd0, d_op[3], d_op[0] }; u_sz = osz; u_msz = d_op[0] ? SZ16 : SZ8; u_wr = 1'b1; u_rd = { 1'b0, d_rf };
        rm_srcb;
    end
    8'hA0, 8'hA8: begin u_cls = C_PUSH; u_fn = 5'd1; u_sz = ssz; u_msz = osz; u_ra_v = 1'b1; u_ra = 4'd4; u_rd = 4'd4;   // PUSH FS / GS
                        u_wr = 1'b1; u_is = UI_54; stk(32'd0 - obytes); u_mem = M_ST; end
    // SLDT / STR r/m (group 6 /0 /1)
    8'h00: if(pm_now && d_rf <= 3'd1) begin u_cls = C_RDSYS; u_fn = { 4'd0, d_rf[0] }; u_sz = rm_reg ? osz : SZ16;
                       if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    else if(pm_now && (d_rf == 3'd4 || d_rf == 3'd5)) larx;   // VERR / VERW r/m16
    // LLDT / LTR r/m16 (group 6 /2 /3): T1 <- selector; T2:T3 <- its GDT descriptor (no automatic fault); check, load
    else if(pm_now && (d_rf == 3'd2 || d_rf == 3'd3)) begin
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; rm_srcb; end
        else if(d_k == 7'd1) begin u_cls = C_DLD; u_fn = 5'd8; u_rb_v = 1'b1; u_rb = R_T1; u_wr = 1'b1; u_rd = R_T2; u_sz = SZ32;
                                   u_wr2 = 1'b1; u_rd2 = R_T3; u_sz2 = SZ32; u_am = AM_DESC; u_ds = UD_0; u_mem = M_LD; end
        else begin u_cls = C_SYSW; u_fn = { 2'b00, d_rf }; u_ra_v = 1'b1; u_ra = R_T2; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8;
                   u_rb_v = 1'b1; u_rb = R_T1; end
    end
    8'h02, 8'h03: if(pm_now) larx;                             // LAR / LSL r, r/m16
    8'h01: if(d_rf == 3'd4) begin u_cls = C_RDSYS; u_fn = 5'd4; u_sz = rm_reg ? osz : SZ16;           // SMSW r/m
                       if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    else if(d_rf == 3'd6) begin                                 // LMSW r/m16: T1 <- source; CR0 low bits (PE: set only)
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T1; rm_srcb; end
        else begin u_cls = C_SYSW; u_fn = 5'd6; u_rb_v = 1'b1; u_rb = R_T1; u_sz = SZ16; end
    end
    else if(~rm_reg && d_rf <= 3'd1) begin                      // SGDT / SIDT m: limit, then base (24-bit with 16-bit size)
        u_last = d_k == 7'd1; u_cls = C_RDSYS; ea; u_mem = M_ST;
        if(d_k == 7'd0) begin u_fn = { 3'd0, 1'b0, d_rf[0] } | 5'd8; u_sz = SZ16; end
        else begin u_fn = { 3'd0, 1'b1, d_rf[0] } | 5'd8; u_sz = SZ32; u_ds = UD_D2; end
    end
    else if(~rm_reg && d_rf == 3'd7) begin u_cls = C_INVLPG; ea; end                      // INVLPG m
    else if(~rm_reg && (d_rf == 3'd2 || d_rf == 3'd3)) begin       // LGDT / LIDT: T0 <- limit; T1 <- base
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T0; ea; u_mem = M_LD; end
        else if(d_k == 7'd1) begin u_cls = C_MOV; u_sz = SZ32; u_wr = 1'b1; u_rd = R_T1; ea; u_ds = UD_D2; u_mem = M_LD; end
        else begin u_cls = C_LGDT; u_fn = { 4'd0, d_rf[0] }; u_sz = osz; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = R_T1; end
    end
    8'h20: begin u_cls = C_RDCR; u_fn = { 2'b00, d_rf }; u_sz = SZ32; u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end      // MOV r32, CRn
    8'h22: begin u_cls = C_WRCR; u_fn = { 2'b00, d_rf }; u_sz = SZ32; u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; end    // MOV CRn, r32
    8'h06: begin u_cls = C_WRCR; u_fn = 5'd8; end                                                                  // CLTS
    8'h08, 8'h09: u_cls = C_NOP;                              // INVD / WBINVD (CPL 0: #GP below): no-ops (write-through L1: nothing to write back;
                                                              //  DMA-written data cached before is not dropped - docs/CPU_DIFFERENCES.md P3)
    8'h21: begin u_cls = C_RDCR; u_fn = { 2'b10, d_rf }; u_sz = SZ32; u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end      // MOV r32, DRn
    8'h23: begin u_cls = C_WRCR; u_fn = { 2'b10, d_rf }; u_sz = SZ32; u_rb_v = 1'b1; u_rb = { 1'b0, d_rm }; end    // MOV DRn, r32
    8'hA2: begin u_cls = C_CPUID; u_last = d_k == 7'd3; u_fn = { 3'd0, d_k[1:0] }; u_sz = SZ32; u_ra_v = 1'b1; u_ra = 4'd0; u_wr = 1'b1;
                 u_rd = d_k == 7'd0 ? 4'd3 : d_k == 7'd1 ? 4'd1 : d_k == 7'd2 ? 4'd2 : 4'd0; end      // EBX ECX EDX, then EAX
    8'hB2, 8'hB4, 8'hB5: if(~rm_reg) lxs(d_op == 8'hB2 ? SS : d_op == 8'hB4 ? FS : GS);
    8'hAF: begin u_cls = C_MD; u_fn = 5'd5; u_sz = osz; u_wr = 1'b1; u_rd = { 1'b0, d_rf }; u_ra_v = 1'b1; u_ra = { 1'b0, d_rf }; rm_srcb; end   // IMUL r, r/m
    8'hA4, 8'hA5, 8'hAC, 8'hAD: begin u_cls = C_ALU; u_fn = d_op[3] ? A_SHRD : A_SHLD; u_sz = osz; u_fw = 1'b1;     // SHLD / SHRD
        u_rb_v = 1'b1; u_rb = { 1'b0, d_rf }; u_cnt = d_op[0] ? 2'd3 : 2'd1; rm_dst(1'b0); end
    8'hA3, 8'hAB, 8'hB3, 8'hBB: begin u_cls = C_ALU; u_fn = A_BT + { 3'd0, d_op[4:3] }; u_sz = osz; u_fw = 1'b1;    // BT BTS BTR BTC r/m, r
        u_rb_v = 1'b1; u_rb = { 1'b0, d_rf }; u_bto = ~rm_reg; if(d_op == 8'hA3) rm_srca; else rm_dst(1'b0); end
    8'hBA: if(d_rf[2]) begin u_cls = C_ALU; u_fn = A_BT + { 3'd0, d_rf[1:0] }; u_sz = osz; u_fw = 1'b1;               // BT* r/m, imm8
        u_immb = 1'b1; u_is = UI_IMM8; if(d_rf == 3'd4) rm_srca; else rm_dst(1'b0); end
    8'hBC, 8'hBD: begin u_cls = C_ALU; u_fn = d_op[0] ? A_BSR : A_BSF; u_sz = osz; u_fw = 1'b1; u_wr = 1'b1;        // BSF / BSR
        u_ra_v = 1'b1; u_ra = { 1'b0, d_rf }; u_rd = { 1'b0, d_rf }; rm_srcb; end
    8'b11001???: begin u_cls = C_ALU; u_fn = A_BSWAP; u_sz = SZ32; u_wr = 1'b1; u_ra_v = 1'b1; u_ra = { 1'b0, d_op[2:0] }; u_rd = u_ra; end
    8'hC0, 8'hC1: begin u_cls = C_ALU; u_fn = A_ADD; u_fw = 1'b1; u_rb_v = 1'b1; u_rb = { 1'b0, d_rf };                // XADD
        u_wr2 = 1'b1; u_rd2 = { 1'b0, d_rf }; u_sz2 = bsz; rm_dst(1'b0); end
    8'hB0, 8'hB1: begin                                         // CMPXCHG r/m, r: T0 <- dest; CMP acc, T0; exchange
        u_last = d_k == 7'd2;
        if(d_k == 7'd0) begin u_cls = C_MOV; u_wr = 1'b1; u_rd = R_T0; rm_srcb; end
        else if(d_k == 7'd1) begin u_cls = C_ALU; u_fn = A_CMP; u_fw = 1'b1; u_ra_v = 1'b1; u_ra = 4'd0; u_rb_v = 1'b1; u_rb = R_T0; end
        else begin u_cls = C_CMPX; u_ra_v = 1'b1; u_ra = R_T0; u_rb_v = 1'b1; u_rb = { 1'b0, d_rf }; u_wr2 = 1'b1; u_rd2 = 4'd0; u_sz2 = bsz;
                   if(rm_reg) begin u_wr = 1'b1; u_rd = { 1'b0, d_rm }; end else begin ea; u_mem = M_ST; end end
    end
    8'hA1, 8'hA9: begin                                         // POP FS / GS
        u_last = d_k == 7'd1;
        if(d_k == 7'd0) begin u_cls = C_POP; u_sz = osz; u_wr = 1'b1; u_rd = R_T0; u_ra_v = 1'b1; u_ra = 4'd4;
                              u_wr2 = 1'b1; u_rd2 = 4'd4; u_is = UI_0; stk(32'd0); u_mem = M_LD; end
        else begin u_cls = C_MOVS; u_sz = SZ16; u_fn = d_op[3] ? 5'd5 : 5'd4; u_rb_v = 1'b1; u_rb = R_T0; end
    end
    default: ;
    endcase
    if(u_msz == 2'd3) u_msz = u_sz;
    if(d_lock && ~lock_ok && ~ev_pend) begin u_cls = C_BAD; u_last = 1'b1; u_mem = M_NONE; end     // LOCK not allowed here: #UD
    // I/O permission bitmap: T6 <- [TSS + 66h]; T6 += port / 8 (limit check); T7 <- [TSS + T6]; check the bits
    if(io_need && d_k < 7'd4) begin
        u_last = 1'b0; u_mem = M_NONE; u_wr = 1'b0; u_wr2 = 1'b0; u_ra_v = 1'b0; u_rb_v = 1'b0; u_immb = 1'b0; u_am = AM_EA; u_ea_i = 1'b0;
        u_sz = (d_op[7:4] == 4'h6) ? bsz : bsz;            // (the access size: byte / word / dword)
        case(d_k[1:0])
            2'd0: begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T6; u_am = AM_LIN; u_ds = UD_TR66; u_mem = M_LD; end
            2'd1, 2'd3: begin u_cls = C_IOCHK; u_fn = { 2'd0, bsz, d_k[1] }; u_sz = SZ32; u_ra_v = 1'b1; u_ra = d_k[1] ? R_T7 : R_T6;   // (fn[2:1]: the access size)
                        if(d_op[3]) begin u_rb_v = 1'b1; u_rb = 4'd2; end else begin u_immb = 1'b1; u_is = UI_IMM8; end
                        if(d_op[7:4] == 4'h6) begin u_immb = 1'b0; u_rb_v = 1'b1; u_rb = 4'd2; end        // INS / OUTS: DX
                        if(~d_k[1]) begin u_wr = 1'b1; u_rd = R_T6; end end
            default: begin u_cls = C_MOV; u_sz = SZ16; u_wr = 1'b1; u_rd = R_T7; u_am = AM_LIN; u_ea_i = 1'b1; u_ds = UD_TR; u_mem = M_LD; end
        endcase
    end
    // CPL 0 only: HLT, CLTS, INVD, WBINVD, MOV CR, LGDT LIDT LMSW INVLPG, LLDT LTR; protected mode: CLI / STI need CPL <= IOPL -> #GP(0)
    if(~ev_pend && d_k == 7'd0 && ~d_sub && cr0_pe && u_cls != C_BAD &&
       ((cpl != 2'd0 && ((~d_2b && d_op == 8'hF4) ||
                         (d_2b && (d_op == 8'h06 || d_op == 8'h08 || d_op == 8'h09 || d_op == 8'h20 || d_op == 8'h22 || d_op == 8'h21 || d_op == 8'h23 ||
                                   (d_op == 8'h01 && (d_rf == 3'd2 || d_rf == 3'd3 || d_rf == 3'd6 || d_rf == 3'd7)) ||
                                   (d_op == 8'h00 && (d_rf == 3'd2 || d_rf == 3'd3)))))) ||
        (~f_vm && cpl > f_iopl && ~d_2b && (d_op == 8'hFA || d_op == 8'hFB)) ||
        (f_vm && f_iopl != 2'd3 && ~d_2b && (d_op == 8'hFA || d_op == 8'hFB || d_op == 8'h9C || d_op == 8'h9D || d_op == 8'hCD || d_op == 8'hCF)))) begin
        u_cls = C_GPF; u_last = 1'b1; u_mem = M_NONE; u_wr = 1'b0; u_wr2 = 1'b0; u_split = 1'b0;
    end
    if(pm_now && ~ev_pend && (u_cls == C_MOVS || u_cls == C_JMPF || u_cls == C_JMPFR) && ~d_pmret) begin
        // fn: [2:0] the segment, [3] target EIP from T0 (else u_tgt), [4] a far transfer (CS)
        u_fn = (u_cls == C_MOVS) ? { 2'b00, u_fn[2:0] } : { 1'b1, u_cls == C_JMPFR, CS };
        if(~d_sub) begin                                     // T2:T3 <- the descriptor of the selector in B
            u_cls = C_DLD; u_last = 1'b0; u_ra_v = 1'b0; u_split = 1'b1; u_wr = 1'b1; u_rd = R_T2; u_wr2 = 1'b1; u_rd2 = R_T3; u_sz2 = SZ32;
            u_am = AM_DESC; u_ds = UD_0; u_mem = M_LD;
        end
        else begin                                           // check, write the register, set the accessed bit
            u_cls = C_SEGW; u_ra_v = 1'b1; u_ra = R_T2; u_wr = 1'b0; u_wr2 = 1'b0; u_am = AM_DESC; u_ds = UD_5; u_mem = M_ST; u_msz = SZ8;
        end
    end
end
// (T59) the displacement sources' sums, each from registers only, so the micro-op decode's late source number (u_ds)
// picks a finished value: was one shared adder after the select (ev_vm -> micro-op decode -> u_ds -> adder -> a_disp,
// the worst path at 58.8 MHz, -1.0 ns)
wire        tss32 = tr_d[43];                                // a 32-bit TSS (type 9 / B)
