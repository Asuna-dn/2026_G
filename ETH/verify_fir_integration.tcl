set script_dir [file dirname [file normalize [info script]]]
set project_file [file join $script_dir ETH.xpr]

open_project $project_file

set source_set [get_filesets sources_1]
set top_name [get_property TOP $source_set]
if {$top_name ne "ethernet_test_top"} {
    error "Unexpected synthesis top: $top_name"
}

foreach required_name {
    adc_fir_decimator.v
    fir_q17_to_int16.v
    fir_decim_16.xci
} {
    if {[llength [get_files -quiet *$required_name]] != 1} {
        error "Expected exactly one project file matching $required_name"
    }
}

set fir_ip [get_ips fir_decim_16]
set adc_clock_ip [get_ips clk_adc_100M]
if {[get_property CONFIG.Filter_Type $fir_ip] ne "Decimation" ||
        [get_property CONFIG.Decimation_Rate $fir_ip] != 16 ||
        [get_property CONFIG.SamplePeriod $fir_ip] != 1} {
    error "FIR rate configuration is not decimation-by-16 at one input per clock"
}
if {[get_property CONFIG.S_DATA_Has_FIFO $fir_ip]} {
    error "FIR input FIFO must remain disabled for an unthrottled ADC stream"
}
if {[get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $adc_clock_ip] ne "130.000"} {
    error "ADC Clocking Wizard is not configured for 130.000 MHz"
}

puts "FIR_VERIFY_BEGIN"
puts "TOP=$top_name"
puts "PART=[get_property PART [current_project]]"
puts "ADC_CLOCK_REQUESTED_MHZ=[get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $adc_clock_ip]"
puts "FIR_DECIMATION=[get_property CONFIG.Decimation_Rate $fir_ip]"
puts "FIR_OUTPUT_WIDTH=[get_property CONFIG.Output_Width $fir_ip]"
puts "FIR_INPUT_FIFO=[get_property CONFIG.S_DATA_Has_FIFO $fir_ip]"
report_ip_status

if {[llength [info commands check_syntax]] == 1} {
    check_syntax -fileset $source_set
    puts "HDL_SYNTAX_CHECK=PASS"
} else {
    puts "HDL_SYNTAX_CHECK=UNAVAILABLE"
}
puts "FIR_VERIFY_END"

close_project
