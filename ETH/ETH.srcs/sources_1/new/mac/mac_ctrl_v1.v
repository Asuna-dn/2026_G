`timescale 1 ns/1 ns

// Application-layer transmit controller for protocol G26A v1.
module mac_ctrl_v1 #(
    parameter STARTUP_CYCLES = 32'd1_250_000,
    parameter PACKET_GAP_CYCLES = 32'd64
) (
    input              clk,
    input              rst_n,

    output reg [15:0]  udp_send_data_length,
    input      [31:0]  ip_rec_source_ip_addr,
    output reg [31:0]  destination_ip_addr,

    input      [15:0]  fifo_data,
    input      [10:0]  fifo_data_count,
    output             fifo_rd_en,
    input              udp_rd_en,

    input      [31:0]  sample_num,
    input      [31:0]  capture_request_id,
    output reg [31:0]  sample_len,

    input      [7:0]   reply_data,
    output reg         cmd_reply_ack,
    input              cmd_reply_req,
    input      [15:0]  cmd_send_len,
    output reg         ad_data_ack,
    input              ad_data_req,
    output reg         ad_sample_req,
    input              ad_sample_ack,

    input              mac_send_end,
    input              mac_not_exist,
    input              arp_found,
    output             udp_tx_req,
    output             arp_request_req,
    output     [7:0]   udp_data,

    input              read_req_ack,
    output reg         read_req,
    output reg [15:0]  identify_code
);

localparam [31:0] MAGIC            = 32'h47323641; // "G26A"
localparam [7:0]  PROTOCOL_VERSION = 8'h01;
localparam [7:0]  MSG_SAMPLE_DATA  = 8'h90;
localparam [15:0] DATA_HEADER_LEN   = 16'd24;
localparam [15:0] SAMPLES_PER_PKT   = 16'd512;
localparam [15:0] PACKET_COUNT      = 16'd32;
localparam [15:0] DATA_PAYLOAD_LEN  = 16'd1048;

localparam [12:0] IDLE         = 13'b0000000000001;
localparam [12:0] CMD_WAIT     = 13'b0000000000010;
localparam [12:0] CHECK_ARP    = 13'b0000000000100;
localparam [12:0] ARP_REQ      = 13'b0000000001000;
localparam [12:0] ARP_SEND     = 13'b0000000010000;
localparam [12:0] ARP_WAIT     = 13'b0000000100000;
localparam [12:0] WAIT_ARP     = 13'b0000001000000;
localparam [12:0] CHECK_FIFO   = 13'b0000010000000;
localparam [12:0] GEN_CMD_REQ  = 13'b0000100000000;
localparam [12:0] GEN_AD_REQ   = 13'b0001000000000;
localparam [12:0] CMD_SEND     = 13'b0010000000000;
localparam [12:0] AD_SEND      = 13'b0100000000000;
localparam [12:0] AD_SEND_WAIT = 13'b1000000000000;

reg [12:0] state;
reg [31:0] wait_cnt;
reg [31:0] send_cnt;
reg [10:0] fifo_rdusedw;
reg [15:0] udp_cnt;

reg ad_sample_ack_d0;
reg ad_sample_ack_d1;
reg ad_sample_ack_d2;
reg ad_req_d0;
reg ad_req_d1;

reg [31:0] active_request_id;
reg [31:0] active_frame_id;
reg [31:0] next_frame_id;
reg [15:0] packet_index;

reg [7:0] udp_fifo_data;
reg [7:0] udp_fifo_data_tmp;
reg [7:0] fifo_data_tmp;

wire ad_req_posedge = ad_req_d0 & ~ad_req_d1;
wire ad_sample_ack_posedge = ad_sample_ack_d1 & ~ad_sample_ack_d2;
wire [15:0] sample_offset = {packet_index[6:0], 9'd0};

assign udp_tx_req = (state == GEN_CMD_REQ) || (state == GEN_AD_REQ);
assign arp_request_req = (state == ARP_REQ);
assign udp_data = (state == CMD_SEND) ? reply_data : udp_fifo_data;

// The XPM BRAM has one registered read cycle and this byte path has one
// additional register. Begin fetching two byte-times before byte 24.
assign fifo_rd_en = (state == AD_SEND) &&
                    (udp_cnt >= DATA_HEADER_LEN - 2) &&
                    (udp_cnt < DATA_HEADER_LEN + 16'd1024 - 2) &&
                    (udp_cnt[0] == 1'b0);

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ad_sample_ack_d0 <= 1'b0;
        ad_sample_ack_d1 <= 1'b0;
        ad_sample_ack_d2 <= 1'b0;
        ad_req_d0 <= 1'b0;
        ad_req_d1 <= 1'b0;
    end else begin
        ad_sample_ack_d0 <= ad_sample_ack;
        ad_sample_ack_d1 <= ad_sample_ack_d0;
        ad_sample_ack_d2 <= ad_sample_ack_d1;
        ad_req_d0 <= ad_data_req;
        ad_req_d1 <= ad_req_d0;
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state <= IDLE;
        send_cnt <= 32'd0;
        packet_index <= 16'd0;
    end else begin
        case (state)
            IDLE: begin
                if (wait_cnt == STARTUP_CYCLES)
                    state <= CMD_WAIT;
            end
            CMD_WAIT: begin
                if (cmd_reply_req || ad_data_req)
                    state <= CHECK_ARP;
            end
            CHECK_ARP: begin
                if (mac_not_exist)
                    state <= ARP_REQ;
                else if (cmd_reply_req)
                    state <= GEN_CMD_REQ;
                else if (ad_data_req)
                    state <= CHECK_FIFO;
                else
                    state <= CMD_WAIT;
            end
            ARP_REQ: state <= ARP_SEND;
            ARP_SEND: if (mac_send_end) state <= ARP_WAIT;
            ARP_WAIT: begin
                if (arp_found)
                    state <= WAIT_ARP;
                else if (wait_cnt == 32'd125_000_000)
                    state <= ARP_REQ;
            end
            WAIT_ARP: begin
                if (cmd_reply_req)
                    state <= GEN_CMD_REQ;
                else if (ad_data_req)
                    state <= CHECK_FIFO;
                else
                    state <= CMD_WAIT;
            end
            CHECK_FIFO: begin
                if (fifo_rdusedw > 11'd511)
                    state <= GEN_AD_REQ;
                else if (wait_cnt == 32'hffff_ffff)
                    state <= CMD_WAIT;
            end
            GEN_CMD_REQ: state <= CMD_SEND;
            GEN_AD_REQ: state <= AD_SEND;
            CMD_SEND: if (mac_send_end) state <= CMD_WAIT;
            AD_SEND: begin
                if (mac_send_end) begin
                    send_cnt <= send_cnt + 32'd1024;
                    packet_index <= packet_index + 1'b1;
                    state <= AD_SEND_WAIT;
                end
            end
            AD_SEND_WAIT: begin
                if (send_cnt < sample_len * 2) begin
                    if (wait_cnt == PACKET_GAP_CYCLES)
                        state <= CHECK_FIFO;
                end else begin
                    send_cnt <= 32'd0;
                    packet_index <= 16'd0;
                    state <= CMD_WAIT;
                end
            end
            default: state <= IDLE;
        endcase

        if (ad_req_posedge) begin
            send_cnt <= 32'd0;
            packet_index <= 16'd0;
        end
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        active_request_id <= 32'd0;
        active_frame_id <= 32'd0;
        next_frame_id <= 32'd0;
    end else begin
        if (ad_req_posedge)
            active_request_id <= capture_request_id;
        if (ad_sample_ack_posedge) begin
            active_frame_id <= next_frame_id;
            next_frame_id <= next_frame_id + 1'b1;
        end
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        destination_ip_addr <= 32'hffff_ffff;
    else if (cmd_reply_req || ad_data_req)
        destination_ip_addr <= ip_rec_source_ip_addr;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ad_sample_req <= 1'b0;
        read_req <= 1'b0;
        sample_len <= 32'd16_384;
    end else begin
        if (ad_sample_ack_d2)
            ad_sample_req <= 1'b0;
        else if (ad_req_posedge)
            ad_sample_req <= 1'b1;

        if (read_req_ack)
            read_req <= 1'b0;
        else if (ad_req_posedge)
            read_req <= 1'b1;

        if (ad_req_posedge)
            sample_len <= sample_num;
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ad_data_ack <= 1'b0;
        cmd_reply_ack <= 1'b0;
    end else begin
        // Keep eth_cmd.ad_data_req asserted for the complete 32-packet frame.
        // Clearing it when the first packet starts makes the command parser
        // appear idle and a new request can reset packet_index/send_cnt while
        // the old frame is still being transmitted.
        ad_data_ack <= (state == AD_SEND) && mac_send_end &&
                       (send_cnt + 32'd1024 >= sample_len * 2);
        cmd_reply_ack <= (state == GEN_CMD_REQ);
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        udp_send_data_length <= 16'd0;
    else if (state == GEN_CMD_REQ)
        udp_send_data_length <= cmd_send_len;
    else if (state == GEN_AD_REQ)
        udp_send_data_length <= DATA_PAYLOAD_LEN;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        identify_code <= 16'd0;
    else if (state == GEN_AD_REQ)
        identify_code <= packet_index;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        fifo_rdusedw <= 11'd0;
    else
        fifo_rdusedw <= fifo_data_count;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        wait_cnt <= 32'd0;
    else if (state == IDLE || state == CHECK_FIFO || state == WAIT_ARP ||
             state == ARP_WAIT || state == AD_SEND_WAIT)
        wait_cnt <= wait_cnt + 1'b1;
    else
        wait_cnt <= 32'd0;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        udp_cnt <= 16'd0;
    else if (udp_rd_en)
        udp_cnt <= udp_cnt + 1'b1;
    else
        udp_cnt <= 16'd0;
end

// Header bytes are generated two cycles before the lower UDP block consumes
// them, matching the legacy MAC pipeline. Sample bytes remain network order.
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        udp_fifo_data_tmp <= 8'd0;
    else begin
        case (udp_cnt)
            16'd0:  udp_fifo_data_tmp <= MAGIC[31:24];
            16'd1:  udp_fifo_data_tmp <= MAGIC[23:16];
            16'd2:  udp_fifo_data_tmp <= MAGIC[15:8];
            16'd3:  udp_fifo_data_tmp <= MAGIC[7:0];
            16'd4:  udp_fifo_data_tmp <= PROTOCOL_VERSION;
            16'd5:  udp_fifo_data_tmp <= MSG_SAMPLE_DATA;
            16'd6:  udp_fifo_data_tmp <= 8'h00;
            16'd7:  udp_fifo_data_tmp <= 8'h00;
            16'd8:  udp_fifo_data_tmp <= active_request_id[31:24];
            16'd9:  udp_fifo_data_tmp <= active_request_id[23:16];
            16'd10: udp_fifo_data_tmp <= active_request_id[15:8];
            16'd11: udp_fifo_data_tmp <= active_request_id[7:0];
            16'd12: udp_fifo_data_tmp <= active_frame_id[31:24];
            16'd13: udp_fifo_data_tmp <= active_frame_id[23:16];
            16'd14: udp_fifo_data_tmp <= active_frame_id[15:8];
            16'd15: udp_fifo_data_tmp <= active_frame_id[7:0];
            16'd16: udp_fifo_data_tmp <= packet_index[15:8];
            16'd17: udp_fifo_data_tmp <= packet_index[7:0];
            16'd18: udp_fifo_data_tmp <= PACKET_COUNT[15:8];
            16'd19: udp_fifo_data_tmp <= PACKET_COUNT[7:0];
            16'd20: udp_fifo_data_tmp <= sample_offset[15:8];
            16'd21: udp_fifo_data_tmp <= sample_offset[7:0];
            16'd22: udp_fifo_data_tmp <= SAMPLES_PER_PKT[15:8];
            16'd23: udp_fifo_data_tmp <= SAMPLES_PER_PKT[7:0];
            default: udp_fifo_data_tmp <= fifo_data_tmp;
        endcase
    end
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        udp_fifo_data <= 8'd0;
    else
        udp_fifo_data <= udp_fifo_data_tmp;
end

// Keep the same two-byte BRAM prefetch sequence as the proven legacy path,
// shifted from its five-byte header to the new 24-byte header.
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        fifo_data_tmp <= 8'd0;
    else if (state == AD_SEND && udp_cnt >= DATA_HEADER_LEN - 2) begin
        if (udp_cnt[0] == 1'b0)
            fifo_data_tmp <= fifo_data[7:0];
        else
            fifo_data_tmp <= fifo_data[15:8];
    end
end

endmodule
