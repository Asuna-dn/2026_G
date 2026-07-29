# Build the Ethernet project reproducibly from Vivado Tcl.
# Run from Vivado Tcl shell or Windows Command Prompt:
#   vivado -mode batch -source Q:/working/2.0_FPGA_Project/5.final/2026_G/vivado/build_eth.tcl

set script_dir [file dirname [file normalize [info script]]]
set workspace  [file normalize [file join $script_dir ..]]
set project    [file join $workspace ETH ETH.xpr]
set ip_dir     [file join $workspace ETH ETH.srcs sources_1 ip clk_200M]
set adc_ip_dir [file join $workspace ETH ETH.srcs sources_1 ip clk_adc_100M]
set adc_rtl    [file join $workspace ETH ETH.srcs sources_1 new adc_pingpong_bram.v]
set adc_cdc_xdc [file join $workspace ETH ETH.srcs constrs_1 new adc_cdc.xdc]

open_project $project

if {[llength [get_files -quiet $adc_rtl]] == 0} {
    add_files -norecurse $adc_rtl
}
if {[llength [get_files -quiet $adc_cdc_xdc]] == 0} {
    add_files -fileset constrs_1 -norecurse $adc_cdc_xdc
}
set_property USED_IN_SYNTHESIS false [get_files $adc_cdc_xdc]
set_property USED_IN_IMPLEMENTATION true [get_files $adc_cdc_xdc]
set_property PROCESSING_ORDER LATE [get_files $adc_cdc_xdc]

# Older GUI sessions may retain the deleted handwritten clock module.
set stale_clock_rtl [get_files -quiet [file join $workspace ETH ETH.srcs sources_1 new clk_200M.v]]
if {[llength $stale_clock_rtl] > 0} {
    remove_files $stale_clock_rtl
}
file mkdir $ip_dir

# Ensure the configured XCI is part of the open project.  A previous GUI or
# batch session may have generated the IP on disk without adding it to ETH.xpr.
set clk_xci [file join $ip_dir clk_200M.xci]
if {[llength [get_ips -quiet clk_200M]] == 0 && [file exists $clk_xci]} {
    add_files -norecurse $clk_xci
    update_compile_order -fileset sources_1
}

# Create a 50 MHz -> 200 MHz Clocking Wizard when no configured XCI exists.
# The generated wrapper retains the clk_in1/reset/clk_out1/locked interface
# used by ethernet_test_top.v.
if {[llength [get_ips -quiet clk_200M]] == 0} {
    create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 \
        -module_name clk_200M -dir $ip_dir
    set_property -dict [list \
        CONFIG.PRIM_IN_FREQ {50.000} \
        CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {200.000} \
        CONFIG.RESET_TYPE {ACTIVE_HIGH}] [get_ips clk_200M]
}

if {[llength [get_ips -quiet clk_200M]] == 0} {
    error "Clocking Wizard clk_200M was not added to the project"
}

generate_target all [get_ips clk_200M]
export_ip_user_files -of_objects [get_ips clk_200M] -no_script -sync -force -quiet

set adc_xci [file join $adc_ip_dir clk_adc_100M clk_adc_100M.xci]
if {[llength [get_ips -quiet clk_adc_100M]] == 0 && [file exists $adc_xci]} {
    add_files -norecurse $adc_xci
}
if {[llength [get_ips -quiet clk_adc_100M]] == 0} {
    error "ADC clock IP is missing. Run vivado/configure_eth_ips.tcl and review it before building."
}
generate_target all [get_ips clk_adc_100M]
export_ip_user_files -of_objects [get_ips clk_adc_100M] -no_script -sync -force -quiet
if {[llength [get_ips -quiet ila_0]] == 1} {
    generate_target all [get_ips ila_0]
    export_ip_user_files -of_objects [get_ips ila_0] -no_script -sync -force -quiet
}
update_compile_order -fileset sources_1

reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
set synth_status [get_property STATUS [get_runs synth_1]]
puts "SYNTH_STATUS=$synth_status"
if {$synth_status ne "synth_design Complete!"} {
    error "Synthesis failed. See ETH/ETH.runs/synth_1/runme.log"
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set impl_status [get_property STATUS [get_runs impl_1]]
puts "IMPL_STATUS=$impl_status"
if {$impl_status ne "write_bitstream Complete!"} {
    error "Implementation failed. See ETH/ETH.runs/impl_1/runme.log"
}

puts "BITSTREAM=[file join $workspace ETH ETH.runs impl_1 ethernet_test_top.bit]"
close_project
