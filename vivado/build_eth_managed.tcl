# Managed project build used when ETH.xpr is already open in the GUI.
# It supports debug cores (ILA/dbg_hub), unlike the lean non-project flow.
set script_dir [file dirname [file normalize [info script]]]
set workspace  [file normalize [file join $script_dir ..]]
set eth_dir    [file join $workspace ETH]
set src_dir    [file join $eth_dir ETH.srcs sources_1 new]
set build_root [file join $eth_dir managed_build]
set project_dir [file join $build_root project]
set report_dir [file join $build_root reports]

file mkdir $report_dir
create_project -force eth_adc_signed $project_dir -part xc7a35tfgg484-2

set rtl_files [concat \
    [glob -nocomplain [file join $src_dir *.v]] \
    [glob -nocomplain [file join $src_dir mac *.v]] \
    [glob -nocomplain [file join $src_dir mac rx *.v]] \
    [glob -nocomplain [file join $src_dir mac tx *.v]]]
add_files -fileset sources_1 -norecurse $rtl_files

set clk_xci [file join $eth_dir ETH.srcs sources_1 ip clk_200M clk_200M clk_200M.xci]
set adc_xci [file join $eth_dir ETH.srcs sources_1 ip clk_adc_100M clk_adc_100M clk_adc_100M.xci]
set ila_xci [file join $eth_dir ETH.srcs sources_1 ip ila_0 ila_0.xci]
foreach xci [list $clk_xci $adc_xci $ila_xci] {
    if {![file exists $xci]} { error "Missing IP XCI: $xci" }
    add_files -fileset sources_1 -norecurse $xci
}

set main_xdc [file join $eth_dir ETH.srcs constrs_1 new ethernet_test.xdc]
set cdc_xdc  [file join $eth_dir ETH.srcs constrs_1 new adc_cdc.xdc]
add_files -fileset constrs_1 -norecurse [list $main_xdc $cdc_xdc]
set_property USED_IN_SYNTHESIS false [get_files $cdc_xdc]
set_property USED_IN_IMPLEMENTATION true [get_files $cdc_xdc]
set_property PROCESSING_ORDER LATE [get_files $cdc_xdc]

set_property top ethernet_test_top [get_filesets sources_1]
update_compile_order -fileset sources_1

generate_target all [get_ips]
foreach ip [get_ips] {
    if {[llength [get_runs -quiet ${ip}_synth_1]] == 0} {
        create_ip_run [get_ips $ip]
    }
}
set ip_runs [get_runs -quiet *_synth_1]
if {[llength $ip_runs] > 0} {
    launch_runs $ip_runs -jobs 4
    foreach run $ip_runs {
        wait_on_run $run
        if {[get_property STATUS [get_runs $run]] ne "synth_design Complete!"} {
            error "IP synthesis failed: $run"
        }
    }
}

launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property STATUS [get_runs synth_1]] ne "synth_design Complete!"} {
    error "Top synthesis failed"
}

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property STATUS [get_runs impl_1]] ne "write_bitstream Complete!"} {
    error "Implementation/bitstream failed"
}

open_run impl_1
report_timing_summary -file [file join $report_dir timing_route.rpt]
report_utilization -file [file join $report_dir utilization_route.rpt]
report_drc -file [file join $report_dir drc_route.rpt]
report_route_status -file [file join $report_dir route_status.rpt]

set run_bit [file join $project_dir eth_adc_signed.runs impl_1 ethernet_test_top.bit]
set output_bit [file join $build_root ethernet_test_top_signed.bit]
file copy -force $run_bit $output_bit
puts "BITSTREAM=$output_bit"
close_project
exit
