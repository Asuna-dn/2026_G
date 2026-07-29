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
    input  wire       rgmii_rxc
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
    wire idelay_ready;

    clk_200M u_clk_200m (
        .clk_in1  (sys_clk),
        .reset    (~rst_n),
        .clk_out1 (clk_200mhz),
        .locked   (clk_200m_locked)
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

    /*
     * 暂时没有ADC、DDR和FIFO，因此相关接口固定。
     *
     * Ping和UDP查询命令不需要ADC数据FIFO。
     */
    wire        fifo_rd_en;
    wire        read_req;
    wire        ad_sample_req;
    wire [31:0] sample_len;

    eth_top #(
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
        .fifo_data       (16'h0000),
        .fifo_data_count (12'd0),
        .fifo_rd_en      (fifo_rd_en),

        /*
         * 当前不执行采样和BRAM读取请求。
         */
        .read_req_ack    (1'b0),
        .read_req        (read_req),

        .ad_sample_req   (ad_sample_req),
        .ad_sample_ack   (1'b0),
        .sample_len      (sample_len),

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

endmodule
