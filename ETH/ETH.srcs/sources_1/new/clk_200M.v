`timescale 1ns / 1ps

// 50 MHz board clock to 200 MHz IDELAYCTRL reference clock.
module clk_200M (
    input  wire clk_in1,
    input  wire reset,
    output wire clk_out1,
    output wire locked
);
    wire clkfb;
    wire clkmmcm;

    MMCME2_BASE #(
        .BANDWIDTH("OPTIMIZED"),
        .CLKFBOUT_MULT_F(16.0),
        .CLKIN1_PERIOD(20.0),
        .CLKOUT0_DIVIDE_F(4.0),
        .DIVCLK_DIVIDE(1),
        .STARTUP_WAIT("FALSE")
    ) u_mmcm (
        .CLKIN1   (clk_in1),
        .RST      (reset),
        .CLKFBIN  (clkfb),
        .CLKFBOUT (clkfb),
        .CLKOUT0  (clkmmcm),
        .LOCKED   (locked),
        .PWRDWN   (1'b0)
    );

    BUFG u_bufg (
        .I(clkmmcm),
        .O(clk_out1)
    );
endmodule
