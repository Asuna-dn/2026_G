# Non-project Vivado build: does not use the .xpr run queue, so it can build
# while the project is open in the Vivado GUI.
set script_dir [file dirname [file normalize [info script]]]
set workspace  [file normalize [file join $script_dir ..]]
set eth_dir    [file join $workspace ETH]
set src_dir    [file join $eth_dir ETH.srcs sources_1 new]
set xdc_file   [file join $eth_dir ETH.srcs constrs_1 new ethernet_test.xdc]
set clk_xci    [file join $eth_dir ETH.srcs sources_1 ip clk_200M clk_200M clk_200M.xci]
set adc_clk_xci [file join $eth_dir ETH.srcs sources_1 ip clk_adc_100M clk_adc_100M clk_adc_100M.xci]
set ila_xci    [file join $eth_dir ETH.srcs sources_1 ip ila_0 ila_0.xci]
set build_dir  [file join $eth_dir tcl_build]
set report_dir [file join $build_dir reports]
set xpm_memory [file normalize [file join $::env(XILINX_VIVADO) data ip xpm xpm_memory hdl xpm_memory.sv]]

file mkdir $report_dir
set_part xc7a35tfgg484-2

set rtl_files [concat \
    [glob -nocomplain [file join $src_dir *.v]] \
    [glob -nocomplain [file join $src_dir mac *.v]] \
    [glob -nocomplain [file join $src_dir mac rx *.v]] \
    [glob -nocomplain [file join $src_dir mac tx *.v]]]
if {[llength $rtl_files] == 0} {
    error "No RTL files found below $src_dir"
}
if {![file exists $xpm_memory]} {
    error "Vivado XPM memory library is missing: $xpm_memory"
}
if {![file exists $clk_xci]} {
    error "Clocking Wizard XCI is missing: $clk_xci. Run build_eth.tcl once to create it."
}
if {![file exists $adc_clk_xci]} {
    error "ADC Clocking Wizard XCI is missing: $adc_clk_xci. Run configure_eth_ips.tcl first."
}
if {![file exists $ila_xci]} {
    error "ILA XCI is missing: $ila_xci"
}

read_verilog -sv -library xpm $xpm_memory
read_verilog $rtl_files
read_ip $clk_xci
read_ip $adc_clk_xci
read_ip $ila_xci
generate_target all [get_ips clk_200M]
synth_ip [get_ips clk_200M]
generate_target all [get_ips clk_adc_100M]
synth_ip [get_ips clk_adc_100M]
generate_target all [get_ips ila_0]
synth_ip [get_ips ila_0]
read_xdc $xdc_file

synth_design -top ethernet_test_top -part xc7a35tfgg484-2

# Generated clocks are available only after top-level elaboration. Applying
# this here avoids false CDC timing violations and pre-synthesis XDC warnings.
set rgmii_clock [get_clocks -quiet rgmii_rx_clk]
set adc_clock   [get_clocks -quiet clk_out1_clk_adc_100M]
if {[llength $rgmii_clock] != 1 || [llength $adc_clock] != 1} {
    error "Expected RGMII and ADC generated clocks were not found after synthesis"
}
set_clock_groups -asynchronous -group $rgmii_clock -group $adc_clock

write_checkpoint -force [file join $build_dir post_synth.dcp]
report_utilization -file [file join $report_dir utilization_synth.rpt]
report_timing_summary -file [file join $report_dir timing_synth.rpt]

opt_design
place_design
phys_opt_design
write_checkpoint -force [file join $build_dir post_place.dcp]
report_utilization -file [file join $report_dir utilization_place.rpt]
report_timing_summary -file [file join $report_dir timing_place.rpt]

route_design
write_checkpoint -force [file join $build_dir post_route.dcp]
report_timing_summary -file [file join $report_dir timing_route.rpt]
report_drc -file [file join $report_dir drc_route.rpt]
report_route_status -file [file join $report_dir route_status.rpt]

set bit_file [file join $build_dir ethernet_test_top.bit]
write_bitstream -force $bit_file
puts "BITSTREAM=$bit_file"
exit
