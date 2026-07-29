# Run this script from the Tcl Console of the already-open ETH.xpr:
#   source Q:/working/2.0_FPGA_Project/5.final/2026_G/vivado/register_adc_ip_in_open_project.tcl

set workspace [file normalize Q:/working/2.0_FPGA_Project/5.final/2026_G]
set adc_rtl [file join $workspace ETH ETH.srcs sources_1 new adc_pingpong_bram.v]
set adc_xci [file join $workspace ETH ETH.srcs sources_1 ip clk_adc_100M clk_adc_100M clk_adc_100M.xci]
set adc_cdc_xdc [file join $workspace ETH ETH.srcs constrs_1 new adc_cdc.xdc]

if {[current_project -quiet] eq ""} {
    error "No Vivado project is open. Open ETH/ETH.xpr first."
}
if {![file exists $adc_rtl]} {
    error "Missing ADC RTL: $adc_rtl"
}
if {![file exists $adc_xci]} {
    error "Missing ADC clock IP: $adc_xci"
}
if {![file exists $adc_cdc_xdc]} {
    error "Missing ADC CDC constraint: $adc_cdc_xdc"
}

if {[llength [get_files -quiet $adc_rtl]] == 0} {
    add_files -fileset sources_1 -norecurse $adc_rtl
}
if {[llength [get_files -quiet $adc_xci]] == 0} {
    add_files -fileset sources_1 -norecurse $adc_xci
}
if {[llength [get_files -quiet $adc_cdc_xdc]] == 0} {
    add_files -fileset constrs_1 -norecurse $adc_cdc_xdc
}
set_property USED_IN_SYNTHESIS false [get_files $adc_cdc_xdc]
set_property USED_IN_IMPLEMENTATION true [get_files $adc_cdc_xdc]
set_property PROCESSING_ORDER LATE [get_files $adc_cdc_xdc]

generate_target all [get_ips clk_adc_100M]
export_ip_user_files -of_objects [get_ips clk_adc_100M] -no_script -sync -force -quiet
set_property top ethernet_test_top [get_filesets sources_1]
update_compile_order -fileset sources_1
reset_run synth_1

puts "ADC_IP_REGISTERED=[expr {[llength [get_ips clk_adc_100M]] == 1}]"
puts "ADC_RTL_REGISTERED=[expr {[llength [get_files $adc_rtl]] == 1}]"
puts "ADC_XCI=[get_property IP_FILE [get_ips clk_adc_100M]]"
puts "TOP=[get_property top [get_filesets sources_1]]"
puts "Registration complete. Refresh Hierarchy, then Run Synthesis can be started."
