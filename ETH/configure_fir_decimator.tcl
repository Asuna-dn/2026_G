set script_dir [file dirname [file normalize [info script]]]
set project_file [file join $script_dir ETH.xpr]
set source_coe [file normalize [file join $script_dir .. matlab generated fir_130m_decim16_q18.coe]]
set fir_parent [file normalize [file join $script_dir ETH.srcs sources_1 ip fir_decim_16]]
set local_coe [file join $fir_parent fir_130m_decim16_q18.coe]

if {![file exists $project_file]} {
    error "Missing project: $project_file"
}
if {![file exists $source_coe]} {
    error "Missing MATLAB coefficient file: $source_coe"
}

open_project $project_file
if {[get_property PART [current_project]] ne "xc7a35tfgg484-2"} {
    error "Unexpected FPGA part: [get_property PART [current_project]]"
}

# Reconfigure the existing clocking wizard while preserving its module name.
set adc_clock_ip [get_ips -quiet clk_adc_100M]
if {[llength $adc_clock_ip] != 1} {
    error "Expected exactly one clk_adc_100M IP"
}
set_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {130.000} $adc_clock_ip
generate_target all $adc_clock_ip

# Keep a project-local copy of the exact coefficients imported by the IP.
file mkdir $fir_parent
file copy -force $source_coe $local_coe

set fir_ip [get_ips -quiet fir_decim_16]
if {[llength $fir_ip] == 0} {
    create_ip -name fir_compiler -vendor xilinx.com -library ip -version 7.2 \
        -module_name fir_decim_16 -dir $fir_parent
    set fir_ip [get_ips fir_decim_16]
} elseif {[llength $fir_ip] != 1} {
    error "Expected at most one fir_decim_16 IP"
}

set_property -dict [list \
    CONFIG.ACLK_INTF.FREQ_HZ {130000000} \
    CONFIG.CoefficientSource {COE_File} \
    CONFIG.Coefficient_File $local_coe \
    CONFIG.Filter_Type {Decimation} \
    CONFIG.Rate_Change_Type {Integer} \
    CONFIG.Decimation_Rate {16} \
    CONFIG.RateSpecification {Input_Sample_Period} \
    CONFIG.SamplePeriod {1} \
    CONFIG.Coefficient_Sign {Signed} \
    CONFIG.Quantization {Integer_Coefficients} \
    CONFIG.Coefficient_Width {18} \
    CONFIG.Coefficient_Fractional_Bits {0} \
    CONFIG.Coefficient_Structure {Symmetric} \
    CONFIG.Data_Sign {Signed} \
    CONFIG.Data_Width {16} \
    CONFIG.Data_Fractional_Bits {0} \
    CONFIG.Output_Rounding_Mode {Full_Precision} \
    CONFIG.Filter_Architecture {Systolic_Multiply_Accumulate} \
    CONFIG.Optimization_Goal {Area} \
    CONFIG.Coefficient_Reload {false} \
    CONFIG.Number_Channels {1} \
    CONFIG.S_DATA_Has_FIFO {false} \
    CONFIG.Has_ARESETn {true} \
    CONFIG.Has_ACLKEN {false} \
    CONFIG.M_DATA_Has_TREADY {false} \
    CONFIG.DATA_Has_TLAST {Not_Required} \
] $fir_ip

generate_target all $fir_ip

foreach rtl_name {adc_fir_decimator.v fir_q17_to_int16.v} {
    set rtl_file [file normalize [file join $script_dir ETH.srcs sources_1 new $rtl_name]]
    if {![file exists $rtl_file]} {
        error "Missing FIR integration RTL: $rtl_file"
    }
    if {[llength [get_files -quiet $rtl_file]] == 0} {
        add_files -fileset sources_1 -norecurse $rtl_file
    }
}
update_compile_order -fileset sources_1

puts "FIR_SETUP_BEGIN"
foreach property_name {
    CONFIG.Filter_Type CONFIG.Decimation_Rate CONFIG.CoefficientSource
    CONFIG.Coefficient_File CONFIG.Coefficient_Width
    CONFIG.Coefficient_Structure CONFIG.Data_Width
    CONFIG.Output_Rounding_Mode CONFIG.Output_Width
    CONFIG.Filter_Architecture CONFIG.Optimization_Goal
    CONFIG.RateSpecification CONFIG.SamplePeriod CONFIG.ACLK_INTF.FREQ_HZ
} {
    puts "$property_name=[get_property $property_name $fir_ip]"
}
puts "ADC_CLOCK_REQUESTED_MHZ=[get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $adc_clock_ip]"
puts "FIR_IP_FILE=[get_property IP_FILE $fir_ip]"
puts "FIR_SETUP_END"

close_project
