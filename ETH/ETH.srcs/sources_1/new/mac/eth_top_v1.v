`timescale 1 ns/1 ns

// Ethernet hierarchy wrapper using the G26A v1 application protocol while
// retaining the existing ARP/IPv4/UDP/RGMII implementation.
module eth_top_v1 #(
    parameter LOCAL_IP_ADDR  = 32'hc0a80002,
    parameter LOCAL_MAC_ADDR = 48'h000a3501fec0,
    parameter UDP_SRC_PORT   = 16'h1f90,
    parameter UDP_DST_PORT   = 16'h1f90,
    parameter TTL            = 8'h80
) (
    input              rst_n,

    input      [15:0]  fifo_data,
    input      [11:0]  fifo_data_count,
    output             fifo_rd_en,

    input              read_req_ack,
    output             read_req,
    output             ad_sample_req,
    input              ad_sample_ack,
    output     [31:0]  sample_len,
    input              capture_busy,

    input              gmii_tx_clk,
    input              gmii_rx_clk,
    input              gmii_rx_dv,
    input      [7:0]   gmii_rxd,
    output reg         gmii_tx_en,
    output reg [7:0]   gmii_txd
);

wire [31:0] ip_rec_source_ip_addr;
wire [15:0] udp_send_data_length;
wire [31:0] destination_ip_addr;
wire [7:0]  udp_data;
wire        udp_tx_req;
wire        arp_request_req;
wire        mac_send_end;
wire [7:0]  udp_rec_ram_rdata;
wire [10:0] udp_rec_ram_read_addr;
wire [15:0] udp_rec_data_length;
wire        udp_rec_data_valid;
wire        mac_not_exist;
wire        arp_found;

wire [7:0]  reply_data;
wire [31:0] sample_num;
wire [31:0] capture_request_id;
wire        cmd_reply_ack;
wire        cmd_reply_req;
wire [15:0] cmd_send_len;
wire        ad_data_ack;
wire        ad_data_req;
wire [15:0] identify_code;
wire        udp_rd_en;
wire [31:0] ch_sel_unused;
wire [7:0]  header_unused;

reg         gmii_rx_dv_d0;
reg [7:0]   gmii_rxd_d0;
wire        gmii_tx_en_tmp;
wire [7:0]  gmii_txd_tmp;

always @(posedge gmii_rx_clk or negedge rst_n) begin
    if (!rst_n) begin
        gmii_rx_dv_d0 <= 1'b0;
        gmii_rxd_d0 <= 8'd0;
    end else begin
        gmii_rx_dv_d0 <= gmii_rx_dv;
        gmii_rxd_d0 <= gmii_rxd;
    end
end

always @(posedge gmii_tx_clk or negedge rst_n) begin
    if (!rst_n) begin
        gmii_tx_en <= 1'b0;
        gmii_txd <= 8'd0;
    end else begin
        gmii_tx_en <= gmii_tx_en_tmp;
        gmii_txd <= gmii_txd_tmp;
    end
end

mac_top mac_inst (
    .gmii_tx_clk               (gmii_tx_clk),
    .gmii_rx_clk               (gmii_rx_clk),
    .rst_n                     (rst_n),
    .identify_code             (identify_code),
    .source_mac_addr           (LOCAL_MAC_ADDR),
    .TTL                       (TTL),
    .source_ip_addr            (LOCAL_IP_ADDR),
    .destination_ip_addr       (destination_ip_addr),
    .udp_send_source_port      (UDP_SRC_PORT),
    .udp_send_destination_port (UDP_DST_PORT),
    .ip_rec_source_ip_addr     (ip_rec_source_ip_addr),
    .fifo_data                 (udp_data),
    .fifo_rd_en                (udp_rd_en),
    .ram_wr_data               (),
    .ram_wr_en                 (),
    .udp_ram_data_req          (),
    .udp_send_data_length      (udp_send_data_length),
    .udp_tx_req                (udp_tx_req),
    .arp_request_req           (arp_request_req),
    .mac_send_end              (mac_send_end),
    .mac_data_valid            (gmii_tx_en_tmp),
    .mac_tx_data               (gmii_txd_tmp),
    .rx_dv                     (gmii_rx_dv_d0),
    .mac_rx_datain             (gmii_rxd_d0),
    .udp_rec_ram_rdata         (udp_rec_ram_rdata),
    .udp_rec_ram_read_addr     (udp_rec_ram_read_addr),
    .udp_rec_data_length       (udp_rec_data_length),
    .udp_rec_data_valid        (udp_rec_data_valid),
    .arp_found                 (arp_found),
    .mac_not_exist             (mac_not_exist)
);

eth_cmd #(
    .SAMPLE_RATE  (32'd8_192_000),
    .SAMPLE_DEPTH (32'd16_384),
    .DATA_SIGN    (8'h01),
    .DATA_LEN     (8'd16),
    .DATA_BYTE    (8'h02),
    .ADC_FS_UV_PP (32'd2_250_000)
) cmd_inst (
    .clk                   (gmii_tx_clk),
    .rst_n                 (rst_n),
    .udp_rec_data_valid    (udp_rec_data_valid),
    .udp_rec_ram_rdata     (udp_rec_ram_rdata),
    .udp_rec_ram_read_addr (udp_rec_ram_read_addr),
    .udp_rec_data_length   (udp_rec_data_length),
    .udp_rd_en             (udp_rd_en),
    .reply_data            (reply_data),
    .local_ip_addr         (LOCAL_IP_ADDR),
    .local_mac_addr        (LOCAL_MAC_ADDR),
    .capture_busy          (capture_busy),
    .ch_sel                (ch_sel_unused),
    .sample_num            (sample_num),
    .capture_request_id    (capture_request_id),
    .header                (header_unused),
    .cmd_reply_ack         (cmd_reply_ack),
    .cmd_reply_req         (cmd_reply_req),
    .cmd_send_len          (cmd_send_len),
    .ad_data_ack           (ad_data_ack),
    .ad_data_req           (ad_data_req)
);

mac_ctrl_v1 ctrl_inst (
    .clk                   (gmii_tx_clk),
    .rst_n                 (rst_n),
    .udp_send_data_length  (udp_send_data_length),
    .ip_rec_source_ip_addr (ip_rec_source_ip_addr),
    .destination_ip_addr   (destination_ip_addr),
    .fifo_data             (fifo_data),
    .fifo_data_count       (fifo_data_count[10:0]),
    .fifo_rd_en            (fifo_rd_en),
    .udp_rd_en             (udp_rd_en),
    .sample_num            (sample_num),
    .capture_request_id    (capture_request_id),
    .sample_len            (sample_len),
    .reply_data            (reply_data),
    .cmd_reply_ack         (cmd_reply_ack),
    .cmd_reply_req         (cmd_reply_req),
    .cmd_send_len          (cmd_send_len),
    .ad_data_ack           (ad_data_ack),
    .ad_data_req           (ad_data_req),
    .ad_sample_req         (ad_sample_req),
    .ad_sample_ack         (ad_sample_ack),
    .mac_send_end          (mac_send_end),
    .mac_not_exist         (mac_not_exist),
    .arp_found             (arp_found),
    .udp_tx_req            (udp_tx_req),
    .arp_request_req       (arp_request_req),
    .udp_data              (udp_data),
    .read_req_ack          (read_req_ack),
    .read_req              (read_req),
    .identify_code         (identify_code)
);

endmodule
