`timescale 1ns/1ps

// End-to-end application-byte check through mac_ctrl_v1 and the legacy
// udp_tx prefetch/register pipeline.
module tb_data_pipeline;
    reg clk = 0;
    reg rst_n = 0;
    always #4 clk = ~clk;

    reg ad_data_req = 0;
    reg ad_sample_ack = 0;
    reg read_req_ack = 0;
    reg udp_data_req = 0;
    wire [15:0] udp_length;
    wire [7:0] application_data;
    wire udp_rd_en;
    wire udp_tx_req;
    wire udp_tx_ready;
    wire [7:0] udp_tx_data;
    wire fifo_rd_en;
    wire ad_sample_req;
    wire read_req;
    integer payload_index;

    mac_ctrl_v1 #(.STARTUP_CYCLES(0), .PACKET_GAP_CYCLES(0)) controller (
        .clk(clk), .rst_n(rst_n), .udp_send_data_length(udp_length),
        .ip_rec_source_ip_addr(32'hc0a80003), .destination_ip_addr(),
        .fifo_data(16'h8001), .fifo_data_count(11'd1024),
        .fifo_rd_en(fifo_rd_en), .udp_rd_en(udp_rd_en),
        .sample_num(32'd16384), .capture_request_id(32'h12345678),
        .sample_len(), .reply_data(8'd0), .cmd_reply_ack(),
        .cmd_reply_req(1'b0), .cmd_send_len(16'd32), .ad_data_ack(),
        .ad_data_req(ad_data_req), .ad_sample_req(ad_sample_req),
        .ad_sample_ack(ad_sample_ack), .mac_send_end(1'b0),
        .mac_not_exist(1'b0), .arp_found(1'b1), .udp_tx_req(udp_tx_req),
        .arp_request_req(), .udp_data(application_data),
        .read_req_ack(read_req_ack), .read_req(read_req), .identify_code()
    );

    udp_tx transmitter (
        .clk(clk), .rst_n(rst_n), .source_ip_addr(32'd0),
        .destination_ip_addr(32'd0), .udp_send_source_port(16'd8080),
        .udp_send_destination_port(16'd8080),
        .udp_send_data_length(udp_length), .fifo_data(application_data),
        .fifo_rd_en(udp_rd_en), .ram_wr_data(8'd0), .ram_wr_en(1'b0),
        .udp_ram_data_req(), .udp_tx_req(udp_tx_req),
        .udp_data_req(udp_data_req), .udp_tx_ready(udp_tx_ready),
        .udp_tx_data(udp_tx_data), .udp_tx_end()
    );

    function [7:0] expected;
        input integer index;
        begin
            case (index)
                0: expected=8'h47; 1: expected=8'h32;
                2: expected=8'h36; 3: expected=8'h41;
                4: expected=8'h01; 5: expected=8'h90;
                6: expected=8'h00; 7: expected=8'h00;
                8: expected=8'h12; 9: expected=8'h34;
                10: expected=8'h56; 11: expected=8'h78;
                18: expected=8'h00; 19: expected=8'h20;
                22: expected=8'h02; 23: expected=8'h00;
                24: expected=8'h80; 25: expected=8'h01;
                default: expected=8'h00;
            endcase
        end
    endfunction

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (4) @(posedge clk);
        @(negedge clk); ad_data_req = 1;
        wait (ad_sample_req);
        @(negedge clk); ad_sample_ack = 1; read_req_ack = 1;
        @(negedge clk); ad_sample_ack = 0; read_req_ack = 0;
        wait (udp_tx_ready);
        @(negedge clk); udp_data_req = 1;
        @(negedge clk); udp_data_req = 0;

        payload_index = 0;
        while (payload_index < 26) begin
            @(posedge clk); #1;
            if (transmitter.state == transmitter.UDP_SEND &&
                transmitter.udp_send_cnt >= 9 &&
                transmitter.udp_send_cnt <= 34) begin
                if (udp_tx_data !== expected(payload_index))
                    $fatal(1, "payload[%0d]=%02h expected %02h",
                           payload_index, udp_tx_data, expected(payload_index));
                payload_index = payload_index + 1;
            end
        end
        $display("TB_DATA_PIPELINE_PASS");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "timeout");
    end
endmodule
