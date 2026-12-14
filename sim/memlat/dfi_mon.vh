// dfi_mon.vh (memlat): included inside a module that has `ui_clk` and a litedram_sim_model instance path in the
// macro LITE (e.g. `define LITE mig). Watches LiteDRAM's DFI commands (all 4 phases) and keeps each bank's open row;
// classifies each native-port command at acceptance: row hit / bank closed / row conflict.
`define DFI(p, s) `LITE.core.main_a7ddrphy_dfi_p``p``_``s
reg  [13:0] dm_row [0:7];
reg  [7:0]  dm_open = 8'd0;
integer dm_act = 0, dm_pre = 0, dm_prea = 0, dm_ref = 0, dm_rd = 0, dm_wr = 0;
task dm_cmd(input cs_n, input ras_n, input cas_n, input we_n, input [2:0] ba, input [13:0] a);
    if (!cs_n) case ({ ras_n, cas_n, we_n })
        3'b011: begin dm_act = dm_act + 1; dm_open[ba] = 1'b1; dm_row[ba] = a; end
        3'b010: if (a[10]) begin dm_prea = dm_prea + 1; dm_open = 8'd0; end
                else begin dm_pre = dm_pre + 1; dm_open[ba] = 1'b0; end
        3'b001: dm_ref = dm_ref + 1;
        3'b101: dm_rd = dm_rd + 1;
        3'b100: dm_wr = dm_wr + 1;
        default: ;
    endcase
endtask
always @(posedge ui_clk) begin
    dm_cmd(`DFI(0,cs_n), `DFI(0,ras_n), `DFI(0,cas_n), `DFI(0,we_n), `DFI(0,bank), `DFI(0,address));
    dm_cmd(`DFI(1,cs_n), `DFI(1,ras_n), `DFI(1,cas_n), `DFI(1,we_n), `DFI(1,bank), `DFI(1,address));
    dm_cmd(`DFI(2,cs_n), `DFI(2,ras_n), `DFI(2,cas_n), `DFI(2,we_n), `DFI(2,bank), `DFI(2,address));
    dm_cmd(`DFI(3,cs_n), `DFI(3,ras_n), `DFI(3,cas_n), `DFI(3,we_n), `DFI(3,bank), `DFI(3,address));
end
// native line address -> bank / row (LiteDRAM ROW_BANK_COL: 7 column-burst bits, 3 bank bits, 14 row bits)
function [1:0] dm_class(input [23:0] line_in);  // 0 hit, 1 closed, 2 conflict
    reg [23:0] line;
    begin
`ifndef NO_BANKXOR
    line = { line_in[23:10], line_in[9:7] ^ line_in[12:10] ^ line_in[18:16], line_in[6:0] };
`else
    line = line_in;
`endif
    if (!dm_open[line[9:7]]) dm_class = 2'd1;
    else if (dm_row[line[9:7]] == line[23:10]) dm_class = 2'd0;
    else dm_class = 2'd2;
    end
endfunction
