`timescale 1ns / 1ps
`default_nettype none

// SPI mode 0 (CPOL=0, CPHA=0), 8-bit, MSB-first slave.
// The first response after CS_N goes low is FIRST_TX_BYTE. Each following
// response byte is the byte received during the preceding byte time.
module spi_slave_mode0 #(
    parameter [7:0] FIRST_TX_BYTE = 8'hA5
) (
    input  wire       spi_sclk,
    input  wire       spi_cs_n,
    input  wire       spi_mosi,
    output wire       spi_miso,
    output reg  [7:0] rx_byte,
    output reg        rx_byte_valid
);
    reg [7:0] rx_shift;
    reg [7:0] tx_shift;
    reg [2:0] rx_bit_count;
    reg [2:0] tx_bit_count;

    // Mode 0 requires MISO to be stable before every rising SCLK edge.
    assign spi_miso = spi_cs_n ? 1'bz : tx_shift[7];

    // Sampling edge: receive MOSI and publish a byte for the next response.
    always @(posedge spi_sclk or posedge spi_cs_n) begin
        if (spi_cs_n) begin
            rx_shift      <= 8'h00;
            rx_byte       <= 8'h00;
            rx_bit_count  <= 3'd0;
            rx_byte_valid <= 1'b0;
        end else begin
            rx_byte_valid <= 1'b0;
            if (rx_bit_count == 3'd7) begin
                rx_byte       <= {rx_shift[6:0], spi_mosi};
                rx_shift      <= 8'h00;
                rx_bit_count  <= 3'd0;
                rx_byte_valid <= 1'b1;
            end else begin
                rx_shift     <= {rx_shift[6:0], spi_mosi};
                rx_bit_count <= rx_bit_count + 3'd1;
            end
        end
    end

    // Changing edge: advance MISO only after the master has sampled it.
    always @(negedge spi_sclk or posedge spi_cs_n) begin
        if (spi_cs_n) begin
            tx_shift     <= FIRST_TX_BYTE;
            tx_bit_count <= 3'd0;
        end else if (tx_bit_count == 3'd7) begin
            tx_shift     <= rx_byte;
            tx_bit_count <= 3'd0;
        end else begin
            tx_shift     <= {tx_shift[6:0], 1'b0};
            tx_bit_count <= tx_bit_count + 3'd1;
        end
    end

    // 7-series FPGA power-up initialization for an immediate first transfer.
    initial begin
        rx_shift      = 8'h00;
        tx_shift      = FIRST_TX_BYTE;
        rx_byte       = 8'h00;
        rx_bit_count  = 3'd0;
        tx_bit_count  = 3'd0;
        rx_byte_valid = 1'b0;
    end
endmodule

`default_nettype wire
