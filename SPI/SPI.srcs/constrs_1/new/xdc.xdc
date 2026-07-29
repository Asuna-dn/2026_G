set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN W14  } [get_ports {spi_sclk}]
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN V15  } [get_ports {spi_cs_n}]
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN U14  } [get_ports {spi_mosi}]
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN V12  } [get_ports {spi_miso}]

set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets spi_sclk_IBUF]
# set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN V12  } [get_ports {rst_n}]