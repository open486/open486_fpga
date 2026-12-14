// i2s_tx.v test: a receiver model on MCLK / LRCK / SCLK / SDIN (standard I2S, as the CS4344 reads it) checks the
// framing and the samples that crossed from the system clock (jittered, unrelated to MCLK).
//
//   iverilog -g2005 -o tb.vvp sim/i2s/tb_i2s_tx.v hw/rtl/port/i2s_tx.v && vvp -n tb.vvp
//   parameters (iverilog -P tb_i2s_tx.X=...): SYS_PS (system clock period, ps), MCLK_PS, MCLK_FS, BITS
//
// The pcm inputs step through a known sequence (distinct values per channel, both signs, full scale), each held
// for STEP_FR frames. Checks:
//   - framing: MCLK / LRCK = MCLK_FS, 64 SCLK per frame, LRCK changes only together with an SCLK falling edge,
//     SCLK 50 % (DIV / 2 MCLK high)
//   - per word: the bit after the LRCK edge (the I2S delay bit) is 0, then BITS bits MSB first, zeros to bit 31
//   - LRCK low = left: words received during LRCK low equal the left sequence
//   - a word received >= SETTLE_FR frames after a step = the step's value exactly (value << (BITS - 16));
//     earlier ones lie between the previous and the new value (the box average in between), and at least one per
//     step strictly between (a point sample instead of the average fails)
//   - every step seen exactly on both channels (no value lost or stuck in the crossing)
`timescale 1ps/1ps
module tb_i2s_tx;
parameter SYS_PS   = 11111;                     // 90 MHz
parameter MCLK_PS  = 81510;                     // 12.2685 MHz (mmcm_v 1104.17 MHz / 90)
parameter MCLK_FS  = 256;
parameter BITS     = 24;
parameter JITTER   = 1;                         // random +-25 % on each system clock half period
localparam STEP_FR = 8, SETTLE_FR = 3, NSTEP = 12;
localparam DIV = MCLK_FS / 64;

reg clk = 0, mclk = 0;
integer seed = 7;
always begin
    if (JITTER) #((SYS_PS / 2) + ($random(seed) % (SYS_PS / 8))) clk = ~clk;
    else #(SYS_PS / 2) clk = ~clk;
end
always #(MCLK_PS / 2) mclk = ~mclk;

reg  signed [15:0] pcm_l = 0, pcm_r = 0;
wire lrck, sclk, sdin;
i2s_tx #(.MCLK_FS(MCLK_FS), .BITS(BITS)) dut (.clk(clk), .pcm_l(pcm_l), .pcm_r(pcm_r),
    .mclk(mclk), .lrck(lrck), .sclk(sclk), .sdin(sdin));

// the known sequence
function signed [15:0] seq_l(input integer i);
    case (i)
    0: seq_l = 16'sd0;      1: seq_l = 16'sd4660;   2: seq_l = -16'sd22136;  3: seq_l = 16'sd32767;
    4: seq_l = -16'sd32767; 5: seq_l = 16'sd1;      6: seq_l = -16'sd1;      7: seq_l = 16'sd12000;
    8: seq_l = -16'sd32768; 9: seq_l = 16'sd21845;  10: seq_l = -16'sd256;   default: seq_l = 16'sd300;
    endcase
endfunction
function signed [15:0] seq_r(input integer i);
    case (i)
    0: seq_r = 16'sd0;      1: seq_r = -16'sd4661;  2: seq_r = 16'sd22137;   3: seq_r = -16'sd32768;
    4: seq_r = 16'sd32766;  5: seq_r = -16'sd2;     6: seq_r = 16'sd2;       7: seq_r = -16'sd12000;
    8: seq_r = 16'sd32767;  9: seq_r = -16'sd21846; 10: seq_r = 16'sd255;    default: seq_r = -16'sd301;
    endcase
endfunction

integer errors = 0;
task fail(input [8*64-1:0] what); begin
    errors = errors + 1;
    if (errors <= 20) $display("FAIL t=%0t: %0s", $time, what);
end endtask

// ---------------------------------------------------------------- framing checks (on MCLK)
integer mc = 0, mc_lr = -1, sc_n = 0, sclk_hi = 0;
reg lrck_d = 0, sclk_d = 0;
integer frames = 0;
always @(posedge mclk) begin
    #1;                                         // (after the module's registers update)
    mc = mc + 1;
    if (sclk) sclk_hi = sclk_hi + 1;
    if (sclk && !sclk_d) sc_n = sc_n + 1;
    if (!sclk && sclk_d && sclk_hi != DIV / 2) fail("SCLK high time");
    if (!sclk && sclk_d) sclk_hi = 0;
    if (lrck != lrck_d) begin
        if (!(sclk_d && !sclk)) fail("LRCK edge without an SCLK falling edge");
        if (!lrck) begin                        // a frame starts (left)
            if (mc_lr >= 0) begin
                if (mc - mc_lr != MCLK_FS) fail("MCLK / LRCK ratio");
                if (sc_n != 64) fail("SCLK per frame");
            end
            mc_lr = mc; sc_n = 0; frames = frames + 1;
        end
    end
    lrck_d = lrck; sclk_d = sclk;
end

// ---------------------------------------------------------------- the stimulus: step through the sequence
integer step = 0, step_frame = 0;
always @(posedge clk) begin
    if (frames - step_frame >= STEP_FR && step < NSTEP - 1) begin
        step <= step + 1; step_frame <= frames;
        pcm_l <= seq_l(step + 1); pcm_r <= seq_r(step + 1);
    end
end

// ---------------------------------------------------------------- the receiver (samples on SCLK rising)
reg         rx_lr = 0, rx_lr_d = 0;
integer     k = 99;                             // bit within the slot (0 = delay bit)
reg  [31:0] slot = 0;
integer     seen_l [0:NSTEP-1];
integer     seen_r [0:NSTEP-1];
integer     words = 0, mixed = 0, i;
initial for (i = 0; i < NSTEP; i = i + 1) begin seen_l[i] = 0; seen_r[i] = 0; end

function signed [31:0] scaled(input signed [15:0] v);   // the value as the word carries it
    scaled = v <<< (BITS - 16);
endfunction

task check_word(input ch, input [31:0] s);
    reg signed [31:0] got, want, prev;
    integer st, age;
    begin
        words = words + 1;
        got = $signed(s[31:32-BITS]);           // bits 1..BITS of the slot (s[31] = bit 1)
        if (BITS < 31 && s[31-BITS:0] != 0) fail("padding bits not zero");
        st = step; age = frames - step_frame;
        want = scaled(ch ? seq_r(st) : seq_l(st));
        prev = scaled(ch ? seq_r(st > 0 ? st - 1 : 0) : seq_l(st > 0 ? st - 1 : 0));
        if (age >= SETTLE_FR) begin
            if (got !== want) begin
                fail(ch ? "right word" : "left word");
                if (errors <= 20) $display("     ch %0d step %0d: got %0d want %0d", ch, st, got, want);
            end else if (ch) seen_r[st] = seen_r[st] + 1;
            else seen_l[st] = seen_l[st] + 1;
        end else if (got != prev && got != want && ((got > prev && got < want) || (got < prev && got > want))) begin
            mixed = mixed + 1;                  // a mean across the step (the box filter at work)
        end else if (!((got >= prev && got <= want) || (got <= prev && got >= want))) begin
            fail(ch ? "right word in a step" : "left word in a step");
            if (errors <= 20) $display("     ch %0d step %0d: got %0d not between %0d and %0d", ch, st, got, prev, want);
        end
    end
endtask

always @(posedge sclk) begin
    rx_lr = lrck;
    if (rx_lr != rx_lr_d) begin                 // first bit of a slot: the delay bit
        if (k != 99 && k != 32) fail("slot length");
        if (k == 32) check_word(rx_lr_d, slot);
        k = 1;
        if (sdin !== 1'b0) fail("delay bit not zero");
    end else if (k != 99) begin
        if (k >= 1 && k <= 31) slot[32 - k] = sdin;     // bit 1 -> slot[31] (MSB first)
        k = k + 1;
    end
    rx_lr_d = rx_lr;
end

initial begin
    wait (step == NSTEP - 1 && frames - step_frame >= STEP_FR);
    for (i = 0; i < NSTEP; i = i + 1)
        if (seen_l[i] < STEP_FR - SETTLE_FR - 1 || seen_r[i] < STEP_FR - SETTLE_FR - 1) begin
            fail("a step not seen exactly");
            $display("     step %0d: left %0d right %0d exact words", i, seen_l[i], seen_r[i]);
        end
    if (words < 2 * NSTEP * STEP_FR - 4) fail("too few words");
    if (mixed < NSTEP) fail("too few words averaged across a step (no box filter?)");
    if (errors == 0) $display("PASS i2s_tx: %0d words (%0d averaged across a step), %0d frames (sys %0d ps, MCLK %0d ps, %0dx, %0d bits)",
                              words, mixed, frames, SYS_PS, MCLK_PS, MCLK_FS, BITS);
    else $display("FAILED i2s_tx: %0d errors", errors);
    $finish;
end
initial begin #20000000000; $display("FAILED i2s_tx: timeout"); $finish; end
endmodule
