#!/bin/bash
# The disc menu's tests against mutants of the RTL: each line below changes one thing (sed on a copy); the test that
# covers it must FAIL. Prints "caught" / "MISSED" per mutant.   mutants.sh [hotkey|menu|overlay|drive|flash]
cd "$(dirname "$0")"; R=../../hw/rtl/port; B=build/mut; mkdir -p $B
run() {   # kind name file sed-expression
    local kind=$1 name=$2 f=$3 e=$4 out
    sed -e "$e" $R/$f > $B/$name.v
    if cmp -s $R/$f $B/$name.v; then echo "$kind $name: the sed did not apply"; return; fi
    case $kind in
    hotkey|menu|overlay) out=$(./run.sh $kind $B/$name.v) ;;
    drive) out=$(../ide_sd/run_atapi.sh "$PWD/$B/$name.v") ;;
    flash) iverilog -g2012 -o $B/$name.vvp ../flash_nv/tb_flash_nv.v $B/$name.v ../common/spi_flash_model.v &&
           out=$(vvp -n $B/$name.vvp | grep -E "^(PASS|FAIL)") ;;
    esac
    if echo "$out" | grep -q "PASS"; then echo "MISSED $kind $name"; else echo "caught $kind $name"; fi
}
want=${1:-all}
if [ $want = all -o $want = hotkey ]; then
run hotkey no_breaks      kbd_hotkey.v "s/if (held\[op_i\[2:0\]\]) begin/if (1'b0) begin/"
run hotkey keys_leak      kbd_hotkey.v "s/^                if (open) begin$/                if (1'b0) begin/"
run hotkey no_pause       kbd_hotkey.v "s/end else if (in_data == 8'hE1) begin/end else if (1'b0) begin/"
run hotkey close_leaks    kbd_hotkey.v "s/open <= 1'b0; sw_pend <= 1'b1;/open <= 1'b0; sw_pend <= 1'b0;/"
run hotkey no_alt_needed  kbd_hotkey.v "s/ctrl && alt) begin/ctrl) begin/"
fi
if [ $want = all -o $want = menu ]; then
run menu grey_choosable   cd_menu.v "s/item_ok = i == 8'd0 || okv\[i - 8'd1\];/item_ok = 1'b1;/"
run menu scan_past_empty  cd_menu.v "s/if (!drv_ok || t_q == 32'd0) ph <= 3'd6;/if (!drv_ok) ph <= 3'd6;/"
run menu letter_case      cd_menu.v "s/if (lower(t_q\[7:0\]) == letter/if (t_q[7:0] == letter/"
run menu record_same_disc cd_menu.v "s/if (sel != loaded) begin/if (1'b1) begin/"
run menu crc_bit_order    cd_menu.v "s/dw\[{ bi\[4:3\], ~bi\[2:0\] }\]/dw[bi]/"
run menu no_fallback      cd_menu.v "s/else if (dn \&\& t == n) begin dn <= 1'b0; fb <= 1'b1; t <= t - 8'd1; end/else if (dn \&\& t == n) st <= S_WAIT;/"
run menu load_when_off    cd_menu.v "s/if (drv_ok) begin$/if (1'b1) begin/"
run menu long_flag_lost   cd_menu.v "s/lngv\[s\[DB-1:0\]\] <= t_q\[25\];/lngv[s[DB-1:0]] <= 1'b0;/"
run menu name_32_cols     cd_menu.v "s/c <= 7'd66) ch = item/c <= 7'd34) ch = item/"
run menu crc_bytes_32_63  cd_menu.v "s/t_a <= { ld_idx\[DB-1:0\], 2'b00, w }/t_a <= { ld_idx[DB-1:0], 2'b01, w }/"
fi
if [ $want = all -o $want = drive ]; then
run drive menu_ignored    ide_sd.v "s/if (mn_ld \&\& cd_on \&\& cd_tv \&\& ld == 3'd0) begin/if (1'b0) begin/"
run drive tv_not_cleared  ide_sd.v "s/if (x_we || t_we) cd_tv <= 1'b0;//"
run drive no_removal_evt  ide_sd.v "s/            if (m_present) m_evt <= 2'd3;$/            ;/"
run drive old_offsets     ide_sd.v "s/ld_idx <= cp_wd\[8 +: DB\]; ld_w <= 5'd16;/ld_idx <= cp_wd[8 +: DB]; ld_w <= 5'd8;/"
fi
if [ $want = all -o $want = flash ]; then
run flash before_lock     flash_nv.v "s/if (h_pend \&\& dead \&\& st == IDLE/if (h_pend \&\& st == IDLE/"
run flash no_slot_limit   flash_nv.v "s/h_slot < 8'd254/1'b1/"
run flash seq_stuck       flash_nv.v "s/h_seq <= h_seq + 16'd1;/h_seq <= h_seq;/"
run flash crc_wrong       flash_nv.v "s/h_crc <= 16'hFFFF;/h_crc <= 16'h0000;/"
fi
if [ $want = all -o $want = overlay ]; then
run overlay not_centred   osd_overlay.v "s/bx  <= wid > BW ? (wid - BW) >> 1 : 11'd0;/bx  <= 11'd0;/"
run overlay drawn_closed  osd_overlay.v "s/v1 <= bl0 \&\& show_s\[1\];/v1 <= bl0;/"
run overlay sync_early    osd_overlay.v "s/hs_o <= hs_d\[3\];/hs_o <= hs_d[2];/"
run overlay bit_order     osd_overlay.v "s/f_q\[3'd7 - bit4\]/f_q[bit4]/"
run overlay text_320      osd_overlay.v "s/tx2  <= tx < 11'd576/tx2  <= tx < 11'd320/"
fi
