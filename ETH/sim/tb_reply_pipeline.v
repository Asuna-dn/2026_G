`timescale 1ns/1ps

// Verifies the real udp_tx prefetch pipeline, not only eth_cmd's local byte
// index. The first UDP application byte on the wire must be 'G'.
module tb_reply_pipeline;
    reg clk = 0;
    reg rst_n = 0;
    always #4 clk = ~clk;

    reg udp_tx_req = 0;
    reg udp_data_req = 0;
    wire udp_tx_ready;
    wire [7:0] udp_tx_data;
    wire udp_tx_end;
    wire fifo_rd_en;
    wire [7:0] reply_data;
    wire [10:0] unused_addr;
    wire [31:0] unused_ch, unused_samples, unused_request;
    wire [7:0] unused_header;
    wire unused_cmd_req, unused_ad_req;
    wire [15:0] unused_cmd_len;
    integer payload_index;

    eth_cmd command_source (
        .clk(clk), .rst_n(rst_n), .udp_rec_data_valid(1'b0),
        .udp_rec_ram_rdata(8'd0), .udp_rec_ram_read_addr(unused_addr),
        .udp_rec_data_length(16'd0), .udp_rd_en(fifo_rd_en),
        .reply_data(reply_data), .local_ip_addr(32'd0),
        .local_mac_addr(48'd0), .capture_busy(1'b0),
        .ch_sel(unused_ch), .sample_num(unused_samples),
        .capture_request_id(unused_request), .header(unused_header),
        .cmd_reply_ack(1'b0), .cmd_reply_req(unused_cmd_req),
        .cmd_send_len(unused_cmd_len), .ad_data_ack(1'b0),
        .ad_data_req(unused_ad_req)
    );

    udp_tx transmitter (
        .clk(clk), .rst_n(rst_n), .source_ip_addr(32'd0),
        .destination_ip_addr(32'd0), .udp_send_source_port(16'd8080),
        .udp_send_destination_port(16'd8080),
        .udp_send_data_length(16'd32), .fifo_data(reply_data),
        .fifo_rd_en(fifo_rd_en), .ram_wr_data(8'd0), .ram_wr_en(1'b0),
        .udp_ram_data_req(), .udp_tx_req(udp_tx_req),
        .udp_data_req(udp_data_req), .udp_tx_ready(udp_tx_ready),
        .udp_tx_data(udp_tx_data), .udp_tx_end(udp_tx_end)
    );

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1;
        @(negedge clk); udp_tx_req = 1;
        @(negedge clk); udp_tx_req = 0;
        wait (udp_tx_ready);
        @(negedge clk); udp_data_req = 1;
        @(negedge clk); udp_data_req = 0;

        payload_index = 0;
        while (payload_index < 32) begin
            @(posedge clk); #1;
            if (transmitter.state == transmitter.UDP_SEND &&
                transmitter.udp_send_cnt >= 9 &&
                transmitter.udp_send_cnt <= 40) begin
                if (payload_index == 0 && udp_tx_data !== 8'h47)
                    $fatal(1, "wire reply starts with %02h instead of G", udp_tx_data);
                if (payload_index == 1 && udp_tx_data !== 8'h32)
                    $fatal(1, "wire reply byte1 is %02h", udp_tx_data);
                if (payload_index == 2 && udp_tx_data !== 8'h36)
                    $fatal(1, "wire reply byte2 is %02h", udp_tx_data);
                if (payload_index == 3 && udp_tx_data !== 8'h41)
                    $fatal(1, "wire reply byte3 is %02h", udp_tx_data);
                payload_index = payload_index + 1;
            end
        end
        $display("TB_REPLY_PIPELINE_PASS");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "timeout");
    end
endmodule
