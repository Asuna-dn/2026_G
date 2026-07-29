`timescale 1ns / 1ps

module spi_slave_mode0_tb;
    reg       sclk = 1'b0;
    reg       cs_n = 1'b1;
    reg       mosi = 1'b0;
    wire      miso;
    wire [7:0] rx_byte;
    wire      rx_byte_valid;

    spi_slave_mode0 #(.FIRST_TX_BYTE(8'hA5)) dut (
        .spi_sclk(sclk), .spi_cs_n(cs_n), .spi_mosi(mosi), .spi_miso(miso),
        .rx_byte(rx_byte), .rx_byte_valid(rx_byte_valid)
    );

    task spi_byte;
        input  [7:0] tx;
        output [7:0] rx;
        integer i;
        begin
            rx = 8'h00;
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = tx[i];
                #5 sclk = 1'b1;
                rx[i] = miso;
                #5 sclk = 1'b0;
            end
        end
    endtask

    reg [7:0] got;
    initial begin
        #10 cs_n = 1'b0;
        spi_byte(8'h11, got);
        if (got !== 8'hA5) $fatal(1, "byte 0: got %02X", got);
        spi_byte(8'h22, got);
        if (got !== 8'h11) $fatal(1, "byte 1: got %02X", got);
        spi_byte(8'h33, got);
        if (got !== 8'h22) $fatal(1, "byte 2: got %02X", got);
        #5 cs_n = 1'b1;
        #5;
        $display("PASS: SPI mode-0 one-byte echo");
        $finish;
    end
endmodule
