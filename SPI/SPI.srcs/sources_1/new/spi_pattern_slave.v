`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/07/29 10:19:15
// Design Name: 
// Module Name: spi_pattern_slave
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module spi_pattern_slave (
    input  wire rst_n,

    input  wire spi_sclk,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso,

    output reg  [7:0] last_rx_byte
);

    reg [7:0] tx_shift;
    reg [7:0] rx_shift;
    reg [7:0] next_tx_byte;
    reg [2:0] bit_count;

    /*
     * SPI Mode 0：
     * 主机在上升沿采样MISO；
     * 从机在下降沿更新MISO。
     *
     * CS无效时将MISO设置为高阻。
     */
    assign spi_miso = spi_cs_n ? 1'bz : tx_shift[7];

    /*
     * 在SCLK下降沿更新发送数据。
     */
    always @(negedge spi_sclk or posedge spi_cs_n or negedge rst_n) begin
        if (!rst_n) begin
            tx_shift    <= 8'h00;
            next_tx_byte <= 8'h01;
            bit_count   <= 3'd0;
        end
        else if (spi_cs_n) begin
            /*
             * 每次CS重新拉低后，从00开始发送。
             */
            tx_shift     <= 8'h00;
            next_tx_byte <= 8'h01;
            bit_count    <= 3'd0;
        end
        else begin
            if (bit_count == 3'd7) begin
                tx_shift     <= next_tx_byte;
                next_tx_byte <= next_tx_byte + 8'd1;
                bit_count    <= 3'd0;
            end
            else begin
                tx_shift  <= {tx_shift[6:0], 1'b0};
                bit_count <= bit_count + 3'd1;
            end
        end
    end

    /*
     * 在SCLK上升沿接收MOSI，方便后续扩展命令协议。
     */
    always @(posedge spi_sclk or posedge spi_cs_n or negedge rst_n) begin
        if (!rst_n) begin
            rx_shift     <= 8'h00;
            last_rx_byte <= 8'h00;
        end
        else if (spi_cs_n) begin
            rx_shift <= 8'h00;
        end
        else begin
            rx_shift <= {rx_shift[6:0], spi_mosi};

            if (bit_count == 3'd7) begin
                last_rx_byte <= {rx_shift[6:0], spi_mosi};
            end
        end
    end

endmodule
