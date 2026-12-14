// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The CD-ROM menu's hotkey (docs/IDE_SD.md "CD-ROM drive", "The disc menu"): a filter on the keyboard's scan code set 2
// byte stream, between the keyboard sources (usb_keyboard, the UART_KBD debug bytes) and the PC's keyboard (ps2_device).
// Every byte passes unchanged until Ctrl + Alt + Scroll Lock: that Scroll Lock make (7E, no prefix) is not passed on;
// instead the filter sends the PC the break codes of the modifier keys it has seen pressed and not released (Ctrl,
// Alt, Shift, GUI, left and right), so the PC is left with nothing held, and gives the keyboard to the menu (`open`):
// from then on every byte is swallowed and each key make goes to the menu (kev / kcode = { E0 prefix, code }; breaks
// are not reported; the keyboard's own typematic repeats are). `close` (from the menu, after the key that closed it)
// hands the keyboard back; that key's further makes (its typematic) and its break are swallowed too, until it is
// released, so the PC never sees half of it.
// The filter holds an E0 / F0 prefix until the byte after it (a key's whole code is passed or swallowed at once); a
// Pause sequence (E1 ... 77) passes through undecoded, so its 14 is not taken for Ctrl.
module kbd_hotkey (
    input               clk,
    input               rst_n,

    input               in_valid,               // set 2 bytes from the keyboard(s)
    input       [7:0]   in_data,
    output              in_ready,

    output              out_valid,              // ... to the PC's keyboard (ps2_device)
    output      [7:0]   out_data,
    input               out_ready,

    output reg          open,                   // the menu has the keyboard
    input               close,                  // the menu is done (a pulse, right after the event of its last key)
    output reg          kev,                    // a key make while open (a pulse)
    output reg  [8:0]   kcode                   // ... { E0, code }
);

// modifiers: 0 LCtrl 14, 1 RCtrl E0 14, 2 LShift 12, 3 RShift 59, 4 LAlt 11, 5 RAlt E0 11, 6 LGUI E0 1F, 7 RGUI E0 27
function [8:0] mod_code(input [2:0] i);
    case (i)
    3'd0: mod_code = 9'h014; 3'd1: mod_code = 9'h114; 3'd2: mod_code = 9'h012; 3'd3: mod_code = 9'h059;
    3'd4: mod_code = 9'h011; 3'd5: mod_code = 9'h111; 3'd6: mod_code = 9'h11F; default: mod_code = 9'h127;
    endcase
endfunction

reg  [7:0]  held;                               // the PC's view: modifiers pressed and not released
reg         pe0, pf0, pe1;                      // prefixes seen (E0, F0), inside a Pause sequence (E1 ... 77)
reg  [23:0] em;                                 // bytes to send, the next in bits 7-0
reg  [1:0]  em_n;
reg         opening;                            // sending the modifiers' breaks (op_i: the next one)
reg  [3:0]  op_i;
reg         sw_pend;                            // the menu's last key: swallowed until its break
reg  [8:0]  sw_key;

assign in_ready  = em_n == 2'd0 && !opening;
assign out_valid = em_n != 2'd0;
assign out_data  = em[7:0];

wire        acc   = in_valid && in_ready;
wire [8:0]  key   = { pe0, in_data };
wire [8:0]  op_code = mod_code(op_i[2:0]);
wire        ctrl  = held[0] || held[1];
wire        alt   = held[4] || held[5];
integer     i;

always @(posedge clk) begin
    kev <= 1'b0;
    if (!rst_n) begin
        held <= 8'd0; pe0 <= 1'b0; pf0 <= 1'b0; pe1 <= 1'b0; em_n <= 2'd0; opening <= 1'b0; op_i <= 4'd0;
        open <= 1'b0; sw_pend <= 1'b0; sw_key <= 9'd0; kcode <= 9'd0;
    end else begin
        if (out_valid && out_ready) begin em <= { 8'd0, em[23:8] }; em_n <= em_n - 2'd1; end
        if (close && open) begin open <= 1'b0; sw_pend <= 1'b1; sw_key <= kcode; end
        if (opening && em_n == 2'd0) begin              // one modifier's break at a time
            if (op_i[3]) opening <= 1'b0;
            else begin
                if (held[op_i[2:0]]) begin
                    em   <= op_code[8] ? { op_code[7:0], 8'hF0, 8'hE0 } : { 8'd0, op_code[7:0], 8'hF0 };
                    em_n <= op_code[8] ? 2'd3 : 2'd2;
                end
                held[op_i[2:0]] <= 1'b0;
                op_i <= op_i + 4'd1;
            end
        end
        if (acc) begin
            if (pe1) begin                              // Pause: passed (or swallowed) as it comes
                if (!open) begin em <= { 16'd0, in_data }; em_n <= 2'd1; end
                if (in_data == 8'h77) pe1 <= 1'b0;
            end else if (in_data == 8'hE1) begin
                pe1 <= 1'b1;
                if (!open) begin em <= { 16'd0, in_data }; em_n <= 2'd1; end
            end else if (in_data == 8'hE0) pe0 <= 1'b1;
            else if (in_data == 8'hF0) pf0 <= 1'b1;
            else begin                                  // a key's code: { pe0, in_data }, a break if pf0
                pe0 <= 1'b0; pf0 <= 1'b0;
                if (open) begin
                    if (!pf0) begin kev <= 1'b1; kcode <= key; end
                end else if (sw_pend && key == sw_key) begin
                    if (pf0) sw_pend <= 1'b0;           // released: done (its makes meanwhile: typematic, swallowed)
                end else if (!pf0 && key == 9'h07E && ctrl && alt) begin
                    open <= 1'b1; opening <= 1'b1; op_i <= 4'd0;
                end else begin
                    case ({ pe0, pf0 })
                    2'b00: begin em <= { 16'd0, in_data };                em_n <= 2'd1; end
                    2'b01: begin em <= { 8'd0, in_data, 8'hF0 };          em_n <= 2'd2; end
                    2'b10: begin em <= { 8'd0, in_data, 8'hE0 };          em_n <= 2'd2; end
                    default: begin em <= { in_data, 8'hF0, 8'hE0 };       em_n <= 2'd3; end
                    endcase
                    for (i = 0; i < 8; i = i + 1)
                        if (key == mod_code(i[2:0])) held[i] <= !pf0;
                end
            end
        end
    end
end

endmodule
