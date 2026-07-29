# Configure all IP needed by the Ethernet + ADC design, without launching
# synthesis. This is intentionally separate from build_eth.tcl so IP settings
# can be reviewed before the expensive implementation run.
set script_dir [file dirname [file normalize [info script]]]
set workspace  [file normalize [file join $script_dir ..]]
set adc_ip_dir [file join $workspace ETH ETH.srcs sources_1 ip clk_adc_100M]

# An in-memory project avoids colliding with an ETH.xpr that is currently open
# in the Vivado GUI. build_eth.tcl adds the generated XCI and RTL later.
create_project -in_memory -part xc7a35tfgg484-2

set adc_xci [file join $adc_ip_dir clk_adc_100M clk_adc_100M.xci]
if {[file exists $adc_xci]} {
    read_ip $adc_xci
}
if {[llength [get_ips -quiet clk_adc_100M]] == 0} {
    file mkdir $adc_ip_dir
    create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 \
        -module_name clk_adc_100M -dir $adc_ip_dir
}

# Match G_v0: 50 MHz board clock in, 100 MHz ADC clock out. Reset and locked
# are exposed so capture cannot start before the MMCM is stable.
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ {50.000} \
    CONFIG.NUM_OUT_CLKS {1} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {100.000} \
    CONFIG.RESET_TYPE {ACTIVE_HIGH}] [get_ips clk_adc_100M]

generate_target all [get_ips clk_adc_100M]
export_ip_user_files -of_objects [get_ips clk_adc_100M] -no_script -sync -force -quiet
puts "ADC_IP=[get_property IP_FILE [get_ips clk_adc_100M]]"
puts "IP_CONFIGURATION_COMPLETE=1"
exit
