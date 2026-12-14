// Simulation-only stand-ins for the Xilinx primitives litedram_core.v instantiates (memlat: LiteDRAM's controller under
// simulation). Only the controller's timing matters here: the PHY's read path is a fixed delay line in fabric logic
// (rddata_en -> rddata_valid), so the SERDES / delays / pads carry no data (the read data is replaced from a shadow
// memory in litedram_sim_model). The PLL passes its input clock to the sys (CLKOUT1) and iodelay (CLKOUT0) outputs.
module BUFG(input I, output O); assign O = I; endmodule
module IDELAYCTRL(input REFCLK, input RST, output RDY); assign RDY = 1'b1; endmodule
module OSERDESE2 #(parameter DATA_RATE_OQ = "DDR", parameter DATA_RATE_TQ = "DDR", parameter DATA_WIDTH = 4,
    parameter SERDES_MODE = "MASTER", parameter TRISTATE_WIDTH = 4)
    (input CLK, CLKDIV, D1, D2, D3, D4, D5, D6, D7, D8, OCE, RST, T1, TCE, output OFB, OQ, TQ);
    assign OFB = 1'b0; assign OQ = 1'b0; assign TQ = 1'b1;
endmodule
module ISERDESE2 #(parameter DATA_RATE = "DDR", parameter DATA_WIDTH = 4, parameter INTERFACE_TYPE = "MEMORY",
    parameter IOBDELAY = "NONE", parameter NUM_CE = 2, parameter SERDES_MODE = "MASTER")
    (input BITSLIP, CE1, CLK, CLKB, CLKDIV, DDLY, RST, output Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8);
    assign {Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8} = 8'd0;
endmodule
module IDELAYE2 #(parameter CINVCTRL_SEL = "FALSE", parameter DELAY_SRC = "IDATAIN", parameter HIGH_PERFORMANCE_MODE = "FALSE",
    parameter IDELAY_TYPE = "FIXED", parameter IDELAY_VALUE = 0, parameter PIPE_SEL = "FALSE",
    parameter real REFCLK_FREQUENCY = 200.0, parameter SIGNAL_PATTERN = "DATA")
    (input C, CE, IDATAIN, INC, LD, LDPIPEEN, output DATAOUT);
    assign DATAOUT = IDATAIN;
endmodule
module IOBUF(input I, input T, output O, inout IO); assign O = 1'b0; endmodule
module IOBUFDS(input I, input T, output O, inout IO, inout IOB); assign O = 1'b0; endmodule
module OBUFDS(input I, output O, output OB); assign O = I; assign OB = ~I; endmodule
module FDPE #(parameter INIT = 1'b1) (input C, CE, D, PRE, output reg Q);
    initial Q = INIT;
    always @(posedge C or posedge PRE) if (PRE) Q <= 1'b1; else if (CE) Q <= D;
endmodule
module PLLE2_ADV #(parameter CLKFBOUT_MULT = 5, parameter real CLKIN1_PERIOD = 10.0,
    parameter CLKOUT0_DIVIDE = 1, parameter real CLKOUT0_PHASE = 0.0, parameter CLKOUT1_DIVIDE = 1, parameter real CLKOUT1_PHASE = 0.0,
    parameter CLKOUT2_DIVIDE = 1, parameter real CLKOUT2_PHASE = 0.0, parameter CLKOUT3_DIVIDE = 1, parameter real CLKOUT3_PHASE = 0.0,
    parameter DIVCLK_DIVIDE = 1, parameter real REF_JITTER1 = 0.01, parameter STARTUP_WAIT = "FALSE")
    (input CLKFBIN, CLKIN1, PWRDWN, RST, output CLKFBOUT, CLKOUT0, CLKOUT1, CLKOUT2, CLKOUT3, output reg LOCKED);
    assign CLKFBOUT = 1'b0;
    assign CLKOUT0 = CLKIN1;                    // (iodelay: only a reset counter runs on it)
    assign CLKOUT1 = CLKIN1;                    // sys_clk = the 100 MHz input
    assign CLKOUT2 = 1'b0;                      // sys4x / sys4x_dqs: SERDES only
    assign CLKOUT3 = 1'b0;
    integer n = 0;
    initial LOCKED = 1'b0;
    always @(posedge CLKIN1 or posedge RST)
        if (RST) begin n <= 0; LOCKED <= 1'b0; end
        else if (n < 16) n <= n + 1;
        else LOCKED <= 1'b1;
endmodule
module FDCE #(parameter INIT = 1'b0) (input C, CE, D, CLR, output reg Q);
    initial Q = INIT;
    always @(posedge C or posedge CLR) if (CLR) Q <= 1'b0; else if (CE) Q <= D;
endmodule
