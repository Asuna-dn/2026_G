-- Copyright 1986-2022 Xilinx, Inc. All Rights Reserved.
-- --------------------------------------------------------------------------------
-- Tool Version: Vivado v.2022.2 (win64) Build 3671981 Fri Oct 14 05:00:03 MDT 2022
-- Date        : Thu Jul 30 00:09:49 2026
-- Host        : Kirito running 64-bit major release  (build 9200)
-- Command     : write_vhdl -force -mode synth_stub
--               q:/working/2.0_FPGA_Project/5.final/2026_G/ETH/ETH.srcs/sources_1/ip/clk_adc_100M/clk_adc_100M/clk_adc_100M_stub.vhdl
-- Design      : clk_adc_100M
-- Purpose     : Stub declaration of top-level module interface
-- Device      : xc7a35tfgg484-2
-- --------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity clk_adc_100M is
  Port ( 
    clk_out1 : out STD_LOGIC;
    reset : in STD_LOGIC;
    locked : out STD_LOGIC;
    clk_in1 : in STD_LOGIC
  );

end clk_adc_100M;

architecture stub of clk_adc_100M is
attribute syn_black_box : boolean;
attribute black_box_pad_pin : string;
attribute syn_black_box of stub : architecture is true;
attribute black_box_pad_pin of stub : architecture is "clk_out1,reset,locked,clk_in1";
begin
end;
