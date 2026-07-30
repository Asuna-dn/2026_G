`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/07/29 14:41:30
// Design Name: 
// Module Name: ethernet_test_top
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


module ethernet_test_top (
    input  wire       sys_clk,       // 板载50MHz时钟
    input  wire       rst_n,         // 按键复位，低有效

    output wire       e_reset,       // PHY复位，低有效
    output wire       e_mdc,
    inout  wire       e_mdio,

    output wire [3:0] rgmii_txd,
    output wire       rgmii_txctl,
    output wire       rgmii_txc,

    input  wire [3:0] rgmii_rxd,
    input  wire       rgmii_rxctl,
    input  wire       rgmii_rxc,

    input  wire [15:0] ADC_data,
    output wire        ADC_clk
);

    /*
     * 延时释放PHY和协议栈复位。
     */
    wire eth_rst_n;

    // IDELAYE2 requires a dedicated 200 MHz reference clock and IDELAYCTRL.
    // Generate it locally from the board's 50 MHz system clock so the
    // RGMII input-delay group is calibrated before Ethernet traffic starts.
    wire clk_200mhz;
    wire clk_200m_locked;
    wire adc_clk_130m;
    wire adc_clk_locked;
    wire idelay_ready;

    clk_200M u_clk_200m (
        .clk_in1  (sys_clk),
        .reset    (~rst_n),
        .clk_out1 (clk_200mhz),
        .locked   (clk_200m_locked)
    );

    clk_adc_100M u_clk_adc_100m (
        .clk_in1  (sys_clk),
        .reset    (~rst_n),
        .clk_out1 (adc_clk_130m),
        .locked   (adc_clk_locked)
    );

    // Forward the encode clock through an output DDR register. This keeps the
    // external ADC clock edge deterministic relative to the internal capture
    // clock and avoids routing a fabric clock through ordinary output logic.
    ODDR #(
        .DDR_CLK_EDGE ("SAME_EDGE"),
        .INIT         (1'b0),
        .SRTYPE       ("SYNC")
    ) u_adc_clk_forward (
        .Q  (ADC_clk),
        .C  (adc_clk_130m),
        .CE (1'b1),
        .D1 (1'b1),
        .D2 (1'b0),
        .R  (~adc_clk_locked),
        .S  (1'b0)
    );

    (* IODELAY_GROUP = "rgmii_rx_delay" *)
    IDELAYCTRL u_idelayctrl (
        .RDY    (idelay_ready),
        .REFCLK (clk_200mhz),
        .RST    (~clk_200m_locked)
    );

    reset u_reset (
        .clk   (sys_clk),
        .key1  (rst_n),
        .rst_n (eth_rst_n)
    );

    assign e_reset = eth_rst_n;

    /*
     * 原例程没有实际启用MDIO配置模块，
     * PHY依靠硬件strap完成自动协商。
     */
    assign e_mdc  = 1'b0;
    assign e_mdio = 1'bz;

    /*
     * GMII内部信号。
     */
    wire [7:0] gmii_txd;
    wire       gmii_tx_en;
    wire       gmii_tx_clk;

    wire [7:0] gmii_rxd;
    wire       gmii_rx_dv;
    wire       gmii_rx_er;
    wire       gmii_rx_clk;

    wire       gmii_crs;
    wire       gmii_col;

    /*
     * RGMII与GMII转换。
     *
     * speed_selection = 2'b10：固定千兆模式
     * duplex_mode     = 1'b1 ：全双工
     */
    util_gmii_to_rgmii u_rgmii_to_gmii (
        .reset           (~eth_rst_n | ~idelay_ready),

        .rgmii_td        (rgmii_txd),
        .rgmii_tx_ctl    (rgmii_txctl),
        .rgmii_txc       (rgmii_txc),

        .rgmii_rd        (rgmii_rxd),
        .rgmii_rx_ctl    (rgmii_rxctl),
        .rgmii_rxc       (rgmii_rxc),

        .gmii_tx_clk     (gmii_tx_clk),
        .gmii_txd        (gmii_txd),
        .gmii_tx_en      (gmii_tx_en),
        .gmii_tx_er      (1'b0),

        .gmii_rx_clk     (gmii_rx_clk),
        .gmii_rxd        (gmii_rxd),
        .gmii_rx_dv      (gmii_rx_dv),
        .gmii_rx_er      (gmii_rx_er),

        .gmii_crs        (gmii_crs),
        .gmii_col        (gmii_col),

        .speed_selection (2'b10),
        .duplex_mode     (1'b1)
    );

    /* ADC -> 1 MHz FIR -> 16:1 decimator -> ping-pong capture memory. */
    wire [15:0] fifo_data;
    wire [11:0] fifo_data_count;
    wire        fifo_rd_en;
    wire        read_req;
    wire        ad_sample_req;
    wire [31:0] sample_len;
    wire        read_req_ack;
    wire        ad_sample_ack;
    wire        adc_capture_busy;
    wire [15:0] filtered_sample_data;
    wire        filtered_sample_valid;
    wire        fir_output_clipped;
    wire        fir_input_not_ready;

    adc_fir_decimator #(
        .ADC_OFFSET_BINARY (1)
    ) u_adc_fir_decimator (
        .adc_clk         (adc_clk_130m),
        .rst_n           (eth_rst_n & adc_clk_locked),
        .adc_data        (ADC_data),
        .sample_valid    (filtered_sample_valid),
        .sample_data     (filtered_sample_data),
        .output_clipped  (fir_output_clipped),
        .input_not_ready (fir_input_not_ready)
    );

    adc_pingpong_bram u_adc_pingpong_bram (
        .adc_clk         (adc_clk_130m),
        .net_clk         (gmii_tx_clk),
        .rst_n           (eth_rst_n & adc_clk_locked),
        .sample_data     (filtered_sample_data),
        .sample_valid    (filtered_sample_valid),
        .capture_req     (ad_sample_req),
        .capture_length  (sample_len),
        .capture_ack     (ad_sample_ack),
        .capture_busy    (adc_capture_busy),
        .read_req        (read_req),
        .read_req_ack    (read_req_ack),
        .fifo_rd_en      (fifo_rd_en),
        .fifo_data       (fifo_data),
        .fifo_data_count (fifo_data_count)
    );

    eth_top_v1 #(
        .LOCAL_IP_ADDR  (32'hC0A80002),      // 192.168.0.2
        .LOCAL_MAC_ADDR (48'h000A3501FEC0),  // 00:0A:35:01:FE:C0
        .UDP_SRC_PORT   (16'd8080),
        .UDP_DST_PORT   (16'd8080),
        .TTL            (8'h80)
    ) u_eth_top (
        .rst_n           (eth_rst_n),

        /*
         * 当前无ADC数据。
         */
        .fifo_data       (fifo_data),
        .fifo_data_count (fifo_data_count),
        .fifo_rd_en      (fifo_rd_en),

        /*
         * 当前不执行采样和BRAM读取请求。
         */
        .read_req_ack    (read_req_ack),
        .read_req        (read_req),

        .ad_sample_req   (ad_sample_req),
        .ad_sample_ack   (ad_sample_ack),
        .sample_len      (sample_len),
        .capture_busy    (adc_capture_busy),

        /*
         * GMII接口。
         */
        .gmii_tx_clk     (gmii_tx_clk),
        .gmii_rx_clk     (gmii_rx_clk),

        .gmii_rx_dv      (gmii_rx_dv),
        .gmii_rxd        (gmii_rxd),

        .gmii_tx_en      (gmii_tx_en),
        .gmii_txd        (gmii_txd)
    );

    // 130 MSPS / 16 = 8.125 MSPS; 16384-point FFT spacing is 495.9106 Hz.
    defparam u_eth_top.cmd_inst.SAMPLE_RATE  = 32'd8125000;
    defparam u_eth_top.cmd_inst.SAMPLE_DEPTH = 32'd16384;

endmodule
