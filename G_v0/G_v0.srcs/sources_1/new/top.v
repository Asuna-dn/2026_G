`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/07/29 12:08:50
// Design Name: 
// Module Name: top
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module top(
    input sys_clk,
    input sys_rst_n,

    input [15:0] ADC_data,
    output ADC_clk

    );

wire clk_100m;

clk_wiz_0 clk_wiz_0
(
    // Clock out ports
    .clk_100m(clk_100m),     // output clk_100m
   // Clock in ports
    .clk_in1(sys_clk)      // input clk_in1
);

assign ADC_clk = clk_100m;



ila_0 ila_0 (
	.clk(clk_100m), // input wire clk


	.probe0(ADC_data) // input wire [15:0] probe0
);
endmodule
