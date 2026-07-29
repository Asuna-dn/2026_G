`timescale 1ns / 1ps
`default_nettype none

// Board-level SPI loopback test top.
// SPI mode 0, MSB first; see spi_slave_mode0 for the byte protocol.
module spi_echo_top (
    input  wire spi_sclk,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso
);
    wire [7:0] rx_byte;
    wire       rx_byte_valid;

    spi_slave_mode0 #(.FIRST_TX_BYTE(8'hA5)) u_spi_slave_mode0 (
        .spi_sclk      (spi_sclk),
        .spi_cs_n      (spi_cs_n),
        .spi_mosi      (spi_mosi),
        .spi_miso      (spi_miso),
        .rx_byte       (rx_byte),
        .rx_byte_valid (rx_byte_valid)
    );
endmodule

`default_nettype wire
